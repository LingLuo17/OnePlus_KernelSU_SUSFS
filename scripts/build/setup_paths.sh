#!/usr/bin/env bash
set -euo pipefail
config_dir="$GITHUB_WORKSPACE/$CONFIG"
platform="$config_dir/kernel_platform"
mkdir -p "$config_dir/artifacts" "$GITHUB_WORKSPACE/debug_artifacts"
{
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
