#!/usr/bin/env bash
set -euo pipefail
echo "::group::Apply Optimisation patches"
cd "$COMMON_KERNEL_FOLDER"
KERNEL_VERSION="${KERNEL_VER-}"
MIN_VERSION="5.16"
patch -p1 --forward < "$KERNEL_PATCHES_FOLDER/common/optimized_mem_operations.patch"
patch -p1 --forward < "$KERNEL_PATCHES_FOLDER/common/file_struct_8bytes_align.patch"
if [ "$KERNEL_VERSION" = "6.18" ]; then
  # 6.18 made sysctl_vfs_cache_pressure static (and dropped its EXPORT_SYMBOL_GPL), so the generic patch no longer matches; apply the same default change (100 -> 50) directly.
  sed -i 's/^static int sysctl_vfs_cache_pressure __read_mostly = 100;/static int sysctl_vfs_cache_pressure __read_mostly = 50;/' fs/dcache.c
  grep -q 'sysctl_vfs_cache_pressure __read_mostly = 50;' fs/dcache.c || { echo "::error::6.18 cache pressure setting did not apply"; exit 1; }
else
  patch -p1 --forward < "$KERNEL_PATCHES_FOLDER/common/reduce_cache_pressure.patch"
fi

patch -p1 --forward < "$KERNEL_PATCHES_FOLDER/common/mem_opt_prefetch.patch"

if [ "$(printf '%s\n' "$KERNEL_VERSION" "$MIN_VERSION" | sort -V | tail -n1)" = "$KERNEL_VERSION" ]; then
  patch -p1 --forward < "$KERNEL_PATCHES_FOLDER/common/optimise_memcmp.patch"
elif [ "$(printf '%s\n' "$KERNEL_VERSION" "5.11" | sort -V | tail -n1)" = "$KERNEL_VERSION" ]; then
  sed -e 's/SYM_FUNC_START(__pi_memcmp)/SYM_FUNC_START_WEAK_PI(memcmp)/' -e 's/SYM_FUNC_END(__pi_memcmp)/SYM_FUNC_END_PI(memcmp)/' -e 's/SYM_FUNC_ALIAS_WEAK(memcmp, __pi_memcmp)/EXPORT_SYMBOL_NOKASAN(memcmp)/' "$KERNEL_PATCHES_FOLDER/common/optimise_memcmp.patch" | patch -p1 --forward
else
  echo "Optimised memcmp patch not found!"
fi
patch -p1 --forward < "$KERNEL_PATCHES_FOLDER/common/minimise_wakeup_time.patch"
patch -p1 --forward < "$KERNEL_PATCHES_FOLDER/common/int_sqrt.patch"
if [ "${OP_NETWORK_ENHANCEMENT:-true}" = "true" ] && [ "$OP_BBR" = "false" ] && [ "$OP_BBR3" = "false" ]; then
  patch -p1 --forward < "$KERNEL_PATCHES_FOLDER/common/force_tcp_nodelay.patch"
fi
patch -p1 --forward < "$KERNEL_PATCHES_FOLDER/common/reduce_gc_thread_sleep_time.patch"
patch -p1 --forward < "$KERNEL_PATCHES_FOLDER/common/add_timeout_wakelocks_globally.patch"
if [ "$KERNEL_VERSION" = "6.18" ]; then
  echo "f2fs congestion timeout already upstream on 6.18 (DEFAULT_SCHEDULE_TIMEOUT=1), skipping f2fs_reduce_congestion patch"
else
  patch -p1 --forward < "$KERNEL_PATCHES_FOLDER/common/f2fs_reduce_congestion.patch"
fi
patch -p1 --forward < "$KERNEL_PATCHES_FOLDER/common/reduce_freeze_timeout.patch"

if [ "$(printf '%s\n' "$KERNEL_VERSION" "$MIN_VERSION" | sort -V | head -n1)" = "$KERNEL_VERSION" ]; then
  patch -p1 --forward < "$KERNEL_PATCHES_FOLDER/common/clear_page_16bytes_align.patch"
else
  cat "$KERNEL_PATCHES_FOLDER/common/clear_page_16bytes_align.patch" | sed -e 's/SYM_FUNC_START_PI(clear_page)/SYM_FUNC_START_PI(__pi_clear_page)/' | patch -p1 -F3 --forward
fi

echo "Patching add_limitation_scaling_min_freq.patch"
patch -p1 --forward < "$KERNEL_PATCHES_FOLDER/common/add_limitation_scaling_min_freq.patch"
echo "Patching re_write_limitation_scaling_min_freq.patch"
patch -p1 --forward < "$KERNEL_PATCHES_FOLDER/common/re_write_limitation_scaling_min_freq.patch"
echo "Patching adjust_cpu_scan_order.patch"
patch -p1 --forward < "$KERNEL_PATCHES_FOLDER/common/adjust_cpu_scan_order.patch"
echo "Patching avoid_extra_s2idle_wake_attempts.patch"
patch -p1 --forward < "$KERNEL_PATCHES_FOLDER/common/avoid_extra_s2idle_wake_attempts.patch"
echo "Patching disable_cache_hot_buddy.patch"
patch -p1 --forward < "$KERNEL_PATCHES_FOLDER/common/disable_cache_hot_buddy.patch"
echo "Patching f2fs_enlarge_min_fsync_blocks.patch"
patch -p1 --forward < "$KERNEL_PATCHES_FOLDER/common/f2fs_enlarge_min_fsync_blocks.patch"
echo "Patching increase_ext4_default_commit_age.patch"
patch -p1 --forward < "$KERNEL_PATCHES_FOLDER/common/increase_ext4_default_commit_age.patch"
echo "Patching increase_sk_mem_packets.patch"
patch -p1 --forward < "$KERNEL_PATCHES_FOLDER/common/increase_sk_mem_packets.patch"
echo "Patching reduce_pci_pme_wakeups.patch"
patch -p1 --forward < "$KERNEL_PATCHES_FOLDER/common/reduce_pci_pme_wakeups.patch"
echo "Patching silence_irq_cpu_logspam.patch"
patch -p1 --forward < "$KERNEL_PATCHES_FOLDER/common/silence_irq_cpu_logspam.patch"
echo "Patching silence_system_logspam.patch"
patch -p1 --forward < "$KERNEL_PATCHES_FOLDER/common/silence_system_logspam.patch"
echo "Patching use_unlikely_wrap_cpufreq.patch"
patch -p1 --forward < "$KERNEL_PATCHES_FOLDER/common/use_unlikely_wrap_cpufreq.patch"

# Vendor trees of the same KMI can require different patch variants.
apply_optimization() {
  local prefix="$KERNEL_PATCHES_FOLDER/common/${1}_$KERNEL_VERSION" candidate
  for candidate in "$prefix.patch" "$prefix"_*.patch; do
    [ -f "$candidate" ] || continue
    if patch -p1 --forward --dry-run -s < "$candidate" >/dev/null 2>&1; then
      echo "Applying $(basename "$candidate")"
      patch -p1 --forward < "$candidate"
      return
    fi
  done
  echo "::error::No $1 patch applies to $TKERNEL_VER ($OP_MODEL)"
  return 1
}
# Keep schedutil optimizations, leaving governor selection to the device.
for feature in schedutil fair rcu_unbound kernfs_stackbuf; do
  apply_optimization "$feature"
done

echo "✅ Optimisation Patches applied"
echo "::endgroup::"
