#!/usr/bin/env bash
set -euo pipefail
echo "::group::Add USB based ADB gating support"
cd "$COMMON_KERNEL_FOLDER"

python3 "$GITHUB_WORKSPACE/scripts/oneplus_compat/apply_usbadb_gate.py" \
  "$COMMON_KERNEL_FOLDER" "$KSU_FOLDER" "$KERNEL_PATCHES_FOLDER"

"$COMMON_KERNEL_FOLDER/scripts/config" --file "$COMMON_KERNEL_FOLDER/arch/arm64/configs/gki_defconfig" -e USBADB_GATE

case "$OP_BRANCH" in
  wild/sm*)
    "$COMMON_KERNEL_FOLDER/scripts/config" --file "$COMMON_KERNEL_FOLDER/arch/arm64/configs/gki_defconfig" \
      --set-str USBADB_GATE_UDC_STATE "/sys/class/udc/a600000.dwc3/state"
  ;;
  *)
    "$COMMON_KERNEL_FOLDER/scripts/config" --file "$COMMON_KERNEL_FOLDER/arch/arm64/configs/gki_defconfig" \
      --set-str USBADB_GATE_UDC_STATE "/sys/class/udc/11200000.usb/state"
  ;;
esac

echo "✅ USB based ADB gating support patch applied"
echo "::endgroup::"
