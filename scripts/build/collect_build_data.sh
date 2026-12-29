#!/usr/bin/env bash
set -euo pipefail

case "${1:-}" in
  metadata)
    echo "Save Build Metadata"
    cd "$ARTIFACTS_FOLDER"
    echo "kernel_version=${KERNEL_FULL_VER:-}" >> "$GITHUB_OUTPUT"
    echo "ksu_version=${KSUVER:-unknown}" >> "$GITHUB_OUTPUT"
    echo "ksu_type=${BUILD_INPUT_KSU_TYPE}" >> "$GITHUB_OUTPUT"
    echo "build_timestamp=${EFFECTIVE_BUILD_TIMESTAMP:-unknown}" >> "$GITHUB_OUTPUT"
    if [ "${OP_SUSFS:-}" = true ]; then
      echo "susfs_version=${SUSVER:-unknown}" >> "$GITHUB_OUTPUT"
    fi
    ;;
  logs)
    LOG_DIR="${GITHUB_WORKSPACE}/build-logs"
    mkdir -p "$LOG_DIR"

    BUILD_ATTEMPTS="${BUILD_ATTEMPTS:-0}"
    BUILD_EXIT_CODE="${BUILD_EXIT_CODE:-}"

    {
      echo "Android 版本: ${ANDROID_VER:-}"
      echo "内核版本: ${KERNEL_FULL_VER:-}"
      echo "KernelSU 变体: ${BUILD_INPUT_KSU_TYPE}"
      echo "配置名称: ${OP_MODEL:-}-${OP_OS_VERSION:-}"
      echo "Git 提交: ${GITHUB_SHA}"
      echo "工作流地址: ${GITHUB_SERVER_URL}/${GITHUB_REPOSITORY}/actions/runs/${GITHUB_RUN_ID}"
      echo "编译尝试次数: ${BUILD_ATTEMPTS:-0}"
      echo "最终退出码: ${BUILD_EXIT_CODE:-unknown}"
      echo "KSU 提交日期: ${KSU_COMMIT_DATE:-unknown}"
      echo "SUSFS 提交: ${SUSFS_COMMIT_SHA:-未启用}"
      echo "SUSFS 提交日期: ${SUSFS_COMMIT_DATE:-未启用}"
      echo "编译器: ${CLANG_VERSION:-}"
      echo "优化级别: ${BUILD_INPUT_OPTIMIZE_LEVEL}"
      echo "生成时间: $(date -u '+%Y-%m-%dT%H:%M:%SZ')"
    } > "$LOG_DIR/summary.txt"

    # 编译尝试日志（compile-attempt-N.log，位于 build-logs/）
    for f in build.log install.log; do
      [ -f "$f" ] && cp "$f" "$LOG_DIR/" || true
    done
    for f in "${COMMON_KERNEL_FOLDER:-}/out/build.log" "${COMMON_KERNEL_FOLDER:-}/out/install.log"; do
      [ -f "$f" ] && cp "$f" "$LOG_DIR/" || true
    done

    df -h "${GITHUB_WORKSPACE}" > "$LOG_DIR/disk-usage.txt" 2>&1 || true
    if [ "${BUILD_INPUT_CLEAN}" = "false" ]; then
      ccache -s > "$LOG_DIR/ccache-stats.txt" 2>&1 || true
    fi

    ls -la "$LOG_DIR"
    ;;
  rejects)
    REJECTS_DIR="${GITHUB_WORKSPACE}/patch-rejects"
    mkdir -p "$REJECTS_DIR"

    SEARCH_ROOT="${CONFIG_FOLDER:-}"
    if [ -z "$SEARCH_ROOT" ] || [ ! -d "$SEARCH_ROOT" ]; then
      echo "Search root not available, skipping rejects collection."
      echo "REJ_COUNT=0" >> "$GITHUB_ENV"
      exit 0
    fi

    mapfile -t REJS < <(find "$SEARCH_ROOT" -type f -name '*.rej' 2>/dev/null || true)
    REJ_COUNT=${#REJS[@]}
    echo "Found $REJ_COUNT .rej file(s)"
    echo "REJ_COUNT=$REJ_COUNT" >> "$GITHUB_ENV"

    if [ "$REJ_COUNT" -gt 0 ]; then
      for REJ in "${REJS[@]}"; do
        REL="${REJ#"$SEARCH_ROOT"/}"
        DEST="$REJECTS_DIR/$REL"
        mkdir -p "$(dirname "$DEST")"
        cp "$REJ" "$DEST"
        ORIG="${REJ%.rej}"
        if [ -f "$ORIG" ]; then
          cp "$ORIG" "${DEST%.rej}"
        fi
        echo "$REL" >> "$REJECTS_DIR/index.txt"
      done
      echo "::warning::Found $REJ_COUNT patch reject file(s), uploaded as the Rejects artifact"
    fi
    ;;
  *) echo "Unknown operation: ${1:-}" >&2; exit 2 ;;
esac
