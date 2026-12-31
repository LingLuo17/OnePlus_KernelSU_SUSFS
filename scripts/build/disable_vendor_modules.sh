#!/usr/bin/env bash
set -euo pipefail
echo "::group::Disabling Vendor / Kernel Modules"
cd "$COMMON_KERNEL_FOLDER"

# Define modules that MUST NEVER be blacklisted
RISKY_MODULES=("coresight" "rust_binder" "msm_kgsl" "camera" "oplusboot" "rmnet_wlan" "rmnet_core" "msm_drm" "cnss2" "oplus_chg_v2" "reboot_mode" "rfkill" "bootloader_log")

# Older or external SM8975 configs may still block the Adreno driver's dependencies.
if [[ ${OP_BRANCH:-} == wild/sm8975 ]]; then
  RISKY_MODULES+=(coresight_qmi qmi_helpers)
fi

declare -a modules=()
IFS=',' read -ra ADDR <<< "$OP_BLACKLIST_MODULES"
for mod in "${ADDR[@]}"; do
  [[ -n "$mod" ]] && modules+=("$mod")
done

if [ "$OP_BBR" = "true" ] || [ "$OP_BBR3" = "true" ]; then
  if [[ ! " ${modules[*]} " =~ " oplus_network_tuning " ]]; then
    modules+=("oplus_network_tuning")
  fi
  if [[ ! " ${modules[*]} " =~ " oplus_networks_tuning " ]]; then
    modules+=("oplus_networks_tuning")
  fi
fi

# Safety Validation Loop (Filter out risky modules)
declare -a validated_modules=()
for mod in "${modules[@]}"; do
  is_risky=false

  # Check if current module matches any risky module
  for risky in "${RISKY_MODULES[@]}"; do
    if [ "$mod" = "$risky" ]; then
      is_risky=true
      echo "⚠️ WARNING: Blocked attempt to blacklist protected module: $mod"
      break
    fi
  done

  # Only keep the module if it's safe
  if [ "$is_risky" = false ]; then
    validated_modules+=("$mod")
  fi
done

if [ ${#validated_modules[@]} -gt 0 ]; then
  RAW_JOINED=$(IFS=,; echo "${validated_modules[*]}")
  RESULT_LIST="\"${RAW_JOINED}\""
else
  RESULT_LIST='""'
fi

echo "Disabling following kernel modules: ${RESULT_LIST}"

"$COMMON_KERNEL_FOLDER/scripts/config" --file "$COMMON_KERNEL_FOLDER/arch/arm64/configs/gki_defconfig" --set-str DEBLOAT_VENDOR_MODULES "${RAW_JOINED:-}"

KERNEL_VERSION="${KERNEL_VER-}"
MIN_VERSION="5.16"
if [ "$(printf '%s\n' "$KERNEL_VERSION" "$MIN_VERSION" | sort -V | head -n1)" = "$KERNEL_VERSION" ]; then
  patch -p1 < "$KERNEL_PATCHES_FOLDER/common/vendor_modules/0001-Support-conditional-vendor-modules-blacklisting-5.15-and-below.patch"
else
  patch -p1 < "$KERNEL_PATCHES_FOLDER/common/vendor_modules/0001-Support-conditional-vendor-modules-blacklisting-6.1-and-above.patch"
fi

echo "::endgroup::"
