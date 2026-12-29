#!/usr/bin/env bash
set -euo pipefail

manager=$1
config=$2
[[ -s "$config" ]] || { echo "::error::$manager: missing or empty $config"; exit 1; }

required=(KSU KSU_SUSFS)
case "$manager" in
  KernelSU|KernelSU-Next|BakaSU) ;;
  SukiSU-Nova) required+=(KSU_SUSFS_INLINE_HOOK) ;;
  FinaSU) required+=(KSU_HOOK_SUSFS_INLINE KSU_SUSFS_SUS_PATH) ;;
  *) echo "::error::Unknown KernelSU variant: $manager"; exit 1 ;;
esac

failed=false
for option in "${required[@]}"; do
  key=CONFIG_$option
  actual=$(grep -E "^($key=|# $key is not set$)" "$config" || true)
  if [[ "$actual" != "$key=y" ]]; then
    echo "::error::$manager requires $key=y after olddefconfig (found: ${actual:-absent})"
    failed=true
  fi
done
[[ "$failed" == false ]] || exit 1
echo "$manager: verified ${required[*]} in $config"
