#!/usr/bin/env bash
set -euo pipefail
echo "::group::Build Statistics"
echo "Device: $DEVICE"
if [[ $1 == batch ]]; then
  echo "OS Version: $OS_DISPLAY"
  echo "Kernel: $ANDROID_VERSION-$KERNEL_VERSION"
  if [[ $USE_SUSFS == true ]]; then echo "SUSFS Hash: $SUSFS_REF"; fi
  echo "Status: $JOB_STATUS"
else
  echo "KernelSU: $KSU_VARIANT"
  echo "Re-Kernel: $USE_REKERNEL"
fi

if [[ $BUILD_OUTCOME == success ]]; then
  echo "✅ Build completed successfully"
  echo "  - Kernel: $RESULT_KERNEL_VERSION"
  echo "  - Kernel release: $RESULT_KERNEL_RELEASE"
  echo "  - KSU $KSU_VARIANT: v$RESULT_KSU_VERSION"
  if [[ ${USE_SUSFS:-} == true ]]; then echo "  - SUSFS: $RESULT_SUSFS_VERSION"; fi
  echo "  - Build time: ${RESULT_BUILD_TIME}s"
  if [[ $1 == custom ]]; then
    echo "  - Image SHA256: $RESULT_IMAGE_SHA256"
    echo "  - AnyKernel3 ZIP: $RESULT_ZIP_NAME"
  elif [[ $CLEAN_BUILD == true ]]; then
    echo "  - ccache: disabled (clean build)"
  else
    echo "  - ccache hit rate: $RESULT_CCACHE_HIT_RATE"
    echo "  - ccache direct rate: $RESULT_CCACHE_DIRECT_RATE"
  fi
  if [[ -n ${RESULT_WARNINGS:-} ]]; then echo "  - Warnings: $RESULT_WARNINGS"; fi
else
  echo "❌ Build failed"
fi
echo "::endgroup::"
