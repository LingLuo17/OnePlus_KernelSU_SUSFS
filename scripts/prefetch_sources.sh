#!/usr/bin/env bash
# Prepare a single set of patch sources for every device in a batch.
set -euo pipefail

source "$(dirname "$0")/build/source_archives.sh"

refs=$(jq -r 'to_entries[] | "\(.key) \(.value)"' <<< "${SUSFS_REFS:?}")
kernel_snapshot "$KERNEL_PATCHES_SHA" upstream/kernel_patches
while read -r key sha; do
  [[ -n "$key" ]] || continue
  susfs_snapshot "$key" "$sha" "upstream/$key"
done <<< "$refs"

# Only BakaSU uses a remote kernel setup script in this fork.
if [[ "$KSU_VARIANT" == BakaSU ]]; then
  fetch https://raw.githubusercontent.com/Baka-SU/BakaSU/main/kernel/setup.sh upstream/bakasu-setup.sh
  grep -q '^#!' upstream/bakasu-setup.sh
fi
if [[ "$ENABLE_BBG" == true ]]; then
  if ! fetch https://github.com/vc-teahouse/Baseband-guard/raw/main/setup.sh upstream/bbg-setup.sh ||
     ! grep -q '^#!' upstream/bbg-setup.sh; then
    rm -f upstream/bbg-setup.sh
    echo "::warning::BBG prefetch failed. Device jobs will retry."
  fi
fi
tar -czf upstream-sources.tar.gz upstream
