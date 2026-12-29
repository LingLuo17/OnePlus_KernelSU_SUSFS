#!/usr/bin/env bash
set -euo pipefail
root=$(cd "$(dirname "$0")/.." && pwd)
tmp=$(mktemp -d)
trap 'rm -rf -- "$tmp"' EXIT
config="$tmp/.config"
validator="$root/scripts/build/validate_manager_config.sh"

expect_failure() {
  if bash "$validator" "$manager" "$config" > "$tmp/report" 2>&1; then
    echo "Unexpectedly accepted $manager with invalid $1"
    exit 1
  fi
  grep -Fq "$1" "$tmp/report"
}

for manager in KernelSU KernelSU-Next SukiSU-Nova BakaSU FinaSU; do
  required=(CONFIG_KSU CONFIG_KSU_SUSFS)
  case "$manager" in
    SukiSU-Nova) required+=(CONFIG_KSU_SUSFS_INLINE_HOOK) ;;
    FinaSU) required+=(CONFIG_KSU_HOOK_SUSFS_INLINE CONFIG_KSU_SUSFS_SUS_PATH) ;;
  esac
  printf '%s=y\n' "${required[@]}" > "$tmp/valid"
  bash "$validator" "$manager" "$tmp/valid"
  for option in "${required[@]}"; do
    grep -vxF "$option=y" "$tmp/valid" > "$config"
    expect_failure "$option=y"
    echo "# $option is not set" >> "$config"
    expect_failure "$option=y"
    sed "s/^$option=y$/$option=m/" "$tmp/valid" > "$config"
    expect_failure "$option=y"
  done
done

manager=unknown
expect_failure "Unknown KernelSU variant"
manager=KernelSU
config="$tmp/missing"
expect_failure "missing or empty"
