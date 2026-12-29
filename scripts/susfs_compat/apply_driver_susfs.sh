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

# WildKernels changed the patch layout without changing SUSFS_VERSION.
# The unified port targets an untouched Next checkout. v3.4.2 still needs
# its own pinned pair of patches below.
next_layout=split
if [[ "$KSU_VARIANT" == KernelSU-Next && "$KSUVER" != 33355 ]]; then
  next_port="$fixes/0001-susfs-port-to-kernelsu-next-dev.patch"
  if [[ -e "$next_port" ]]; then
    next_layout=unified
    driver_patch="$next_port"
  elif [[ -s "$fixes/fix_rules.c.patch" ]] &&
       grep -Fxq '+++ b/kernel/selinux/sepolicy.c' "$fixes/fix_rules.c.patch"; then
    next_layout=combined
  fi
fi

# KernelSU #4128, #4129 and #4141 changed code that the v2.4.0 patch replaces.
# Match both the patch and the incoming blobs before restoring its inputs.
# Next has its own rules.c. Keep sepolicy.c and the manager checkout intact.
if [[ "$next_layout" != unified ]] &&
   grep -qF 'index 9d4dd6ff..a9ed3bb1 ' "$driver_patch" &&
   grep -qF 'index fe4cfd6b..090c9c12 ' "$driver_patch"; then
  case "$KSU_VARIANT" in
    KernelSU)
      patch_base=a142d89611cdc1accbb633da050fee30673f4a2b
      rules_blob=434ea1a672e9698cd3e4d6307b75b039950b3be6 ;;
    KernelSU-Next)
      patch_base=32cfed953ae8f23ad826f365c36edb3fd56417f0
      rules_blob=cc90e3212c455a23082b442cc66b01adb013b139 ;;
    *) echo "::error::Unexpected SUSFS driver: $KSU_VARIANT"; exit 1 ;;
  esac
  files=()
  case "$(git hash-object kernel/feature/selinux_hide.c)" in
    f6cf64175f293c0bd4e91757ee6bf31ab3f51e7e|\
    e87e3a2490cce1ddb981cb066800a309eda9b472|\
    a2c3505b4a912172166bd3d562be584e85ab3a3a)
      files+=(kernel/feature/selinux_hide.c) ;;
  esac
  if [[ "$next_layout" == split && "$(git hash-object kernel/selinux/rules.c)" == "$rules_blob" ]]; then
    files+=(kernel/selinux/rules.c)
  fi
  if (( ${#files[@]} )); then
    echo "Aligning $KSU_VARIANT patch inputs with ${patch_base:0:8}: ${files[*]}"
    git restore --worktree --source="$patch_base" -- "${files[@]}"
  fi
fi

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
      # Batch builds unpack kernel_patches from a tarball without a .git
      # directory. Fetch in isolation so Git cannot use the workflow's origin.
      git -C "$compat" init -q
      git -C "$compat" fetch --depth=1 --no-tags https://github.com/WildKernels/kernel_patches.git "$wild"
      git -C "$compat" checkout "$wild" -- next/susfs_fix_patches/v2.3.0
      printf '\nCFLAGS_exec.o += -DKSU_NO_PREINIT\n' >> "$COMMON_KERNEL_FOLDER/fs/Makefile"
    elif [[ "$next_layout" != unified ]]; then
      # Next wraps one condition across two lines in the new mark API.
      # Match the line wrapping in the official patch's input.
      if grep -q 'ksu_mark_task(' kernel/hook/setuid_hook.c; then
        sed -i '/SECCOMP_MODE_FILTER &&$/{N;s/&&\n *current->seccomp.filter)/\&\& current->seccomp.filter)/;}' kernel/hook/setuid_hook.c
      fi

      # Next's add_type() has cleanup labels after the success return. Match
      # that context exactly so patch cannot drift into another function.
      if [[ "$next_layout" == split ]] &&
         grep -qF 'index 54bc1b9b..15745877 ' "$driver_patch" &&
         grep -qx 'out_free:' kernel/selinux/sepolicy.c; then
        sed -i '/^@@ .* @@ static bool add_type(/,/^diff --git / {
          /^     return true;$/ {
            N; N; s/\n }\n $/\n \n out_free:/
          }
        }' "$driver_patch"
      fi
    fi

    # Only the old tiann-based patch has per-file corrections. Never retry
    # a failed unified port with that patch or accept partial changes.
    if [[ "$next_layout" == unified ]]; then
      if ! git apply --whitespace=nowarn "$driver_patch"; then
        echo "::error::Unified $sus_version patch does not apply to KernelSU-Next $KSUVER"
        exit 1
      fi
      echo "Applied the unified KernelSU-Next patch for $sus_version"
    elif apply_patch "$driver_patch"; then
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
        if [[ "$next_layout" == combined && "$reject" == kernel/selinux/rules.c.rej ]]; then
          python3 "$GITHUB_WORKSPACE/scripts/susfs_compat/apply_next_fix.py" "$driver_patch" "$fix"
        else
          apply_patch "$fix"
        fi
        rm -f "$reject"
      done
    fi
    apply_patch "$fixes/overwrite_hook_mode.patch"
    ;;
  *) echo "::error::Unexpected SUSFS driver: $KSU_VARIANT"; exit 1 ;;
esac

if grep -qF '+    susfs_add_sus_type(type_name,' "$driver_patch" &&
   ! sed -n '/^static bool add_type(.*)$/,/^}/p' kernel/selinux/sepolicy.c |
     grep -qF 'susfs_add_sus_type(type_name,'; then
  echo "::error::SUSFS sepolicy patch missed add_type() in $KSU_VARIANT"
  exit 1
fi

if ! grep -qx 'config KSU_SUSFS' kernel/Kconfig ||
   grep -Eq 'hook/(syscall_hook_manager|tp_marker|lsm_hook)\.o' kernel/Kbuild ||
   [[ -n "$(find kernel -name '*.rej' -print -quit)" ]]; then
  echo "::error::Incomplete $KSU_VARIANT integration for $sus_version"
  exit 1
fi

# The SUSFS patch and Next fixes replace the Zygote handlers.
python3 "$GITHUB_WORKSPACE/scripts/susfs_compat/preserve_seccomp.py" \
  "$KSU_VARIANT" kernel/hook/setuid_hook.c

# setup_kernelsu.sh has already checked this version against the manager.
# Patch after SUSFS so older, pinned driver patches still match their Kbuild context.
[[ "$KSUVER" =~ ^[0-9]+$ ]] || { echo "::error::Invalid manager version"; exit 1; }
if grep -qE '^DKSU_VERSION=' kernel/Makefile; then
  sed -i -E "s/^DKSU_VERSION=.*/DKSU_VERSION=$KSUVER/" kernel/Makefile
  grep -Fxq "DKSU_VERSION=$KSUVER" kernel/Makefile || { echo "::error::Makefile version mismatch"; exit 1; }
else
  # Modern drivers have separate flags for git and fallback builds.
  sed -i -E 's/(-DKSU_VERSION=)(\$\(KSU_VERSION(_FALLBACK)?\)|[0-9]+)([[:space:]]|$)/\1'"$KSUVER"'\4/g' kernel/Kbuild
  if ! grep -Eq -- "-DKSU_VERSION=$KSUVER([[:space:]]|$)" kernel/Kbuild ||
     grep -F -- '-DKSU_VERSION=' kernel/Kbuild | grep -Ev -- "-DKSU_VERSION=$KSUVER([[:space:]]|$)"; then
    echo "::error::Could not set the $KSU_VARIANT Kbuild version"
    exit 1
  fi
fi

# On newer out-of-tree builds src may already include the path to srctree.
sed -i 's|^KSU_KERNEL_DIR := $(srctree)/$(src)$|KSU_KERNEL_DIR := $(if $(wildcard $(srctree)/$(src)/Kbuild),$(srctree)/$(src),$(src))|' kernel/Kbuild
if [[ "$(printf '%s\n' 6.12 "$KERNEL_VER" | sort -V | head -n1)" == 6.12 ]]; then
  sed -i -E '/^KSU_KERNEL_DIR := .*[$][(]src[)]/s/^KSU_KERNEL_DIR := (.*)$/KSU_KERNEL_DIR := $(abspath \1)/' kernel/Kbuild
  if ! grep -Fq -- '-I$(KSU_KERNEL_DIR)/include/uapi' kernel/Kbuild; then
    sed -i '/^ccflags-y .* -I$(KSU_KERNEL_DIR)\/include$/s@$@ -I$(KSU_KERNEL_DIR)/include/uapi@' kernel/Kbuild
  fi
  if ! grep -Fq 'KSU_KERNEL_DIR := $(abspath ' kernel/Kbuild ||
     ! grep -Fq -- '-I$(KSU_KERNEL_DIR)/include/uapi' kernel/Kbuild; then
    echo "::error::Unexpected $KSU_VARIANT Kbuild include paths for $KERNEL_VER"
    exit 1
  fi
fi
echo "$KSU_VARIANT $KSUVER using SUSFS inline hooks ($sus_version)"
