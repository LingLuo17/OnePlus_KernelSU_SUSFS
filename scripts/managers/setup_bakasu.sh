#!/usr/bin/env bash
set -euo pipefail
echo "::group::Add BakaSU"
source "$(dirname "$0")/driver_common.sh" BakaSU
cd "$KERNEL_PLATFORM_FOLDER"
KSU_INPUT="${BUILD_INPUT_KSU_BRANCH_OR_HASH:-$KSU_BRANCH}"
setup_file="$GITHUB_WORKSPACE/upstream/bakasu-setup.sh"
if [[ -s "$setup_file" ]]; then
  bash "$setup_file" "$KSU_INPUT"
else
  curl --fail --location --proto '=https' --connect-timeout 30 --max-time 120 --retry 3 -sS \
    "https://raw.githubusercontent.com/Baka-SU/BakaSU/main/kernel/setup.sh" | bash -s "$KSU_INPUT"
fi
checkout_manager
bash "$manager_dir/set_version_label.sh" "$KSU_FOLDER" bakasu

"$COMMON_KERNEL_FOLDER/scripts/config" --file "$COMMON_KERNEL_FOLDER/arch/arm64/configs/gki_defconfig" \
  -e KSU \
  --set-str KSU_FULL_NAME_FORMAT "%TAG_NAME%-%COMMIT_SHA%@%REPO_NAME%"

record_driver
echo "::endgroup::"
