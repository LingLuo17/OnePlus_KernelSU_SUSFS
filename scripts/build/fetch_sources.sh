#!/usr/bin/env bash
set -euo pipefail
source "$(dirname "$0")/source_archives.sh"

check_snapshot() {
  local path=$1 sha=$2
  if [[ ! "$sha" =~ ^[0-9a-f]{40}$ || ! -s "$path/.wild-upstream-sha" ||
        "$(cat "$path/.wild-upstream-sha")" != "$sha" ]]; then
    echo "::error::Snapshot $path does not match $sha"
    exit 1
  fi
  echo "Using $path at $sha"
}

patches_sha=$BUILD_INPUT_KERNEL_PATCHES_SHA
if [[ -z "$patches_sha" ]]; then
  patches_sha=$(resolve_ref https://github.com/WildKernels/kernel_patches.git main)
fi
if [[ ! -d "$KERNEL_PATCHES_FOLDER" ]]; then
  kernel_snapshot "$patches_sha" "$KERNEL_PATCHES_FOLDER"
fi
check_snapshot "$KERNEL_PATCHES_FOLDER" "$patches_sha"

[[ "$OP_SUSFS" == true ]] || exit 0
key=${SUSFS_KERNEL_BRANCH#gki-}
ref=$(susfs_ref "$SUSFS_KERNEL_BRANCH" "$BUILD_INPUT_SUSFS_COMMIT_HASH_OR_BRANCH")
# Dispatch workflows provide a SHA. The composite action also accepts a branch.
if [[ ! "$ref" =~ ^[0-9a-f]{40}$ ]]; then
  repo=https://gitlab.com/simonpunk/susfs4ksu.git
  if [[ "$key" == android17-6.18 ]]; then repo=https://github.com/LingLuo17/susfs4ksu.git; fi
  ref=$(resolve_ref "$repo" "$ref")
fi
if [[ ! -d "$SUSFS_FOLDER" ]]; then
  susfs_snapshot "$key" "$ref" "$SUSFS_FOLDER"
fi
check_snapshot "$SUSFS_FOLDER" "$ref"
test -s "$SUSFS_FOLDER/kernel_patches/50_add_susfs_in_${SUSFS_KERNEL_BRANCH}.patch"
stamp=$(date -u -r "$SUSFS_FOLDER/kernel_patches/include/linux/susfs.h" '+%Y-%m-%d %H:%M:%S %z')
{
  echo "SUSFS_COMMIT_SHA=$ref"
  echo "SUSFS_COMMIT_DATE=$stamp"
} >> "$GITHUB_ENV"
