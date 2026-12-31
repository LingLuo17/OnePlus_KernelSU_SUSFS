#!/usr/bin/env bash
# Share one source archive across the device matrix. Only baseline needs gh.
set -euo pipefail

case "${1:-}" in
  baseline)
    # A run without ABI artifacts must not mask an older usable baseline.
    mkdir -p upstream
    archive=upstream/abi-symvers.tar.gz
    tags=$(gh release list --repo "$GITHUB_REPOSITORY" --limit 30 --exclude-drafts --json tagName \
      --jq '[.[] | select(.tagName != "toolchain-cache" and .tagName != "ccache-cache") | .tagName][:5][]' || true)
    while IFS= read -r tag; do
      [[ -n "$tag" ]] || continue
      for attempt in 1 2; do
        if gh release download "$tag" --repo "$GITHUB_REPOSITORY" --pattern abi-symvers.tar.gz --output - > "$archive.tmp" &&
           tar -tzf "$archive.tmp" 2>/dev/null | grep -E '^\./abi-[^/]+/Module\.symvers$' >/dev/null; then
          mv "$archive.tmp" "$archive"
          echo "Using ABI baseline from $tag"
          exit 0
        fi
        echo "ABI baseline unavailable for $tag (attempt $attempt)"
        rm -f "$archive.tmp"
        if [[ $attempt == 1 ]]; then sleep 2; fi
      done
    done <<< "$tags"
    echo "Previous ABI baseline unavailable"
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
