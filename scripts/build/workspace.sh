#!/usr/bin/env bash
# Run setup before source sync and cleanup after artifact collection.
set -euo pipefail

case "${1:-}" in
  setup)
    config_dir="$GITHUB_WORKSPACE/$OP_MODEL"
    platform="$config_dir/kernel_platform"
    mkdir -p "$config_dir/artifacts" "$GITHUB_WORKSPACE/debug_artifacts"
    {
      echo "CONFIG=$OP_MODEL"
      echo "CONFIG_FOLDER=$config_dir"
      echo "ARTIFACTS_FOLDER=$config_dir/artifacts"
      echo "KERNEL_PLATFORM_FOLDER=$platform"
      echo "COMMON_KERNEL_FOLDER=$platform/common"
      echo "AK3_FOLDER=$config_dir/AnyKernel3"
      echo "DEBUG_ARTIFACTS_FOLDER=$GITHUB_WORKSPACE/debug_artifacts"
      echo "KERNEL_PATCHES_FOLDER=$GITHUB_WORKSPACE/kernel_patches"
      echo "SUSFS_FOLDER=$GITHUB_WORKSPACE/susfs4ksu"
      echo "KSU_FOLDER=$platform/KernelSU"
      echo "MODEL_FLAT=$OP_MODEL_DISPLAY"
      # External patches and prebuilt modules still use A-prefixed filenames.
      echo "PATCH_OS_VERSION=A${OP_OS_VERSION#C}"
      echo "DEBUG_ZIP_NAME=debug_${OP_MODEL_DISPLAY}_${OP_OS_VERSION}.zip"
    } >> "$GITHUB_ENV"
    ;;
  cleanup)
    echo "::group::Cleanup"
    for path in out build kernel/out .repo; do
      sudo rm -rf -- "${GITHUB_WORKSPACE:?}/$path" || true
    done
    if [[ ${CLEAN_BUILD:-true} != true ]] && command -v ccache >/dev/null 2>&1; then
      echo "📊 ccache statistics after build:"
      ccache -s
    fi
    echo "💽 Final disk usage:"
    df -h /
    echo "::endgroup::"
    ;;
  *) echo "Usage: $0 setup|cleanup" >&2; exit 2 ;;
esac
