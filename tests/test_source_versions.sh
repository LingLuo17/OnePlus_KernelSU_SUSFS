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
git -C source config core.autocrlf false
mkdir -p source/kernel_patches
echo patch > source/kernel_patches/50_add_susfs_in_gki-android17-6.18.patch
git -C source add kernel_patches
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

# Round-trip the shared archive and optional ABI baseline from two separate jobs.
(
  export GITHUB_REPOSITORY=test/kernel KERNEL_PATCHES_SHA=$sha KSU_VARIANT=KernelSU ENABLE_BBG=false
  export GKI_KEY=android17-6.18 USE_SUSFS=true ABI_ENTRY=abi-OP16-6.18.21_C17
  export SUSFS_REFS="{\"$GKI_KEY\":\"$sha\"}"
  bundle="$root/scripts/build/batch_sources.sh"
  gh() { return 1; }
  curl() { cp current.tar.gz source.tar.gz; }
  export -f gh curl
  bash "$bundle" baseline
  mkdir -p "abi/$ABI_ENTRY" device/upstream-snapshots
  echo symbols > "abi/$ABI_ENTRY/Module.symvers"
  tar -czf baseline.tar.gz -C abi .
  # The newest release has no archive, the next one has a corrupt archive.
  gh() {
    case "$1 $2 ${3:-}" in
      "release list "*) printf '%s\n' recent broken older ;;
      "release download recent") return 1 ;;
      "release download broken") echo truncated ;;
      "release download older") cat baseline.tar.gz ;;
      *) return 1 ;;
    esac
  }
  sleep() { :; }
  export -f gh sleep
  bash "$bundle" baseline
  cmp baseline.tar.gz upstream/abi-symvers.tar.gz
  bash "$bundle" pack
  mv upstream-sources.tar.gz device/upstream-snapshots/
  cd device
  bash "$bundle" unpack
  cmp ../source/version kernel_patches/version
  cmp ../source/version susfs4ksu/version
  cmp "../abi/$ABI_ENTRY/Module.symvers" "abi-prev/$ABI_ENTRY/Module.symvers"

  export GITHUB_WORKSPACE=$PWD GITHUB_ENV=$PWD/paths
  export OP_MODEL=OP16-6.18.21 OP_OS_VERSION=C17 OP_MODEL_DISPLAY=OnePlus-16-6.18.21
  bash "$root/scripts/build/workspace.sh" setup
  grep -Fxq "CONFIG=$OP_MODEL" paths
  grep -Fxq "COMMON_KERNEL_FOLDER=$PWD/$OP_MODEL/kernel_platform/common" paths
  grep -Fxq 'PATCH_OS_VERSION=A17' paths
  [[ -d $OP_MODEL/artifacts && -d debug_artifacts ]]
)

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

export GH_TOKEN=fixture GITHUB_OUTPUT="$work/output" BUILD_CHANNEL=HEAD
export manager_sha="$sha" manager_result=success trigger=push
curl() {
  case "${!#}" in
    */artifacts\?*)
      cat <<EOF
{"artifacts":[
  {"id":1,"created_at":"2026-01-01","name":"manager","expired":false,
   "workflow_run":{"id":1,"repository_id":7,"head_repository_id":7,"head_branch":"$KSU_BRANCH","head_sha":"$manager_sha"}},
  {"id":2,"created_at":"2026-01-02","name":"manager","expired":false,
   "workflow_run":{"id":2,"repository_id":7,"head_repository_id":7,"head_branch":"$new_branch","head_sha":"$manager_sha"}}
]}
EOF
      ;;
    */runs/1|*/runs/2)
      local result=success event=push
      if [[ "$MANAGER_BUILD_ID" == 2 ]]; then result=failure; event=$trigger; fi
      printf '{"path":".github/workflows/build-manager.yml","head_branch":"%s","head_sha":"%s","event":"%s","conclusion":"%s"}\n' \
        "$MANAGER_BRANCH" "$manager_sha" "$event" "$result"
      ;;
    */runs/2/jobs\?*)
      printf '{"jobs":[{"name":"build-manager","head_sha":"%s","conclusion":"%s"}]}\n' \
        "$manager_sha" "$manager_result"
      ;;
    */artifacts/*/zip) : ;;
    *) return 1 ;;
  esac
}
python3() {
  case "$1" in
    */select_apk.py) printf 'fixture.apk\t%s\n' "$MANAGER_BUILD_ID" ;;
    */extract_manager_cert.py) echo '0x0100 fixture' ;;
    *) return 1 ;;
  esac
}
export -f curl python3
check_manager() {
  : > "$GITHUB_OUTPUT"
  KSU_VARIANT="$1" new_branch="$2" bash "$root/scripts/managers/download_manager.sh"
  grep -Fxq "managerVer=$3" "$GITHUB_OUTPUT"
}
check_manager FinaSU dev 2
manager_result=failure check_manager FinaSU dev 1
trigger=pull_request check_manager FinaSU dev 1
check_manager KernelSU main 1

echo 'Workflow script checks passed'
