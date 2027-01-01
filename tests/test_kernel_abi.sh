#!/usr/bin/env bash
set -euo pipefail
root=$(cd "$(dirname "$0")/.." && pwd)
tmp=$(mktemp -d)
trap 'rm -rf -- "$tmp"' EXIT
export TMPDIR="$tmp"
export COMMON_KERNEL_FOLDER="$tmp/kernel" ARTIFACTS_FOLDER="$tmp/artifacts"
export OP_MODEL=example OP_OS_VERSION=C17 BUILD_INPUT_ABI_PREV_SYMVERS_DIR="$tmp/prev"
out="$COMMON_KERNEL_FOLDER/out"
gki="$COMMON_KERNEL_FOLDER/gki/aarch64"
entry=abi-example_C17
archive="$ARTIFACTS_FOLDER/$entry.tar.gz"
mkdir -p "$out" "$gki/symbols" "$ARTIFACTS_FOLDER" "$tmp/prev/$entry"

# The changed symbol is outside the vendor list. Missing module exports
# should only be flagged when modules were actually built.
cat > "$gki/abi.stg" <<'EOF'
elf_symbol {
  name: "changed"
  crc: 0x12345678
}
elf_symbol {
  name: "module_only"
  crc: 0x11111111
}
EOF
echo module_only > "$gki/symbols/base"
echo '0x12345678 changed' > "$tmp/prev/$entry/Module.symvers"
echo '0x22222222 changed vmlinux' > "$out/vmlinux.symvers"
: > "$out/Module.symvers"

check_report() {
  local branch=$1 debug=$2 file=$3 scope=$4
  rm -f "$archive"
  OP_BRANCH="$branch" BUILD_INPUT_DEBUG="$debug" \
    bash -eo pipefail "$root/scripts/build/check_kernel_abi.sh" > "$tmp/log"
  if grep -Eq '::(warning|error|notice)' "$tmp/log"; then exit 1; fi
  tar -xOzf "$archive" abi-check.txt > "$tmp/report"
  if [[ "$file" == none ]]; then
    grep -q 'no candidate symbol CRCs' "$tmp/report"
    if grep -q 'CRC fingerprint' "$tmp/log"; then exit 1; fi
    return
  fi
  grep -Fxq "CRC fingerprint: $(sha256sum < "$out/$file" | cut -c1-16) ($file)" "$tmp/log"
  grep -Fq "scope=$scope, crc-changed-scope=full" "$tmp/report"
  grep -Fq 'GKI crc-changed (1)' "$tmp/report"
  grep -Fq 'PREV crc-changed (1)' "$tmp/report"
  tar -xOzf "$archive" Module.symvers | grep -q "^$(cut -d' ' -f1 "$out/$file")"
  if [[ "$scope" == full ]]; then
    grep -Fq 'GKI missing (1)' "$tmp/report"
  else
    grep -Fq 'missing: 1 (not warned: 1)' "$tmp/report"
  fi
}
check_report wild/sm8975 false vmlinux.symvers vmlinux
check_report wild/mt6993 true vmlinux.symvers vmlinux
echo '0x33333333 changed vmlinux' > "$out/Module.symvers"
check_report wild/mt6993 true Module.symvers full
check_report wild/sm8975 false Module.symvers vmlinux
rm "$out/Module.symvers" "$out/vmlinux.symvers"
check_report wild/sm8975 false none vmlinux

# Record which patch the real routing logic selects for each device.
export GITHUB_WORKSPACE="$tmp" KERNEL_PATCHES_FOLDER="$tmp/patches" OP_RUST_BUILD=false
mkdir -p "$tmp/scripts/build" "$COMMON_KERNEL_FOLDER/arch/arm64/configs"
: > "$tmp/scripts/build/configure_kernel.sh"
: > "$COMMON_KERNEL_FOLDER/arch/arm64/configs/gki_defconfig"
patch() { cat >> "$GITHUB_WORKSPACE/applied"; }
export -f patch
check_patch() {
  local dir="$KERNEL_PATCHES_FOLDER/common/droidspaces" expected="$4"
  mkdir -p "$dir"
  echo "$4" > "$dir/fix_sysvipc_kabi_$4.patch"
  if [[ "$1" == 5.10 ]]; then
    echo padding > "$dir/fix_abi_padding_for_posix_mqueue.patch"
    expected+=$'\npadding'
  fi
  : > "$dir/fix_anon_dev_order_$1.patch"
  : > "$dir/0001-Return-ghost-task-if-task-is-null-and-is-requested-b.patch"
  : > "$tmp/applied"
  KERNEL_VER="$1" ANDROID_VER="$2" OP_BRANCH="$3" \
    bash "$root/scripts/build/apply_droidspaces.sh" > "$tmp/log"
  [[ $(cat "$tmp/applied") == "$expected" ]]
}
check_patch 6.18 android17 wild/sm8975 6.12_and_above
check_patch 6.12 android16 wild/mt6789 6.12_and_above
check_patch 6.1 android14 wild/sm8550 1_2_3
check_patch 5.15 android13 wild/mt6835 6_7_8
check_patch 5.10 android12 wild/mt6789 bypass_a16-6.12_below
echo 'Kernel ABI and Droidspaces tests passed'
