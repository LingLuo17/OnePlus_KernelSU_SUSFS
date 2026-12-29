#!/usr/bin/env bash
set -euo pipefail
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
