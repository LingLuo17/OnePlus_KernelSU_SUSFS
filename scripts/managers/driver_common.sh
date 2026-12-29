#!/usr/bin/env bash
# BakaSU and FinaSU share their manager's Git revision. SukiSU uses a
# separate builtin driver and takes its version from the manager branch.
manager_dir=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
source "$manager_dir/ksu_variant.sh" "$1"

checkout_manager() {
  local ref=${BUILD_INPUT_KSU_COMMIT:-${BUILD_INPUT_KSU_BRANCH_OR_HASH:-$KSU_BRANCH}}
  if ! git -C "$KSU_FOLDER" checkout --detach "$ref" 2>/dev/null; then
    git -C "$KSU_FOLDER" fetch origin "$ref"
    git -C "$KSU_FOLDER" checkout --detach FETCH_HEAD
  fi
  if [[ "$ref" =~ ^[0-9a-f]{40}$ && "$(git -C "$KSU_FOLDER" rev-parse HEAD)" != "$ref" ]]; then
    echo "::error::$KSU_VARIANT source differs from requested commit $ref"
    return 1
  fi
}

record_driver() {
  local count=${1:-} sha date version
  sha=$(git -C "$KSU_FOLDER" rev-parse HEAD)
  date=$(git -C "$KSU_FOLDER" log -1 --format=%cd --date=format:'%Y-%m-%d %H:%M:%S %z')
  if [[ -z "$count" ]]; then count=$(git -C "$KSU_FOLDER" rev-list --count HEAD); fi
  version=$(ksu_version "$count")
  printf '%s\n' "$KSU_VARIANT" "$version" >> "$ARTIFACTS_FOLDER/${OP_MODEL}_${OP_OS_VERSION}.txt"
  {
    echo "KSU_COMMIT_SHA=$sha"
    echo "KSU_COMMIT_DATE=$date"
    echo "KSUVER=$version"
  } >> "$GITHUB_ENV"
  echo "$KSU_VARIANT $version (${sha:0:8})"
}
