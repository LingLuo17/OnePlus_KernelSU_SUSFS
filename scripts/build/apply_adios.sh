#!/usr/bin/env bash
set -euo pipefail
echo "::group::Add ADIOS I/O Scheduler"
cd "$COMMON_KERNEL_FOLDER"

ADIOS_FOLDER="$KERNEL_PATCHES_FOLDER/common/adios"
case "$TKERNEL_VER" in
  6.1.57|6.1.75)
    echo "::error::ADIOS has no patch for $TKERNEL_VER"
    exit 1
    ;;
  6.1.115)
    PATCH_FILE="$ADIOS_FOLDER/adios_ioscheduler_6.1.patch"
    if [[ "$OP_BRANCH" == wild/mt* ]]; then
      PATCH_FILE="$ADIOS_FOLDER/adios_ioscheduler_6.1_mt6989.patch"
    fi
    ;;
  *) PATCH_FILE="$ADIOS_FOLDER/adios_ioscheduler_$KERNEL_VER.patch" ;;
esac

if [ ! -f "$PATCH_FILE" ]; then
  echo "::error::ADIOS patch not found: $PATCH_FILE"
  find "$ADIOS_FOLDER" -maxdepth 2 -type f -iname "*adios*" -print || true
  exit 1
fi

if [ -f "block/adios.c" ]; then
  echo "ADIOS source already exists. Skipping patch."
else
  echo "Applying $(basename "$PATCH_FILE")"
  patch -p1 --ignore-whitespace -F 3 < "$PATCH_FILE" \
    || { echo "::error::ADIOS patch did not apply"; exit 1; }
fi

"$COMMON_KERNEL_FOLDER/scripts/config" --file "$COMMON_KERNEL_FOLDER/arch/arm64/configs/gki_defconfig" -e MQ_IOSCHED_ADIOS
"$COMMON_KERNEL_FOLDER/scripts/config" --file "$COMMON_KERNEL_FOLDER/arch/arm64/configs/gki_defconfig" -e MQ_IOSCHED_DEFAULT_ADIOS

echo "✅ ADIOS I/O Scheduler applied"
echo "::endgroup::"
