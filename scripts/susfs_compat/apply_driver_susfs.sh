#!/usr/bin/env bash
# Use the driver patch before the common kernel step inspects the KSU Kconfig.
set -euo pipefail
cd "$KSU_FOLDER"

patches="$SUSFS_FOLDER/kernel_patches"
driver_patch="$patches/KernelSU/10_enable_susfs_for_ksu.patch"
sus_version=$(awk -F'"' '/^#define SUSFS_VERSION / {print $2; exit}' "$patches/include/linux/susfs.h")
fixes="$KERNEL_PATCHES_FOLDER/next/susfs_fix_patches/$sus_version"

apply_patch() {
  patch -p1 --batch --forward --no-backup-if-mismatch < "$1"
}

case "$KSU_VARIANT" in
  KernelSU)
    # v3.3.2 predates the mark API rename. Align just the two preimages
    # replaced by the current driver patch, retaining its later fixes.
    if [[ "$KSUVER" == 32767 ]] && grep -q '^-.*ksu_mark_task(' "$driver_patch"; then
      rename=6f02d30148555d8bed2ac4a2da8e8063013bfa59
      git diff "$rename^" "$rename" -- kernel/hook/setuid_hook.c kernel/policy/app_profile.c | git apply -
    fi
    apply_patch "$driver_patch"
    ;;
  KernelSU-Next)
    if [[ "$KSUVER" == 33355 ]]; then
      # Next v3.4.2 predates preinit. Use the paired driver patches from
      # WildKernels for this layout. Keep the device's GKI sources and 50 patch.
      compat=$(mktemp -d)
      trap 'rm -rf "$compat"' EXIT
      base=5369359dbd10f6dd8cbdd59d1df7b788b29b168c
      wild=44b23a7601b98a3c548e2584e9f294d7b8b2d19b
      driver_patch="$compat/10_enable_susfs_for_ksu.patch"
      curl -fsSL --retry 3 --retry-all-errors --max-time 90 -o "$driver_patch" \
        "https://gitlab.com/simonpunk/susfs4ksu/-/raw/$base/kernel_patches/KernelSU/10_enable_susfs_for_ksu.patch"
      fixes="$compat/next/susfs_fix_patches/v2.3.0"
      git -C "$KERNEL_PATCHES_FOLDER" fetch --depth=1 --no-tags origin "$wild"
      git -C "$KERNEL_PATCHES_FOLDER" archive "$wild" next/susfs_fix_patches/v2.3.0 | tar -x -C "$compat"
      printf '\nCFLAGS_exec.o += -DKSU_NO_PREINIT\n' >> "$COMMON_KERNEL_FOLDER/fs/Makefile"
    else
      # Next wraps one condition across two lines in the new mark API.
      # Match the line wrapping in the official patch's input.
      if grep -q 'ksu_mark_task(' kernel/hook/setuid_hook.c; then
        sed -i '/SECCOMP_MODE_FILTER &&$/{N;s/&&\n *current->seccomp.filter)/\&\& current->seccomp.filter)/;}' kernel/hook/setuid_hook.c
      fi
    fi

    # The upstream patch targets tiann. WildKernels supplies the Next hunks
    # for each rejected file. Never continue after a missing or failed fix.
    if apply_patch "$driver_patch"; then
      echo "Driver patch applied cleanly"
    else
      status=$?
      mapfile -d '' -t rejects < <(find kernel -type f -name '*.rej' -print0 | sort -z)
      if [[ "$status" != 1 || "${#rejects[@]}" == 0 ]]; then
        exit "$status"
      fi
      for reject in "${rejects[@]}"; do
        fix="$fixes/fix_$(basename "$reject" .rej).patch"
        [[ -s "$fix" ]] || { echo "::error::Missing Next patch for $reject ($sus_version)"; exit 1; }
        apply_patch "$fix"
        rm -f "$reject"
      done
    fi
    apply_patch "$fixes/overwrite_hook_mode.patch"
    ;;
  *) echo "::error::Unexpected SUSFS driver: $KSU_VARIANT"; exit 1 ;;
esac

if ! grep -qx 'config KSU_SUSFS' kernel/Kconfig ||
   grep -Eq 'hook/(syscall_hook_manager|tp_marker|lsm_hook)\.o' kernel/Kbuild ||
   [[ -n "$(find kernel -name '*.rej' -print -quit)" ]]; then
  echo "::error::Incomplete $KSU_VARIANT integration for $sus_version"
  exit 1
fi

# The SUSFS patch and Next fixes replace the Zygote handlers.
python3 "$GITHUB_WORKSPACE/scripts/susfs_compat/preserve_seccomp.py" \
  "$KSU_VARIANT" kernel/hook/setuid_hook.c

# On newer out-of-tree builds src may already include the path to srctree.
sed -i 's|^KSU_KERNEL_DIR := $(srctree)/$(src)$|KSU_KERNEL_DIR := $(if $(wildcard $(srctree)/$(src)/Kbuild),$(srctree)/$(src),$(src))|' kernel/Kbuild
echo "$KSU_VARIANT $KSUVER using SUSFS inline hooks ($sus_version)"
