#!/usr/bin/env bash
echo "::group::Add Droidspaces Support"
set -euo pipefail
cd "$COMMON_KERNEL_FOLDER"

echo "Applying patch to enable SYSVIPC without breaking ABI"
patch_dir="$KERNEL_PATCHES_FOLDER/common/droidspaces"
# The newer task_struct layout is shared across SoCs. Older trees use
# different Android KABI reserve slots depending on the vendor branch.
case "$KERNEL_VER:$OP_BRANCH" in
  6.12:*|6.18:*)
    patch -p1 --forward < "$patch_dir/fix_sysvipc_kabi_6.12_and_above.patch"
    ;;
  *:wild/sm8550|*:wild/sm7550)
    patch -p1 --forward < "$patch_dir/fix_sysvipc_kabi_1_2_3.patch"
    ;;
  *:wild/sm8450|*:wild/sm8475|*:wild/mt6895|*:wild/mt6983|*:wild/mt6789|*:wild/mt6835)
    if [[ "$ANDROID_VER" == android12 && "$KERNEL_VER" == 5.10 ]]; then
      patch -p1 --forward < "$patch_dir/fix_sysvipc_kabi_bypass_a16-6.12_below.patch"
      patch -p1 --forward < "$patch_dir/fix_abi_padding_for_posix_mqueue.patch"
    else
      patch -p1 --forward < "$patch_dir/fix_sysvipc_kabi_6_7_8.patch"
    fi
    ;;
  *)
    patch -p1 --forward < "$patch_dir/fix_sysvipc_kabi_6_7_8.patch"
    ;;
esac

echo "Keeping stock anon dev numbering"
patch -p1 --forward < "$patch_dir/fix_anon_dev_order_$KERNEL_VER.patch"
# Only what Droidspaces adds moves: a filesystem stock already has keeps its number
defcfg="$COMMON_KERNEL_FOLDER/arch/arm64/configs/gki_defconfig"
if grep -qx 'CONFIG_POSIX_MQUEUE=y' "$defcfg"; then
  sed -i 's/FS_USERNS_MOUNT | FS_ANON_DEV_HIGH,/FS_USERNS_MOUNT,/' ipc/mqueue.c
fi
if grep -qx 'CONFIG_DEVTMPFS=y' "$defcfg"; then
  sed -i '/^\t\.fs_flags = FS_ANON_DEV_HIGH,$/d' drivers/base/devtmpfs.c
fi

echo "Patch to fix kernel panic caused by oplus_bsp_midas"
patch -p1 --forward < "$patch_dir/0001-Return-ghost-task-if-task-is-null-and-is-requested-b.patch"

bash "$GITHUB_WORKSPACE/scripts/build/configure_kernel.sh" droidspaces

if [ "${OP_RUST_BUILD:-}" = "true" ]; then
  echo "Add IPC NS missing symbols for rust binder"
  if ! grep -q 'EXPORT_SYMBOL.*put_ipc_ns' "$COMMON_KERNEL_FOLDER/ipc/namespace.c"; then
    echo -e '\nEXPORT_SYMBOL_GPL(put_ipc_ns);' >> "$COMMON_KERNEL_FOLDER/ipc/namespace.c"
  fi
  if ! grep -q 'EXPORT_SYMBOL.*init_ipc_ns' "$COMMON_KERNEL_FOLDER/ipc/msgutil.c"; then
    echo -e '\nEXPORT_SYMBOL_GPL(init_ipc_ns);' >> "$COMMON_KERNEL_FOLDER/ipc/msgutil.c"
  fi
fi

echo "✅ Droidspaces Support applied"
echo "::endgroup::"
