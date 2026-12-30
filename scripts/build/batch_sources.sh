#!/usr/bin/env bash
# Share one source archive across the device matrix. Only baseline needs gh.
set -euo pipefail

case "${1:-}" in
  baseline)
    tag=$(gh release list --limit 30 --exclude-drafts --json tagName \
      --jq '[.[] | select(.tagName != "toolchain-cache" and .tagName != "ccache-cache")][0].tagName // empty' || true)
    mkdir -p upstream
    if [[ -n "$tag" ]] && gh release download "$tag" --pattern abi-symvers.tar.gz --dir upstream; then
      echo "Using ABI baseline from $tag"
    else
      echo "Previous ABI baseline unavailable"
    fi
    ;;
  pack)
    source "$(dirname "$0")/source_archives.sh"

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
    ;;
  unpack)
    tar -xzf upstream-snapshots/upstream-sources.tar.gz --no-same-owner
    mv upstream/kernel_patches kernel_patches
    if [[ "${USE_SUSFS}" == true ]]; then
      mv "upstream/$GKI_KEY" susfs4ksu
    fi
    if [[ -s upstream/abi-symvers.tar.gz ]]; then
      mkdir -p abi-prev
      tar -xzf upstream/abi-symvers.tar.gz -C abi-prev "./$ABI_ENTRY/Module.symvers" 2>/dev/null ||
        echo "No previous ABI baseline for $ABI_ENTRY"
    fi
    rm -f upstream-snapshots/upstream-sources.tar.gz upstream/abi-symvers.tar.gz
    ;;
  *) echo "Usage: $0 baseline|pack|unpack" >&2; exit 2 ;;
esac
