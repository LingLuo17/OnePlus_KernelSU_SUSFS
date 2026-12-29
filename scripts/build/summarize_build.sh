#!/usr/bin/env bash
set -euo pipefail

# Get commit SHAs with fallback
KSU_SHA="${KSU_COMMIT_SHA:-unknown}"
SUSFS_SHA="${SUSFS_COMMIT_SHA:-unknown}"

{
  echo "Model: ${OP_MODEL:-}"
  echo "OS Version: ColorOS${OP_OS_VERSION#C}"
  echo "Android: ${ANDROID_VER:-}"
  echo "Kernel base: ${KERNEL_VER:-}"
  echo "Kernel full: ${KERNEL_FULL_VER:-}"
  echo "Kernel Uname: ${KERNEL_UNAME:-}"
  echo "Build User: ${BUILD_USER:-}"
  echo "Build Host: ${BUILD_HOST:-}"
  echo "${BUILD_INPUT_KSU_TYPE} Version: ${KSUVER:-unknown}"
  echo "${BUILD_INPUT_KSU_TYPE} commit SHA: $KSU_SHA"
  if [ "${OP_SUSFS:-}" = true ]; then
    echo "SUSFS Version: ${SUSVER:-unknown}"
    echo "SUSFS commit SHA: $SUSFS_SHA"
  fi
  echo "Optimization: ${BUILD_INPUT_OPTIMIZE_LEVEL}"
  echo "Clean Build: ${BUILD_INPUT_CLEAN}"
  echo ""
  echo "=== OnePlus Features ==="
  echo "Kernel Optimisations: ${OP_OPT:-}"
  echo "Network Enhancement: ${NETWORK_ENABLED}"
  echo "BBR: ${OP_BBR:-}"
  echo "BBRv3: ${OP_BBR3:-}"
  echo "BBG: ${OP_BBG:-}"
  echo "HMBIRD SCX: ${OP_HMBIRD:-}"
  echo "TTL: ${OP_TTL:-}"
  echo "IP_SET & IPv6 NAT: ${OP_IP_SET:-}"
  echo "Unicode Fix: ${OP_UNICODE:-}"
  echo "NTSync: ${OP_NTSYNC:-}"
  echo "Droidspaces: ${OP_DS:-}"
  echo "Faster SDP Charging Support: ${OP_SDP900MA:-}"
  echo "USB based ADB gating support: ${OP_USBADB_GATE:-}"
  echo "ADIOS I/O Scheduler: ${OP_ADIOS:-}"
  echo "Re-Kernel: ${BUILD_INPUT_USE_REKERNEL}"
  echo "NoMount: ${BUILD_INPUT_USE_NOMOUNT}"
  echo ""
  echo "Image SHA256: ${RESULT_IMAGE_SHA256}"
  echo "AnyKernel3 ZIP SHA256: ${RESULT_ZIP_SHA256}"
  echo "Compiler: ${CLANG_VERSION:-unknown}"
  echo "Warnings Count: ${RESULT_WARNINGS_COUNT}"
  echo "Build Time: ${RESULT_BUILD_TIME}s"
  echo "编译尝试次数: ${BUILD_ATTEMPTS:-unknown}"
  echo "最终退出码: ${BUILD_EXIT_CODE:-0}"
  if [ "${BUILD_INPUT_CLEAN}" == "false" ]; then
    echo "ccache Hit Rate: ${RESULT_HIT_RATE}"
    echo "ccache Direct Rate: ${RESULT_DIRECT_RATE}"
  else
    echo "ccache: Disabled (clean build)"
  fi
  echo "Artifact Name: ${ZIP_NAME:-}"
} | tee summary.txt
