#!/usr/bin/env bash
set -euo pipefail

cd "$COMMON_KERNEL_FOLDER"
defconfig=arch/arm64/configs/gki_defconfig
case "${1:-}" in
  unicode)
    echo "::group::Apply Unicode Fix patch"
    KERNEL_VERSION="${KERNEL_VER:-}"
    MIN_VERSION="5.16"

    echo "Patching unicode!"
    if [ "$(printf '%s\n' "$KERNEL_VERSION" "$MIN_VERSION" | sort -V | head -n1)" = "$KERNEL_VERSION" ]; then
        patch -p1 --forward < "$KERNEL_PATCHES_FOLDER/common/unicode_bypass_fix_6.1-.patch"
    else
        patch -p1 --forward < "$KERNEL_PATCHES_FOLDER/common/unicode_bypass_fix_6.1+.patch"
    fi
    ;;
  filesystems|droidspaces|build|rust|qdisc|ttl|ipset)
    # Merge before gki_defconfig. Kbuild resolves dependencies in the vendor tree.
    [[ -s $defconfig ]] || { echo "::error::Missing $defconfig"; exit 1; }
    KCONFIG_CONFIG="$defconfig" bash scripts/kconfig/merge_config.sh -m \
      "$defconfig" "$GITHUB_WORKSPACE/kernel/configs/$1.config"
    ;;
  final)
    config=(scripts/config --file "$OUT/.config")
    if [ -n "${CUSTOM_LOCALVERSION:-}" ]; then
      "${config[@]}" --set-str LOCALVERSION "$CUSTOM_LOCALVERSION"
      "${config[@]}" -d LOCALVERSION_AUTO || true
      sed -i 's/scm_version="$(scm_version --short)"/scm_version=""/' scripts/setlocalversion
    fi

    if [ "${BUILD_INPUT_OPTIMIZE_LEVEL}" = "O3" ]; then
      "${config[@]}" -d CC_OPTIMIZE_FOR_PERFORMANCE -e CC_OPTIMIZE_FOR_PERFORMANCE_O3
    else
      "${config[@]}" -e CC_OPTIMIZE_FOR_PERFORMANCE -d CC_OPTIMIZE_FOR_PERFORMANCE_O3
    fi

    case "${OP_LTO-}" in
      none|thin|full)
        "${config[@]}" -e LTO_CLANG -d LTO_CLANG_NONE -d LTO_CLANG_THIN -d LTO_CLANG_FULL \
          -e "LTO_CLANG_${OP_LTO^^}"
        ;;
      *)
        echo "::error::Unsupported LTO option: ${OP_LTO-}"
        exit 1
        ;;
    esac

    # Leave vendor BT, RFKILL, TLS and BPF choices alone to avoid module CRC changes.
    # OPLUS_NFC cannot link when its oplus_project provider is unavailable.
    if grep -qE '^CONFIG_OPLUS_NFC=(y|m)' "$OUT/.config" && \
       ! grep -qE '^CONFIG_OPLUS_FEATURE_OPROJECT=(y|m)' "$OUT/.config"; then
      "${config[@]}" -d OPLUS_NFC
      echo "🔧 Disabled CONFIG_OPLUS_NFC (oplus_project unavailable built-in in GKI tree; matches n6 sibling config)"
    fi

    # Respect opt-outs even if a vendor defconfig already enables a driver.
    if [ "${BUILD_INPUT_USE_REKERNEL}" != "true" ]; then
      "${config[@]}" -d REKERNEL -d REKERNEL_NETWORK
    fi
    if [ "${BUILD_INPUT_USE_NOMOUNT}" != "true" ]; then
      "${config[@]}" -d NOMOUNT
    fi
    ;;
  bbr)
    echo "Add BBR"
    scripts/config --file "$defconfig" \
      -e TCP_CONG_ADVANCED \
      -e TCP_CONG_BBR
    ;;
  bbr3)
    echo "::group::Apply BBRv3 patches"
    scripts/config --file "$defconfig" \
      -e TCP_CONG_ADVANCED \
      -e TCP_CONG_BBR3
    patch -p1 < "$KERNEL_PATCHES_FOLDER/common/bbrv3/0001-net-tcp-backport-BBRv3-to-$ANDROID_VER-$KERNEL_VER.patch"

    if [ "${ANDROID_VER:-}" = "android12" ] && [ "${KERNEL_VER:-}" = "5.10" ]; then
      if ! grep -qF 'int proc_dou8vec_minmax(' ./include/linux/sysctl.h; then
        patch -p1 < "$KERNEL_PATCHES_FOLDER/common/bbrv3/sysctl_add_proc_dou8vec_minmax.patch"
        patch -p1 < "$KERNEL_PATCHES_FOLDER/common/bbrv3/sysctl_fix_data-races_in_proc_dou8vec_minmax.patch"
      fi
    fi

    echo "✅ BBRv3 patches applied"
    echo "::endgroup::"
    ;;
  gpueb)
    echo "Disabling GPUEB for MTK kernel 5.10"
    sed -i '/obj-y.*gpueb/d' "$COMMON_KERNEL_FOLDER/drivers/gpu/mediatek/Makefile"
    ;;
  config_gz)
    echo "::group::Applying Fake config.gz patch"
    patch -p1 < "$KERNEL_PATCHES_FOLDER/common/fake_config.patch"

    OPTIONS=()

    if [ "$OP_BBR" = "true" ] || [ "$OP_BBR3" = "true" ]; then
      OPTIONS+=("CONFIG_TCP_CONG_ADVANCED")
    fi

    if [ "$OP_IP_SET" = "true" ]; then
      OPTIONS+=("CONFIG_IP6_NF_NAT")
    fi

    CONFIG_STRING="${OPTIONS[*]:-}"
    echo "CONFIG_FAKE_DISABLE=${CONFIG_STRING}" >> $GITHUB_ENV
    echo "::endgroup::"
    ;;
  btf)
    if [ -e /usr/include/libelf.h ] || [ -e /usr/include/elfutils/libelf.h ]; then
      if ldconfig -p 2>/dev/null | grep -q 'libelf\.so'; then
        echo "libelf available; keeping CONFIG_DEBUG_INFO_BTF enabled"
        exit 0
      fi
    fi
    # apt can fail on transient DNS errors; resolve_btfids then cannot build
    # without libelf, so drop BTF instead of failing the whole kernel build.
    echo "libelf unavailable; disabling CONFIG_DEBUG_INFO_BTF for this build"
    sed -i '/^CONFIG_DEBUG_INFO_BTF/d' "$defconfig"
    scripts/config --file "$defconfig" -d DEBUG_INFO_BTF -d DEBUG_INFO_BTF_MODULES
    ;;
  *) echo "Unknown operation: ${1:-}" >&2; exit 2 ;;
esac
