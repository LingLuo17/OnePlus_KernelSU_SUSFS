#!/usr/bin/env bash
set -euo pipefail
echo "::group::Add BBG LSM"
cd "$KERNEL_PLATFORM_FOLDER"
echo "Adding BBG..."
bbg_setup_prefetched="$GITHUB_WORKSPACE/upstream/bbg-setup.sh"
if [ -n "$bbg_setup_prefetched" ] && [ -f "$bbg_setup_prefetched" ]; then
  bbg_setup_file="$bbg_setup_prefetched"
  echo "✅ Using prefetched BBG setup.sh ($bbg_setup_file)"
else
  bbg_setup_url="https://github.com/vc-teahouse/Baseband-guard/raw/main/setup.sh"
  bbg_setup_file="$(mktemp)"
  bbg_setup_ok=0
  for attempt in 1 2 3 4 5; do
    if curl -fsSL --proto '=https' --connect-timeout 30 --max-time 120 "$bbg_setup_url" -o "$bbg_setup_file" \
       && [ -s "$bbg_setup_file" ] && head -n 1 "$bbg_setup_file" | grep -q '^#!'; then
      bbg_setup_ok=1
      break
    fi
    echo "::warning::BBG setup.sh download failed (attempt $attempt/5); backing off..."
    sleep $(( attempt * 5 + RANDOM % 6 ))
  done
  if [ "$bbg_setup_ok" != 1 ]; then
    echo "::error::Failed to download BBG setup.sh after 5 attempts"
    exit 1
  fi
fi
bash "$bbg_setup_file" main
if [ "$bbg_setup_file" != "$bbg_setup_prefetched" ]; then
  rm -f "$bbg_setup_file"
fi
"$COMMON_KERNEL_FOLDER/scripts/config" --file "$COMMON_KERNEL_FOLDER/arch/arm64/configs/gki_defconfig" -e BBG
sed -i '/^config LSM$/,/^help$/{ /^[[:space:]]*default/ { /baseband_guard/! s/selinux/selinux,baseband_guard/ } }' common/security/Kconfig
grep -q "baseband_guard" common/security/Kconfig || { echo "::error::BBG LSM sed did not apply"; exit 1; }

case "$OP_BRANCH" in
  wild/sm8850|wild/sm8845)
    echo "Applying BBG efisp abl whitelist patch"
    BBG_HELPER="Baseband-guard/blkdev_helper.c"
    BBG_INCLUDE='#include <linux/kstrtox.h>'
    grep -qF "$BBG_INCLUDE" "$BBG_HELPER" || \
      sed -i "/^#include \"blkdev_helper.h\"$/a $BBG_INCLUDE" "$BBG_HELPER"
    # setup.sh now adds blk.h here, so the old include hunk fails
    # even though kstrtox.h is still needed for kstrtobool().
    perl -0pe 's/^@@ [^\n]*\n(?:(?!^@@ ).)*?kstrtox\.h[^\n]*\n(?:(?!^@@ ).)*?(?=^@@ |^diff --git|\z)//ms' \
      "$KERNEL_PATCHES_FOLDER/common/bbg/0001-Enable-abl-and-efisp-flashing-for-efisp-exploit-devices.patch" \
      | patch -p1
  ;;
esac

echo "✅ BBG LSM added"
echo "::endgroup::"
