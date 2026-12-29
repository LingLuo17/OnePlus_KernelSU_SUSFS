#!/usr/bin/env bash
# Resolve the selected manager revision once, independently of the builtin driver.
sukisu_version() (
  set -euo pipefail
  local ref=${1:-main} tag=${2:-} api="$KSU_HOST/api/v1/repos/$KSU_REPO"
  local tmp count sha
  tmp=$(mktemp -d)
  trap 'rm -f "$tmp/headers" "$tmp/commit"; rmdir "$tmp"' EXIT
  curl -fsSL --retry 3 --max-time 30 -G --data-urlencode "sha=$ref" --data 'limit=1' \
    -D "$tmp/headers" -o "$tmp/commit" "$api/commits" || return 1
  count=$(tr -d '\r' < "$tmp/headers" | awk 'tolower($1)=="x-total-count:" {n=$2} END {print n}')
  sha=$(jq -er '.[0].sha' "$tmp/commit") || return 1
  [[ "$count" =~ ^[0-9]+$ && "$sha" =~ ^[0-9a-f]{40}$ && ( "$ref" == main || "$ref" == "$sha" ) ]] || return 1
  if [[ -z "$tag" ]]; then
    tag=$(curl -fsSL --retry 2 --max-time 20 "$api/releases/latest" | jq -er '.tag_name') ||
      tag=$(curl -fsSL --retry 2 --max-time 20 "$api/tags?limit=10" | jq -er 'first(.[] | .name | select(test("^v[0-9]")))') || return 1
  fi
  tag=${tag#v}
  [[ "$tag" =~ ^[0-9A-Za-z._+-]+$ ]] || return 1
  jq -cn --arg sha "$sha" --arg count "$count" --arg tag "$tag" '$ARGS.named'
)
