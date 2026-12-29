#!/usr/bin/env bash
set -euo pipefail
echo "::group::Apply NTSync patch"
cd "$COMMON_KERNEL_FOLDER"
if [[ "$KERNEL_VER" == "6.18" && -f drivers/misc/ntsync.c && -f include/uapi/linux/ntsync.h ]] \
   && grep -q '^config NTSYNC$' drivers/misc/Kconfig \
   && ! grep -A3 '^config NTSYNC$' drivers/misc/Kconfig | grep -q 'depends on BROKEN'; then
  "$COMMON_KERNEL_FOLDER/scripts/config" --file "$COMMON_KERNEL_FOLDER/arch/arm64/configs/gki_defconfig" -e NTSYNC
  echo "Using in-tree NTSync"
  echo "::endgroup::"
  exit 0
fi
NTSYNC_FOLDER="$KERNEL_PATCHES_FOLDER/common/ntsync"
GKI_KEY="${ANDROID_VER}-${KERNEL_VER}"
BRANCH_SUFFIX=$(basename "$OP_BRANCH")

NTSYNC_PATCH=""
case "$OP_MODEL" in
  OP10r|OP-ACE-2-5.10.209|OP-ACE-2V-5.10.209|OP-PAD-MT6983-5.10.209|\
  OP10pro-5.10.209|OP10t-5.10.209|OP-ACE-5.10.209|OP11r-5.10.209|\
  OP-NORD-3-5.10.209|OP-ACE-RACE-5.10.209)
    if [[ "$OP_OS_VERSION" == "C15" ]]; then
      NTSYNC_PATCH="$NTSYNC_FOLDER/ntsync_compat_android12-5.10_A14.patch"
    fi
    ;;
esac
if [ -n "$NTSYNC_PATCH" ]; then
  if [ ! -f "$NTSYNC_PATCH" ]; then
    echo "::error::NTSync compat patch not found for ${OP_MODEL}: $(basename $NTSYNC_PATCH)"
    exit 1
  fi
elif [ -f "$NTSYNC_FOLDER/ntsync_compat_${GKI_KEY}_${PATCH_OS_VERSION}.patch" ]; then
  NTSYNC_PATCH="$NTSYNC_FOLDER/ntsync_compat_${GKI_KEY}_${PATCH_OS_VERSION}.patch"
elif [ -f "$NTSYNC_FOLDER/ntsync_compat_${GKI_KEY}.patch" ]; then
  NTSYNC_PATCH="$NTSYNC_FOLDER/ntsync_compat_${GKI_KEY}.patch"
else
  echo "::error::NTSync patch not found for ${GKI_KEY} (Model: ${OP_MODEL}, ColorOS version: ${OP_OS_VERSION})"
  exit 1
fi

echo "Using patch: $(basename $NTSYNC_PATCH)"
if [ "$ANDROID_VER" = "android16" ] && [ "$KERNEL_VER" = "6.12" ]; then
  echo "Removing pre-existing ntsync files for android16-6.12"
  rm -f include/uapi/linux/ntsync.h
  rm -f drivers/misc/ntsync.c
fi

echo "Patching $(basename $NTSYNC_PATCH)!"
patch -p1 --forward < "$NTSYNC_PATCH"
echo "Patching ntsync_base!"
patch -p1 --forward < "$NTSYNC_FOLDER/ntsync_base.patch"
"$COMMON_KERNEL_FOLDER/scripts/config" --file "$COMMON_KERNEL_FOLDER/arch/arm64/configs/gki_defconfig" -e NTSYNC
echo "✅ NTSync patch applied"
echo "::endgroup::"
