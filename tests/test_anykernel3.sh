#!/usr/bin/env bash
# Exercise the actual packager with a synthetic Image and a minimal AK3 tree.
set -euo pipefail
root=$(cd "$(dirname "$0")/.." && pwd)
work=$(mktemp -d)
trap 'rm -rf -- "$work"' EXIT
export AK3_FOLDER="$work/AnyKernel3" ARTIFACTS_FOLDER="$work/output"
export GITHUB_ENV="$work/env" GITHUB_OUTPUT="$work/results" IMAGE_PATH="$work/kernel"
export OP_BBG=false MODEL_FLAT=OnePlus-16-6.18.21 KERNEL_FULL_VER=android17-6.18.21
export OP_OS_VERSION=C17 KERNEL_RELEASE=6.18.21-android17 BUILD_INPUT_KSU_TYPE=SukiSU-Nova KSUVER=31234
mkdir -p "$AK3_FOLDER/tools"
echo image > "$IMAGE_PATH"
echo do.check_boot_version=0 > "$AK3_FOLDER/anykernel.sh"
core="$AK3_FOLDER/tools/ak3-core.sh"
cat > "$core" <<'EOF'
check_boot_version() {
  dev_ver=$(extract_kernel_version "$BLOCK")
}
EOF
package="$root/scripts/build/package_anykernel3.sh"
bash "$package"
zip="$ARTIFACTS_FOLDER/SukiSU-Nova-31234-OnePlus-16-6.18.21-ColorOS17-AnyKernel3.zip"
unzip -p "$zip" Image | cmp - "$IMAGE_PATH"
unzip -p "$zip" anykernel.sh | grep -Fx 'do.check_boot_version=1'
unzip -p "$zip" tools/ak3-core.sh > "$work/installer"
sh -n "$work/installer"
grep -Fq 'dev_ver=$(extract_kernel_version "$boot_dump")' "$work/installer"
grep -Fxq "zip_sha256=$(sha256sum "$zip" | cut -d' ' -f1)" "$GITHUB_OUTPUT"
bash "$package"
cmp "$work/installer" "$core"
# A changed upstream layout must stop packaging instead of silently skipping the check.
echo '# unknown installer' > "$core"
if bash "$package" > "$work/log" 2>&1; then exit 1; fi
grep -q 'Expected one AK3 boot version check' "$work/log"
