#!/usr/bin/env bash
set -euo pipefail
root=$(cd "$(dirname "$0")/.." && pwd)
work=$(mktemp -d)
trap 'rm -rf -- "$work"' EXIT
export GITHUB_OUTPUT="$work/output" GITHUB_ENV="$work/env"
export KERNEL_PLATFORM_FOLDER="$work/platform" COMMON_KERNEL_FOLDER="$work/platform/common"
export OP_ANDROID_VERSION=android17 OP_KERNEL_VERSION=6.18
validate="$root/scripts/build/validate_kernel_image.sh"
image="$COMMON_KERNEL_FOLDER/out/arch/arm64/boot/Image"
mkdir -p "$(dirname "$image")"

# The directory name contains arm64 even when the file is plain text.
printf 'invalid image\n' > "$image"
if bash "$validate" > "$work/log"; then exit 1; fi
grep -q 'Image is not ARM64' "$work/log"

# The arm64 Image header has its magic at byte 56.
: > "$image"
truncate -s 56 "$image"
printf 'ARM\x64\0\0\0\0Linux version 6.18.21 #1\n' >> "$image"
truncate -s 7M "$image"
bash "$validate"
grep -Fxq "image_path=$image" "$GITHUB_OUTPUT"
grep -Fxq "image_sha256=$(sha256sum "$image" | cut -d' ' -f1)" "$GITHUB_OUTPUT"
