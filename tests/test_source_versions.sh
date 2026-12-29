#!/usr/bin/env bash
# Exercise shared workflow scripts without contacting any upstream service.
set -euo pipefail
root=$(cd "$(dirname "$0")/.." && pwd)
source "$root/scripts/build/source_archives.sh"
work=$(mktemp -d)
trap 'rm -rf -- "$work"' EXIT
cd "$work"

for variant in KernelSU KernelSU-Next BakaSU FinaSU SukiSU-Nova; do
  source "$root/scripts/managers/ksu_variant.sh" "$variant"
  case "$variant" in
    BakaSU) expected=30823 ;;
    SukiSU-Nova) expected=31119 ;;
    *) expected=30123 ;;
  esac
  [[ $(ksu_version 123) == "$expected" ]]
  if ksu_version '' 2>/dev/null; then exit 1; fi
done

git init -q source
for rev in cached current; do
  echo "$rev" > source/version
  git -C source add version
  git -C source -c user.name=test -c user.email=test@example.org commit -qm "$rev"
  git -C source archive --format=tar.gz --prefix=repo/ HEAD > "$rev.tar.gz"
done
sha=$(git -C source rev-parse HEAD)
export CUSTOM_COMMIT_CONFIG="$work/config"
printf 'custom=true\r\ngki-test=%s\r\n' "$sha" > config
[[ $(susfs_ref gki-test other) == "$sha" ]]
[[ $(susfs_ref gki-other) == gki-other ]]
[[ $(susfs_ref gki-other fallback) == fallback ]]

# The cache contains a valid archive for the wrong commit. Retry at the pinned URL.
curl() { cp cached.tar.gz source.tar.gz; }
fetch() { cp "$1" "$2"; }
snapshot current.tar.gz "$sha" resolved cache-url
[[ $(cat resolved/.wild-upstream-sha) == "$sha" && $(cat resolved/version) == current ]]
if snapshot cached.tar.gz "$sha" rejected > failed.log; then exit 1; fi
[[ ! -d rejected ]]
grep -q 'Unexpected archive commit' failed.log

# The SukiSU driver and manager come from different branches. An API response
# for another manager commit must never be used to calculate this build's version.
source "$root/scripts/managers/ksu_variant.sh" SukiSU-Nova
source "$root/scripts/managers/resolve_sukisu_version.sh"
curl() {
  local headers body
  while (( $# )); do
    case "$1" in
      -D) shift; headers=$1 ;;
      -o) shift; body=$1 ;;
    esac
    shift
  done
  printf 'X-Total-Count: 4211\r\n' > "$headers"
  printf '[{"sha":"%s"}]\n' "$fixture_sha" > "$body"
}
fixture_sha=$sha
meta=$(sukisu_version "$fixture_sha" v3.0.1)
[[ $(jq -r '.tag' <<< "$meta") == 3.0.1 ]]
[[ $(ksu_version "$(jq -r '.count' <<< "$meta")") == 35207 ]]
if sukisu_version "$(git -C source rev-parse HEAD~1)" v3.0.1; then exit 1; fi

echo 'Workflow script checks passed'
