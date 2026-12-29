#!/usr/bin/env bash
set -euo pipefail
echo "::group::Add SukiSU-Nova"
source "$(dirname "$0")/driver_common.sh" SukiSU-Nova
cd "$KERNEL_PLATFORM_FOLDER"
KSU_INPUT="${BUILD_INPUT_KSU_BRANCH_OR_HASH:-$KSU_BRANCH}"
SUKISU_REPO="$KSU_REPO_URL.git"
clone_sukisu() {
  local ref="$1"
  rm -rf KernelSU
  if [[ ! "$ref" =~ ^[0-9a-f]{40}$ ]] \
     && git clone --depth 1 --single-branch --no-tags --filter=blob:none --sparse \
          -b "$ref" "$SUKISU_REPO" KernelSU 2>/dev/null \
     && git -C KernelSU sparse-checkout set kernel uapi; then
    return 0
  fi
  rm -rf KernelSU
  mkdir -p KernelSU
  if git -C KernelSU init -q \
     && git -C KernelSU remote add origin "$SUKISU_REPO" \
     && git -C KernelSU sparse-checkout init --cone \
     && git -C KernelSU sparse-checkout set kernel uapi \
     && git -C KernelSU fetch --depth 1 --no-tags --filter=blob:none origin "$ref" 2>/dev/null \
     && git -C KernelSU checkout -q --detach FETCH_HEAD; then
    return 0
  fi
  rm -rf KernelSU
  git clone --filter=blob:none --no-checkout --no-tags "$SUKISU_REPO" KernelSU \
    && git -C KernelSU sparse-checkout init --cone \
    && git -C KernelSU sparse-checkout set kernel uapi \
    && git -C KernelSU checkout -q --detach "$ref"
}
for attempt in 1 2 3; do
  if clone_sukisu "$KSU_INPUT"; then
    break
  fi
  if [ "$attempt" -eq 3 ]; then
    echo "::error::拉取 SukiSU-Nova ($KSU_INPUT) 失败"
    exit 1
  fi
  echo "::warning::拉取 SukiSU-Nova ($KSU_INPUT) 失败（第 $attempt/3 次），10 秒后重试..."
  sleep 10
done

# 挂载到内核驱动树（等价于上游 kernel/setup.sh，避免其全量 git clone）
if [ -d "$COMMON_KERNEL_FOLDER/drivers" ]; then
  DRIVER_DIR="$COMMON_KERNEL_FOLDER/drivers"
elif [ -d "$KERNEL_PLATFORM_FOLDER/drivers" ]; then
  DRIVER_DIR="$KERNEL_PLATFORM_FOLDER/drivers"
else
  echo '::error::"drivers/" directory not found.'
  exit 1
fi
ln -sfn "$(realpath --relative-to="$DRIVER_DIR" "$KSU_FOLDER/kernel")" "$DRIVER_DIR/kernelsu"
grep -q "obj-.*CONFIG_KSU.*kernelsu/" "$DRIVER_DIR/Makefile" || \
  printf '\nobj-$(CONFIG_KSU) += kernelsu/\n' >> "$DRIVER_DIR/Makefile"
if ! grep -q 'source "drivers/kernelsu/Kconfig"' "$DRIVER_DIR/Kconfig"; then
  sed -i '/endmenu/i source "drivers/kernelsu/Kconfig"' "$DRIVER_DIR/Kconfig"
fi

# Both manager channels use the builtin driver, which owns the version calculation.
KSU_VER_MK="KernelSU/kernel/kbuild-config/version.mk"
if ! grep -qE '^REPO_OWNER[[:space:]]*:= shirkneko$' "$KSU_VER_MK" \
   || ! grep -qE '^REPO_NAME[[:space:]]*:= SukiSU$' "$KSU_VER_MK" \
   || ! grep -qE '^VERSION_OFFSET[[:space:]]*:= 996$' "$KSU_VER_MK" \
   || ! grep -qE '^RELEASE_API_BASE[[:space:]]*:= https://git\.(nya\.shirkneko\.top:20003|zako\.shirkneko\.top:20004)/' "$KSU_VER_MK"; then
  echo "::error::Unsupported SukiSU version source in $KSU_VER_MK"
  exit 1
fi

# Reuse the manager job's metadata for every device in the same matrix.
if [[ -z "${SUKISU_VERSION_JSON:-}" ]]; then
  source "$manager_dir/resolve_sukisu_version.sh"
  SUKISU_VERSION_JSON=$(sukisu_version "$BUILD_INPUT_KSU_COMMIT")
fi
KSU_COMMIT=$(jq -er '.sha' <<< "$SUKISU_VERSION_JSON")
if [[ ! "$KSU_COMMIT" =~ ^[0-9a-f]{40}$ || "$KSU_COMMIT" != "${BUILD_INPUT_KSU_COMMIT:-$KSU_COMMIT}" ]]; then
  echo "::error::SukiSU manager revision does not match the selected build"
  exit 1
fi
SUKISU_MAIN_COMMIT_COUNT=$(jq -er '.count' <<< "$SUKISU_VERSION_JSON")
SUKISU_RELEASE_TAG=$(jq -er '.tag' <<< "$SUKISU_VERSION_JSON")
sed -i -E "s|^REPO_BRANCH[[:space:]]*:= *main *$|REPO_BRANCH := $KSU_COMMIT|" "$KSU_VER_MK"
grep -qFx "REPO_BRANCH := $KSU_COMMIT" "$KSU_VER_MK"
SUKISU_MAIN_COMMIT_COUNT="$SUKISU_MAIN_COMMIT_COUNT" SUKISU_RELEASE_TAG="$SUKISU_RELEASE_TAG" \
  bash "$manager_dir/set_version_label.sh" "$KSU_FOLDER" sukisu

python3 "$GITHUB_WORKSPACE/scripts/susfs_compat/preserve_seccomp.py" \
  SukiSU-Nova "$KSU_FOLDER/kernel/hook/setuid_hook.c"

# SukiSU 的 cflags.mk 在非 debug 模式下给 init.o 加 -g0 剥离 DWARF。旧内核的
# genksyms 走 $(CPP) 预处理不读 DWARF，无影响；但 6.12 启用
# CONFIG_GENDWARFKSYMS=y 后，gendwarfksyms 必须从 .o 读 DWARF 才能算导出符号
# 的版本 CRC，-g0 导致 "dwarf_get_units failed: no debugging information"。
# 仅在内核启用 GENDWARFKSYMS 时把 -g0 换回 -g，其余 strip 优化保持不变。
CFLAGS_MK="$KSU_FOLDER/kernel/kbuild-config/cflags.mk"
# SukiSU's C23 prelude renames the kernel bool typedef. Inherit the
# 6.18 kernel's GNU11 mode so DWARF and BTF use the same types throughout.
if [[ "$KERNEL_VER" == 6.18 && -f "$CFLAGS_MK" ]]; then
  sed -i '/^CFLAGS_core\/init\.o .*cc-option, *-std=gnu[0-9a-z]*)$/d' "$CFLAGS_MK"
  echo "SukiSU core/init.o inherits the kernel C standard"
fi

if [ -f "$CFLAGS_MK" ] \
   && grep -q '^CONFIG_GENDWARFKSYMS=y' "$COMMON_KERNEL_FOLDER/arch/arm64/configs/gki_defconfig" \
   && grep -q -- '-g0 -fno-unwind-tables' "$CFLAGS_MK"; then
  sed -i 's/CFLAGS_core\/init.o += -g0 -fno-unwind-tables/CFLAGS_core\/init.o += -g -fno-unwind-tables/' "$CFLAGS_MK"
  echo "$CFLAGS_MK: init.o keeps DWARF (-g) for gendwarfksyms"
fi

"$COMMON_KERNEL_FOLDER/scripts/config" --file "$COMMON_KERNEL_FOLDER/arch/arm64/configs/gki_defconfig" -e KSU
record_driver "$SUKISU_MAIN_COMMIT_COUNT"
echo "::endgroup::"
