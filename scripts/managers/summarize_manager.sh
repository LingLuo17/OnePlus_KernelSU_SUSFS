#!/usr/bin/env bash
set -eo pipefail
VARIANT="${BUILD_INPUT_KSU_VARIANT}"
MANAGER_VER="${MANAGER_VERSION}"
[ -n "$MANAGER_VER" ] || MANAGER_VER="未获取"

case "${BUILD_INPUT_BUILD_CHANNEL}" in
  最新*|测试*|latest*|HEAD*) CH_LABEL="最新通道（HEAD）" ;;
  *) CH_LABEL="正式通道（Release）" ;;
esac

flag() { [ "$1" = "true" ] && echo "✅ 启用" || echo "➖ 关闭"; }

[ -n "$VER_ROW" ] || VER_ROW="默认"
[ -n "$TIME_ROW" ] || TIME_ROW="自动（当前北京时间）"

{
  echo "## 📊 构建总结"
  echo ""
  echo "**$VARIANT** · 管理器 \`$MANAGER_VER\` · $CH_LABEL"
  echo ""
  echo "### ⚙️ 构建选项"
  echo ""
  echo "| 功能 | 选择 |"
  echo "|:---|:---|"
  echo "| SUSFS | ✅ 启用 |"
  echo "| Droidspaces 容器 & NTSync | $(flag "${BUILD_INPUT_ENABLE_DROIDSPACES_NTSYNC}") |"
  echo "| BBG 基带保护 | $(flag "${BUILD_INPUT_ENABLE_BBG}") |"
  echo "| 网络增强 | $(flag "${BUILD_INPUT_ENABLE_NETWORK_ENHANCEMENT}") |"
  echo "| Re-Kernel 驱动 | $(flag "${BUILD_INPUT_USE_REKERNEL}") |"
  echo "| NoMount 元模块 | $(flag "${BUILD_INPUT_USE_NOMOUNT}") |"
  echo "| 优化级别 | \`${BUILD_INPUT_OPTIMIZE_LEVEL}\` |"
  echo "| MLGO | $(flag "${BUILD_INPUT_MLGO}") |"
  echo "| 工具链同步 | $(flag "${BUILD_INPUT_MIRROR_TOOLCHAINS}") |"
  echo "| 自定义内核版本名 | ${VER_ROW} |"
  echo "| 自定义构建时间 | ${TIME_ROW} |"
} >> "$GITHUB_STEP_SUMMARY"
