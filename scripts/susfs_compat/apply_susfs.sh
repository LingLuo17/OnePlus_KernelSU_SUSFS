#!/usr/bin/env bash
set -euo pipefail
echo "::group::Apply SUSFS patches"
cd "$KERNEL_PLATFORM_FOLDER"
echo "Applying SUSFS patches..."
case "$KSU_VARIANT" in
  KernelSU|KernelSU-Next)
    bash "$GITHUB_WORKSPACE/scripts/susfs_compat/apply_driver_susfs.sh"
    ;;
esac
cp "$SUSFS_FOLDER/kernel_patches/fs/"* "$COMMON_KERNEL_FOLDER/fs/"
cp "$SUSFS_FOLDER/kernel_patches/include/linux/"* "$COMMON_KERNEL_FOLDER/include/linux/"

# susfs4ksu R28 新增 getpriority/priority uid filter 特性，整套代码（含
# susfs_switch_to_ksu_domain / susfs_restore_creds 两个辅助函数）以
# CONFIG_KSU_SUSFS_PRIORITY_UID_FILTER 为开关。SukiSU-Nova/FinaSU 驱动已
# 自带该 Kconfig，BakaSU 仍未定义；仅对缺少该选项的驱动把 guard 上提到
# CONFIG_KSU_SUSFS，避免未使用函数/隐式声明导致编译失败。
# 仅改写预处理指令行：susfs.c 里 copy_config_to_buf() 的
# "CONFIG_KSU_SUSFS_PRIORITY_UID_FILTER\n" 字符串字面量保持原样，管理器
# 仍能按原名识别该特性。补丁只改 +#ifdef/+#endif 行，hunk 行数不变。
SU_PRIORITY_KCONFIG=0
if [ -f "$KSU_FOLDER/kernel/Kconfig" ] && grep -q '^config KSU_SUSFS_PRIORITY_UID_FILTER' "$KSU_FOLDER/kernel/Kconfig"; then
  SU_PRIORITY_KCONFIG=1
  echo "Driver defines KSU_SUSFS_PRIORITY_UID_FILTER; keeping its guard"
else
  PRIORITY_PATCH="$SUSFS_FOLDER/kernel_patches/50_add_susfs_in_${SUSFS_KERNEL_BRANCH}.patch"
  for PRIORITY_FILE in "$PRIORITY_PATCH" \
                       "$COMMON_KERNEL_FOLDER/fs/susfs.c" \
                       "$COMMON_KERNEL_FOLDER/include/linux/susfs.h"; do
    [ -f "$PRIORITY_FILE" ] || continue
    sed -i -E '/^[+ ]*#[[:space:]]*(ifdef|ifndef|endif).*CONFIG_KSU_SUSFS_PRIORITY_UID_FILTER/ s/CONFIG_KSU_SUSFS_PRIORITY_UID_FILTER/CONFIG_KSU_SUSFS/' "$PRIORITY_FILE"
  done
  echo "Normalized the priority uid filter guard to CONFIG_KSU_SUSFS"
fi

susfs_version=$(grep '#define SUSFS_VERSION' "$COMMON_KERNEL_FOLDER/include/linux/susfs.h" | awk -F'"' '{print $2}')
echo "SUSVER=$susfs_version" >> $GITHUB_ENV
echo "$susfs_version" >> "${ARTIFACTS_FOLDER}/${OP_MODEL}_${OP_OS_VERSION}.txt"
echo "SusFS Version: $susfs_version"

if [ "${KSU_VARIANT}" == "FinaSU" ]; then
  # FinaSU 5b83330b（2026-10-23 合入 master）起自带内核侧 SUSFS 集成：
  # kernel/Kconfig 的 KSU_SUSFS 菜单、kernel/extension/susfs.c 提供的
  # 内核侧补丁兼容入口点（ksu_handle_* / my_* / fake_status 符号）以及
  # Kbuild 的 kernelsu-$(CONFIG_KSU_SUSFS)（见 FinaSU
  # docs/builtin-integration.md）。上游明确要求驱动树不再套用
  # 10_enable_susfs_for_ksu.patch —— 多数 hunk 已内置、钩子模型不同，
  # 强套必然 reject（master 重构后 Kconfig/adb_root.c/sucompat.h/
  # setuid_hook.h/selinux/* 七处漂移）。与 SukiSU-Nova/BakaSU 同路子：
  # defconfig 打开 CONFIG_KSU_SUSFS 即可（下方统一片段已含）。
  # 按检出内容检测；master / 管理器对齐提交均含内置集成，
  # 检测不到即固定到了过老提交，显式报错而不是静默丢掉 SUSFS。
  if [ -f "$KSU_FOLDER/kernel/extension/susfs.c" ] && \
     grep -q '^config KSU_SUSFS' "$KSU_FOLDER/kernel/Kconfig"; then
    echo "FinaSU built-in SUSFS integration detected (kernel/extension/susfs.c), skipping KSU-tree SUSFS patch"
    # 防回归校验（FinaSU scripts/check-susfs-upstream.sh 的等价检查）：
    # 仅提取内核侧 50 号补丁新增 C 代码中真正引用的 KSU 侧外部符号
    # （跳过 scripts/ 宿主工具、注释、字符串字面量与补丁内 static 定义），
    # 避免 scripts/kallsyms.c 隐藏符号前缀表触发误报；若确实缺失符号则在
    # 编译前显式报错。
    KERNEL_SIDE_PATCH="$SUSFS_FOLDER/kernel_patches/50_add_susfs_in_${SUSFS_KERNEL_BRANCH}.patch"
    [ -f "$KERNEL_SIDE_PATCH" ] || { echo "::error::内核侧 SUSFS 补丁不存在: $KERNEL_SIDE_PATCH"; exit 1; }
    python3 "$GITHUB_WORKSPACE/scripts/susfs_compat/check_finasu_symbols.py" \
      "$KERNEL_SIDE_PATCH" "$KSU_FOLDER/kernel"
  else
    echo "::error::FinaSU 检出缺少内置 SUSFS 集成（kernel/extension/susfs.c / KSU_SUSFS Kconfig 不存在）。"
    echo "::error::FinaSU 5b83330b（2026-10-23）起自带 SUSFS 集成，旧的 10_enable + 漂移补丁两步法已随上游重构废弃删除。"
    echo "::error::请固定到 5b83330b 或之后的提交（master / 官方管理器对齐提交均满足），或关闭 SUSFS。"
    exit 1
  fi
elif [[ "$KSU_VARIANT" == SukiSU-Nova || "$KSU_VARIANT" == BakaSU ]]; then
  # SukiSU-Nova (builtin) / BakaSU (main) 内核代码已内置 SUSFS 集成 (config KSU_SUSFS)，
  # 无需再对 KSU 树打 10_enable_susfs_for_ksu.patch，仅保留内核侧 SUSFS 补丁。
  echo "SukiSU-Nova/BakaSU 使用内置 SUSFS 支持，跳过 KSU 树 SUSFS 补丁"
fi

cd "$COMMON_KERNEL_FOLDER"
if [ "${ANDROID_VER-}" = "android15" ] && [ "${KERNEL_VER-}" = "6.6" ]; then
  if ! grep -qxF '#include <trace/hooks/fs.h>' ./fs/namespace.c; then
    sed -i '/#include <trace\/hooks\/blk.h>/a #include <trace\/hooks\/fs.h>' ./fs/namespace.c
  fi
  if ! grep -qxF 'extern void __fold_filemap_fixup_entry(struct vma_iterator *iter, unsigned long *end);' ./include/linux/page_size_compat.h; then
    patch -p1 < "$KERNEL_PATCHES_FOLDER/common/backports/fold_fixup_entries.patch"
  fi
fi

# Fake kernel patch to fix failures
fake_patched=0
fake_patched_expand=0
if [ "${ANDROID_VER-}" = "android15" ] && [ "${KERNEL_VER-}" = "6.6" ]; then
  if ! grep -qxF $'\tunsigned int nr_subpages = __PAGE_SIZE / PAGE_SIZE;' ./fs/proc/task_mmu.c; then
    echo "nr_subpages Line not found. Fake Patching!"
    sed -i -e '/int ret = 0, copied = 0;/a \\tunsigned int nr_subpages \= __PAGE_SIZE \/ PAGE_SIZE;' -e '/int ret = 0, copied = 0;/a \\tpagemap_entry_t \*res = NULL;' ./fs/proc/task_mmu.c
    fake_patched=1
  fi

  if ! grep -qxF '#include <linux/dma-buf.h>' ./fs/proc/base.c; then
    echo "#include <linux/dma-buf.h> Line not found. Adding missing header"
    sed -i '/#include <linux\/cpufreq_times.h>/a #include <linux\/dma-buf.h>' ./fs/proc/base.c
  fi

  if ! grep -qxF '#include <linux/zswap.h>' ./mm/memory.c; then
    echo "#include <linux/zswap.h> Line not found. Adding missing header"
    sed -i '/#include <linux\/sched\/sysctl.h>/a #include <linux\/zswap.h>' ./mm/memory.c
  fi

  if grep -qF 'if (vma->vm_end > last_vma_end)' ./fs/proc/task_mmu.c && ! grep -qxF 'SUSFS_IS_INODE_SUS_MAP' ./fs/proc/task_mmu.c; then
    echo "Temporarily expand the last_vma_end if block to fix a matching issue."
    perl -i -0pe 's/\t\t\tif \(vma->vm_end > last_vma_end\)\n\t\t\t\tsmap_gather_stats\(vma, &mss, last_vma_end\);/\t\t\tif (vma->vm_end > last_vma_end) {\n\t\t\t\tsmap_gather_stats(vma, \&mss, last_vma_end);\n\t\t\t\tlast_vma_end = vma->vm_end;\n\t\t\t}/' ./fs/proc/task_mmu.c
    fake_patched_expand=1
  fi
fi
if [ "${ANDROID_VER-}" = "android12" ] && [ "${KERNEL_VER-}" = "5.10" ]; then
  if ! grep -qxF $'\tif (!vma_pages(vma))' ./fs/proc/task_mmu.c; then
    echo "vma_pages Line not found. Fake Patching!"
    fake_patched=1
  fi
fi
if [ "${ANDROID_VER-}" = "android13" ] && [ "${KERNEL_VER-}" = "5.15" ]; then
  if ! grep -qxF $'\tif (!vma_pages(vma))' ./fs/proc/task_mmu.c; then
    echo "vma_pages Line not found. Fake Patching!"
    fake_patched=1
  fi

  if grep -qxF '#include <linux/swap_slots.h>' ./mm/memory.c; then
    echo "#include swap_slots.h> Line found. Deleting header."
    sed -i '/#include <linux\/swap_slots.h>/d' ./mm/memory.c
    fake_patched=1
  fi
fi

if [ "${ANDROID_VER-}" = "android14" ] && [ "${KERNEL_VER-}" = "6.1" ]; then
  if ! grep -qxF $'\tif (!vma_pages(vma))' ./fs/proc/task_mmu.c; then
    echo "vma_pages Line not found. Fake Patching!"
    fake_patched=1
  fi

  if ! grep -qxF '#include <linux/dma-buf.h>' ./fs/proc/base.c; then
    echo "#include <linux/dma-buf.h> Line not found. Adding missing header"
    sed -i '/#include <linux\/cpufreq_times.h>/a #include <linux\/dma-buf.h>' ./fs/proc/base.c
  fi
fi

# 内核侧 SUSFS 主补丁统一走 compat 应用器：
#   5.15 厂商分支删掉了 susfs 补丁 hunk 依赖的 vendor hook 头文件
#   （fs/namespace.c 的 trace/hooks/blk.h、fs/proc/task_mmu.c 的
#   trace/hooks/mm.h），整块 hunk 会被 patch 丢弃 —— 连带 namespace.c
#   的 CL_COPY_MNT_NS 定义一起丢，编译必失败；6.12 的 fs/exec.c 少了
#   dma-buf.h，show_smap/show_smaps_rollup 也被 page-size-migration
#   重构，3 个 hunk 无法定位。脚本负责上下文垫片、hunk 重适配和
#   结果校验，任何未修复的冲突都会显式报错而不是静默产出坏内核。
bash "$GITHUB_WORKSPACE/scripts/susfs_compat/apply_kernel_susfs_patch.sh" \
  "$COMMON_KERNEL_FOLDER" \
  "$SUSFS_FOLDER/kernel_patches/50_add_susfs_in_${SUSFS_KERNEL_BRANCH-}.patch"

# SUSFS's OPEN_REDIRECT code unconditionally calls VMA_PAD_START(), which
# only exists on GKI branches that carry Google's page-size-migration
# feature (added to each android version's kernel/common branch at a
# different, sometime later, os_patch_level). Older os_patch_levels in
# our build matrix predate it, so fall back to a no-padding definition
# when the real header/macro isn't present. This is version-agnostic and
# a no-op wherever the real header already provides it.
if grep -q 'VMA_PAD_START(' ./fs/proc/task_mmu.c && ! grep -qE '#include <linux/pgsize_migration(_inline)?\.h>|define VMA_PAD_START' ./fs/proc/task_mmu.c; then
  sed -i '\|#include "internal.h"|a\\n#undef VMA_PAD_START\n#ifndef VMA_PAD_START\n#define VMA_PAD_START(vma) ((vma)->vm_end)\n#endif' fs/proc/task_mmu.c
  echo "Added VMA_PAD_START fallback definition to fs/proc/task_mmu.c"
fi

# Revert Fake kernel patch
if [ "$fake_patched_expand" = 1 ]; then
  if [ "${ANDROID_VER-}" = "android15" ] && [ "${KERNEL_VER-}" = "6.6" ]; then
    if grep -qF 'if (vma->vm_end > last_vma_end) {' ./fs/proc/task_mmu.c && ! grep -qxF 'SUSFS_IS_INODE_SUS_MAP' ./fs/proc/task_mmu.c; then
      perl -i -0pe 's/\t\t\tif \(vma->vm_end > last_vma_end\) \{\n\t\t\t\tsmap_gather_stats\(vma, &mss, last_vma_end\);\n\t\t\t\tlast_vma_end = vma->vm_end;\n\t\t\t\}/\t\t\tif (vma->vm_end > last_vma_end)\n\t\t\t\tsmap_gather_stats(vma, \&mss, last_vma_end);/' ./fs/proc/task_mmu.c
    fi
  fi
fi

if [ "$fake_patched" = 1 ]; then
  if [ "${ANDROID_VER-}" = "android15" ] && [ "${KERNEL_VER-}" = "6.6" ]; then
    if grep -qxF $'\tunsigned int nr_subpages = __PAGE_SIZE / PAGE_SIZE;' ./fs/proc/task_mmu.c; then
      echo "nr_subpages Line found. Revert Fake Patching!"
      sed -i -e '/unsigned int nr_subpages \= __PAGE_SIZE \/ PAGE_SIZE;/d' -e '/pagemap_entry_t \*res = NULL;/d' ./fs/proc/task_mmu.c
    fi
  fi
  if [ "${ANDROID_VER-}" = "android12" ] && [ "${KERNEL_VER-}" = "5.10" ]; then
    if grep -qxF $'\t\t\tgoto show_pad;' ./fs/proc/task_mmu.c; then
      echo "vma_pages Line found. Revert Fake Patching!"
      sed -i -e 's/goto show_pad;/return 0;/' ./fs/proc/task_mmu.c
    fi
  fi
  if [ "${ANDROID_VER-}" = "android13" ] && [ "${KERNEL_VER-}" = "5.15" ]; then
    if grep -qxF $'\t\t\tgoto show_pad;' ./fs/proc/task_mmu.c; then
      echo "vma_pages Line found. Revert Fake Patching!"
      sed -i -e 's/goto show_pad;/return 0;/' ./fs/proc/task_mmu.c
    fi

    if ! grep -qxF '#include <linux/swap_slots.h>' ./mm/memory.c; then
      echo "#include <linux/swap_slots.h> Line not found. Adding missing header"
      sed -i '/#include <linux\/vmalloc.h>/a #include <linux\/swap_slots.h>' ./mm/memory.c
    fi
  fi
  if [ "${ANDROID_VER-}" = "android14" ] && [ "${KERNEL_VER-}" = "6.1" ]; then
    if grep -qxF $'\t\t\tgoto show_pad;' ./fs/proc/task_mmu.c; then
      echo "vma_pages Line found. Revert Fake Patching!"
      sed -i -e 's/goto show_pad;/return 0;/' ./fs/proc/task_mmu.c
    fi
  fi
fi
patch -p1 --forward < "$KERNEL_PATCHES_FOLDER/common/hide_adb_jdwp_sockets.patch"

echo "✅ SUSFS patches applied"

echo "Add SUSFS Configuration Settings"
"$COMMON_KERNEL_FOLDER/scripts/config" --file "$COMMON_KERNEL_FOLDER/arch/arm64/configs/gki_defconfig" \
  -e KSU_SUSFS \
  -e KSU_SUSFS_HAS_MAGIC_MOUNT \
  -e KSU_SUSFS_SUS_PATH \
  -e KSU_SUSFS_SUS_MOUNT \
  -e KSU_SUSFS_AUTO_ADD_SUS_KSU_DEFAULT_MOUNT \
  -e KSU_SUSFS_AUTO_ADD_SUS_BIND_MOUNT \
  -e KSU_SUSFS_SUS_KSTAT \
  -d KSU_SUSFS_SUS_OVERLAYFS \
  -e KSU_SUSFS_TRY_UMOUNT \
  -e KSU_SUSFS_AUTO_ADD_TRY_UMOUNT_FOR_BIND_MOUNT \
  -e KSU_SUSFS_SPOOF_UNAME \
  -e KSU_SUSFS_ENABLE_LOG \
  -e KSU_SUSFS_HIDE_KSU_SUSFS_SYMBOLS \
  -e KSU_SUSFS_SPOOF_CMDLINE_OR_BOOTCONFIG \
  -e KSU_SUSFS_OPEN_REDIRECT \
  -e KSU_SUSFS_SUS_MAP \
  -d KSU_SUSFS_SUS_SU

if [ "$SU_PRIORITY_KCONFIG" = "1" ]; then
  "$COMMON_KERNEL_FOLDER/scripts/config" --file "$COMMON_KERNEL_FOLDER/arch/arm64/configs/gki_defconfig" -e KSU_SUSFS_PRIORITY_UID_FILTER
fi

echo "::endgroup::"
