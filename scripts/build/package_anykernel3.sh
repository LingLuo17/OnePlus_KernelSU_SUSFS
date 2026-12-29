#!/usr/bin/env bash
set -euo pipefail
echo "::group::Create kernel ZIP package"

# Package the exact file selected by the image validation step.
cp "$IMAGE_PATH" "$AK3_FOLDER/Image"

python3 "$(dirname "$0")/../ak3/patch_installer.py" "$AK3_FOLDER/tools/ak3-core.sh"
cd "$AK3_FOLDER"

sed -i 's/do.check_boot_version=.*/do.check_boot_version=1/' anykernel.sh
grep -q "^do.check_boot_version=1" anykernel.sh || { echo "::error::check_boot_version sed did not apply"; exit 1; }

if [ "$OP_BBG" = "true" ]; then
  case "$OP_BRANCH" in
    wild/sm8850|wild/sm8845)
      echo "Applying BBG efisp abl whitelist control patch"
      patch -p1 < "$KERNEL_PATCHES_FOLDER/common/bbg/0001-Enable-volume-input-to-enable-bbg-efisp-patch.patch"
    ;;
  esac
fi

# <ksu_variant>-<ksu_version>-<model>-<kernel_version>-<os_version>-AnyKernel3
# The artifact name keeps the original short X.Y.Z kernel version on
# purpose: only the kernel's own release (uname -r) carries the complete
# stock-format string now (see KERNEL_RELEASE).
# MODEL_FLAT carries a "-<x.y.z>" kernel sub-version tail for some devices
# (e.g. OnePlus-Ace5-RACE-6.1.115); strip any trailing version tail so the
# version is not printed twice next to ZIP_KERNEL_VER, even when the
# config-stem version has drifted from what the pinned manifest actually
# builds (the zip name then tracks the built version).
ZIP_KERNEL_VER="${KERNEL_FULL_VER#*-}"
if [[ "$MODEL_FLAT" =~ ^(.*)-[0-9]+\.[0-9]+\.[0-9]+$ ]]; then
  ZIP_MODEL="${BASH_REMATCH[1]}"
else
  ZIP_MODEL="$MODEL_FLAT"
fi
ZIP_NAME="${BUILD_INPUT_KSU_TYPE}-${KSUVER:-unknown}-${ZIP_MODEL}-${ZIP_KERNEL_VER}-ColorOS${OP_OS_VERSION#C}-AnyKernel3.zip"
mkdir -p "$ARTIFACTS_FOLDER"
echo "kernel_release=$KERNEL_RELEASE" >> "$GITHUB_OUTPUT"

echo "Creating flashable ZIP: $ZIP_NAME"

if ! zip -r9 "$ZIP_NAME" ./* \
     -x "*.git*" \
     -x "$ZIP_NAME" \
     -x "README.md" 2>&1 | tee /tmp/zip.log; then
  echo "::error::Failed to create ZIP package"
  exit 1
fi

mv "$ZIP_NAME" "$ARTIFACTS_FOLDER/"

find "$ARTIFACTS_FOLDER" -maxdepth 1 -type f ! -name "$ZIP_NAME" -delete

ZIP_SIZE=$(stat -c%s "$ARTIFACTS_FOLDER/$ZIP_NAME")
ZIP_SHA256=$(sha256sum "$ARTIFACTS_FOLDER/$ZIP_NAME" | awk '{print $1}')
printf 'zip_sha256=%s\n' "$ZIP_SHA256" >> "$GITHUB_OUTPUT"

echo "zip_name=$ZIP_NAME" >> "$GITHUB_OUTPUT"
echo "ZIP_NAME=$ZIP_NAME" >> "$GITHUB_ENV"

echo ""
echo "✅ Kernel ZIP created successfully"
echo "   Name: $ZIP_NAME"
echo "   Size: $(numfmt --to=iec-i --suffix=B "$ZIP_SIZE")"
echo "   SHA256: $ZIP_SHA256"
echo "::endgroup::"
