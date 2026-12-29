#!/usr/bin/env bash
set -euo pipefail
echo "::group::Apply Other patches"
cd "$COMMON_KERNEL_FOLDER"
KERNEL_VERSION="${KERNEL_VER-}"
MIN_VERSION="5.16"
if [ "$(printf '%s\n' "$KERNEL_VERSION" "$MIN_VERSION" | sort -V | head -n1)" = "$KERNEL_VERSION" ]; then
  echo "Patching ptrace!"
  patch -p1 -F 3 < "$KERNEL_PATCHES_FOLDER/gki_ptrace.patch"
else
  echo "Kernel >= $MIN_VERSION, skipping ptrace patch"
fi

# ZyC clang 19.0.0git hashes __counted_by__ (genksyms), while the GKI
# reference compiler does not: on affected sm8750 trees this changes
# icc_* CRCs (struct icc_path reqs[] __counted_by(num_nodes)).
# Disable the attribute there to restore reference CRCs.
if [ "${OP_BRANCH:-}" = "wild/sm8750" ] && [ -n "${OP_ZYC_COMPILER:-}" ]; then
  case "${KERNEL_FULL_VER:-}" in
    android15-6.6.30|android15-6.6.56|android15-6.6.57)
      countedby_hdr="include/linux/compiler_attributes.h"
      if grep -q '^#if __has_attribute(__counted_by__)$' "$countedby_hdr"; then
        sed -i 's|^#if __has_attribute(__counted_by__)$|#if 0 /* Wild: disable for ZyC/GKI CRC parity */|' "$countedby_hdr"
        echo "✅ Disabled __counted_by__ (${KERNEL_FULL_VER}) for GKI CRC parity"
      fi
      ;;
  esac
fi

if [ "$OP_HMBIRD" = true ]; then
  echo "Patching hmbird!"
  HMBIRD_MODEL=$(echo "$OP_MODEL" | sed 's/-[0-9]\+\.[0-9]\+\.[0-9]\+$//')
  case "$OP_MODEL" in
    OP-ACE-5-ULTRA-6.6.50|OP-ACE-5-PRO-6.6.30|OP13-6.6.30|OP13-CPH-6.6.56|OP13T-6.6.89|OP13-6.6.89|OP-ACE-5-PRO-6.6.89|OP-PAD-2-PRO-6.6.89|OP-PAD-3-SM8750-6.6.89|OP-ACE-6-6.6.89)
      FENGCHI_DIR="$KERNEL_PATCHES_FOLDER/oneplus/hmbird/deprecated" ;;
    *)
      FENGCHI_DIR="$KERNEL_PATCHES_FOLDER/oneplus/hmbird" ;;
  esac
  dos2unix "$FENGCHI_DIR/fengchi_${HMBIRD_MODEL}_${PATCH_OS_VERSION}.patch"
  # 6.6.89 等较新的一加源码在 task_struct 多插了一个 dmabuf_info KABI 槽，
  # fengchi 补丁里 sched.h 的 hunk 上下文随之失配：hunk 被丢弃生成 .rej，
  # set -e 让本步骤在编译前就退出（编译尝试次数 0）。这里按实际布局重写
  # 该 hunk，保留厂商的 dmabuf_info 槽；布局一致的机型自动跳过。
  python3 "$GITHUB_WORKSPACE/scripts/oneplus_compat/fix_hmbird_patch_drift.py" \
    "$COMMON_KERNEL_FOLDER" \
    "$FENGCHI_DIR/fengchi_${HMBIRD_MODEL}_${PATCH_OS_VERSION}.patch"
  patch -p1 -F 3 < "$FENGCHI_DIR/fengchi_${HMBIRD_MODEL}_${PATCH_OS_VERSION}.patch"
  dos2unix "$KERNEL_PATCHES_FOLDER/oneplus/hmbird/overwriter.patch"
  patch -p1 -F 3 < "$KERNEL_PATCHES_FOLDER/oneplus/hmbird/overwriter.patch"
  chmod +x ./drivers/of/overwriter/overwrite_configs/convert_configs.sh
  dos2unix "$KERNEL_PATCHES_FOLDER/oneplus/hmbird/hmbird_config.patch"
  patch -p1 -F 3 < "$KERNEL_PATCHES_FOLDER/oneplus/hmbird/hmbird_config.patch"
else
  echo "Hmbird not enabled, skipping fengchi patch"
fi

overlay_patch="$KERNEL_PATCHES_FOLDER/oneplus/module_overlay/0001-module-Add-module-intercept-and-overlay-mechanism-$ANDROID_VER-$KERNEL_VER.patch"
if [[ "$KERNEL_VER" == "6.18" && ! -f "$overlay_patch" ]]; then
  echo "No module overlay patch for $ANDROID_VER-$KERNEL_VER, using stock module loading"
  echo "::endgroup::"
  exit 0
fi
echo "Patching module intercept and overlay mechanism"
patch -p1 < "$overlay_patch"
if [ -d "$COMMON_KERNEL_FOLDER/kernel/module/module_overlay/" ]; then
  chmod +x ./kernel/module/module_overlay/convert_overlay.sh
elif [ -d "$COMMON_KERNEL_FOLDER/kernel/module_overlay/" ]; then
  chmod +x ./kernel/module_overlay/convert_overlay.sh
fi

copied_modules=""
SOC="${OP_BRANCH#*/}"

declare -A selected_file=()
declare -A selected_priority=()
selected_count=0

# Define suffixes in order of priority (1 to 7)
suffixes=(
  "_${OP_MODEL}_${PATCH_OS_VERSION}_${KERNEL_FULL_VER}.ko"
  "_${SOC}_${PATCH_OS_VERSION}_${KERNEL_FULL_VER}.ko"
  "_${OP_MODEL}_${PATCH_OS_VERSION}.ko"
  "_${SOC}_${PATCH_OS_VERSION}.ko"
  "_${OP_MODEL}.ko"
  "_${SOC}.ko"
  "_${KERNEL_FULL_VER}.ko"
)

while IFS= read -r -d '' file; do
  filename="${file##*/}"
  module_name=""
  priority=0

  exact_module_name=$(modinfo -F name "$file" 2>/dev/null)

  # Evaluate priorities by iterating through the ordered suffixes
  for i in "${!suffixes[@]}"; do
    suffix="${suffixes[$i]}"
    if [[ "$filename" == *"$suffix" ]]; then
      extracted_name="${filename%"$suffix"}"
      extracted_normalized="${extracted_name//-/_}"

      if [[ "$extracted_normalized" == "$exact_module_name" ]]; then
        module_name="$extracted_name"
        priority=$((i + 1))
      fi

      break # Match found, stop checking lower priorities
    fi
  done

  # File did not match any supported naming pattern.
  [[ -n "$module_name" ]] || continue

  if [[ -z "${selected_priority[$module_name]+exists}" ]]; then
    echo "New module: $file"
    selected_file["$module_name"]="$file"
    selected_priority["$module_name"]="$priority"
    selected_count=$((selected_count + 1))
  elif (( priority < selected_priority["$module_name"] )); then
    echo "Existing module: $file ; replace with a higher-priority variant."
    selected_file["$module_name"]="$file"
    selected_priority["$module_name"]="$priority"
  fi
done < <(find "$KERNEL_PATCHES_FOLDER/oneplus/module_overlay/modules/" -type f -name '*.ko' -print0)

if (( selected_count == 0 )); then
  echo "No matching kernel modules found."
fi

for module_name in "${!selected_file[@]}"; do
  file="${selected_file[$module_name]}"
  priority="${selected_priority[$module_name]}"
  echo "Copying module '$module_name' priority=$priority: $file"

  dest_path=""
  if [ -d "$COMMON_KERNEL_FOLDER/kernel/module/module_overlay/modules/" ]; then
    dest_path="$COMMON_KERNEL_FOLDER/kernel/module/module_overlay/modules/${module_name}.ko"
  elif [ -d "$COMMON_KERNEL_FOLDER/kernel/module_overlay/modules/" ]; then
    dest_path="$COMMON_KERNEL_FOLDER/kernel/module_overlay/modules/${module_name}.ko"
  fi

  if [ -n "$dest_path" ]; then
    cp -v -- "$file" "$dest_path"
  fi

  if [ -z "$copied_modules" ]; then
    copied_modules="$dest_path"
  else
    copied_modules="$copied_modules:$dest_path"
  fi
done

echo "CCACHE_EXTRAFILES=$copied_modules" >> "$GITHUB_ENV"

echo "✅ Other patches applied"
echo "::endgroup::"
