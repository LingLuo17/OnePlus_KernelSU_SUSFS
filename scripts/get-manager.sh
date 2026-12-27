#!/usr/bin/env bash
set -eo pipefail

VARIANT="${KSU_VARIANT}"

source "$(dirname "$0")/ksu_variant.sh" "$VARIANT"
REPO="$KSU_REPO"
EXPECTED_BRANCH="$KSU_BRANCH"

# 通道兜底解析（选择步骤异常时仍能按输入判断）
CHANNEL_KIND="${CHANNEL_KIND:-}"
PIN_MODE="${PIN_MODE:-}"
if [ -z "$CHANNEL_KIND" ]; then
  case "${BUILD_CHANNEL}" in
    最新*|测试*|latest*|HEAD*) CHANNEL_KIND="latest"; PIN_MODE="head" ;;
    *)                        CHANNEL_KIND="release"; PIN_MODE="pin" ;;
  esac
fi

ksu_version_of() {
  case "$1" in
    SukiSU-Nova) echo $((30000 + $2 + 996)) ;;
    BakaSU) echo $((30700 + $2)) ;;
    KernelSU|KernelSU-Next|FinaSU) echo $((30000 + $2)) ;;
  esac
}

# 版本号在 ABI 前，避免把 x86_64 的 64 当成 versionCode。
apk_version() {
  local name="${1##*/}"
  if [[ "$name" =~ _([0-9]+)(-(arm64-v8a|armeabi-v7a|armv7|riscv64|x86_64|x86|universal))?(-release)?\.apk$ ]]; then
    echo "${BASH_REMATCH[1]}"
  fi
}

mkdir -p manager-artifacts

# ==================== A. 官方 Release 管理器（含 SukiSU 的 manager-ci） ====================
if [ "${MANAGER_SOURCE:-ci}" = "release" ] && [ -n "${REL_APK_URL:-}" ]; then
  echo "下载 Release $REL_TAG 的管理器（$REL_APK_NAME）..."
  REL_APK="manager-artifacts/$(basename "$REL_APK_NAME")"
  if curl -sL --fail --retry 3 --max-time 300 -o "$REL_APK" "$REL_APK_URL" &&
     unzip -tq "$REL_APK" >/dev/null; then
    MANAGER_VERSION=$(apk_version "$REL_APK")
    if [[ "${MANAGER_VERSION:-}" =~ ^[0-9]+$ ]]; then
      echo "Release 管理器版本: $MANAGER_VERSION（标签 $REL_TAG，提交 ${REL_COMMIT:0:8}）"
      echo "MANAGER_VERSION=$MANAGER_VERSION" >> $GITHUB_ENV
      {
        echo "managerVer=$MANAGER_VERSION"
        echo "ksuCommit=$REL_COMMIT"
        echo "ksuBranch=$REL_TAG"
        if [ "$CHANNEL_KIND" = "release" ]; then
          echo "channelTag=$REL_TAG"
        fi
      } >> $GITHUB_OUTPUT

      # 版本一致性自检：Release 标签提交对应的 KSU 版本应与管理器 versionCode 相同
      if [ "$VARIANT" == "SukiSU-Nova" ]; then
        if [[ "${SUKISU_MAIN_COMMIT_COUNT:-}" =~ ^[0-9]+$ ]] && [ "$REL_COMMIT" = "${SUKISU_MAIN_HEAD_SHA:-}" ]; then
          REL_COUNT="$SUKISU_MAIN_COMMIT_COUNT"
        else
          SUKISU_HDR=$(mktemp)
          if curl -fsSL --retry 3 --retry-delay 3 --max-time 30 -G \
              --data-urlencode "sha=$REL_COMMIT" --data "limit=1" \
              -D "$SUKISU_HDR" -o /dev/null \
              "https://git.nya.shirkneko.top:20003/api/v1/repos/shirkneko/SukiSU/commits"; then
            REL_COUNT=$(tr -d '\r' < "$SUKISU_HDR" | sed -n 's/^[Xx]-[Tt]otal-[Cc]ount:[[:space:]]*\([0-9]*\).*/\1/p' | tail -n 1)
          else
            REL_COUNT=""
          fi
          rm -f "$SUKISU_HDR"
        fi
      else
        REL_COUNT=$(git -C KernelSU rev-list --count "$REL_COMMIT" 2>/dev/null || echo "")
      fi
      if [ -n "$REL_COUNT" ]; then
        REL_KSU_VERSION=$(ksu_version_of "$VARIANT" "$REL_COUNT")
        if [ "$MANAGER_VERSION" != "$REL_KSU_VERSION" ]; then
          echo "::warning::Release 管理器版本 $MANAGER_VERSION 与标签提交对应的 KSU 版本 $REL_KSU_VERSION 不一致"
        fi
      fi

      if [ "$VARIANT" == "FinaSU" ]; then
        # 从该 Release 的管理器 APK 提取签名证书（DER），供内核侧第二信任槽
        # （EXPECTED_SIZE2/EXPECTED_HASH2）对齐。FinaSU 的内核只信任槽内
        # 签名的管理器，不注入证书时 root 会被官方 KernelSU 管理器抢占
        echo "从 Release 管理器 APK 提取签名证书..."
        CERT_INFO=$(python3 "$GITHUB_WORKSPACE/scripts/finasu_compat/extract_manager_cert.py" "$REL_APK" | head -n1)
        if [ -n "$CERT_INFO" ]; then
          CERT_SIZE=$(echo "$CERT_INFO" | awk '{print $1}')
          CERT_HASH=$(echo "$CERT_INFO" | awk '{print $2}')
          echo "managerCertSize=$CERT_SIZE" >> $GITHUB_OUTPUT
          echo "managerCertHash=$CERT_HASH" >> $GITHUB_OUTPUT
          echo "Release 管理器证书: size=$CERT_SIZE sha256=$CERT_HASH"
        else
          echo "::warning::未能从 Release 管理器 APK 提取签名证书，内核侧将回退到最新 Release APK 提取"
        fi
      fi
      echo "MANAGER_FETCH_OK=true" >> $GITHUB_ENV
      exit 0
    fi
    echo "::warning::无法从 Release 管理器文件名解析版本（$(basename "$REL_APK")）"
  else
    echo "::warning::Release 管理器下载失败"
  fi
  rm -rf manager-artifacts && mkdir -p manager-artifacts
fi

# 正式版不混用测试构建；SukiSU 的测试版也只从 Forgejo Release 获取。
if [ "$VARIANT" = "SukiSU-Nova" ] || { [ "$VARIANT" != "FinaSU" ] && [ "$CHANNEL_KIND" = "release" ]; }; then
  echo "::error::未能从 $REPO Release 获取管理器（通道 $CHANNEL_KIND）"
  exit 1
fi

# ==================== B. FinaSU 正式通道：Release 管理器 ====================
# 最新通道走下方 CI 构建路径，取 build-manager.yml 的最新产物。
if [ "$VARIANT" == "FinaSU" ] && [ "$PIN_MODE" != "head" ]; then
  echo "FinaSU：管理器取最新 Release APK..."
  REL_JSON=""
  for ATTEMPT in 1 2 3; do
    REL_JSON=$(curl -s --fail --max-time 30 -H "Authorization: token ${GH_TOKEN}" \
      "https://api.github.com/repos/LyraVoid/FinaSU/releases/latest") && [ -n "$REL_JSON" ] && break
    echo "获取 FinaSU 最新 Release 失败，重试 ($ATTEMPT/3)..."
    sleep 5
  done
  [ -z "$REL_JSON" ] && { echo "无法获取 FinaSU 最新 Release 信息"; exit 1; }

  REL_TAG=$(printf '%s' "$REL_JSON" | jq -r '.tag_name')
  REL_APK_URL=$(printf '%s' "$REL_JSON" | jq -r '[.assets[] | select(.name | endswith("-release.apk"))][0].browser_download_url')
  # /releases/latest 不含 pre-release；无 APK 资产时回退检索最近 10 个 Release
  if [ -z "$REL_APK_URL" ] || [ "$REL_APK_URL" = "null" ]; then
    echo "Release $REL_TAG 中无 APK 资产，回退检索最近 Release 列表..."
    REL_LIST=$(curl -s --fail --max-time 30 -H "Authorization: token ${GH_TOKEN}" \
      "https://api.github.com/repos/LyraVoid/FinaSU/releases?per_page=10")
    REL_APK_URL=$(printf '%s' "$REL_LIST" | jq -r '[.[] | select(.draft == false) | .assets[] | select(.name | endswith("-release.apk")) | .browser_download_url][0]')
  fi
  if [ -z "$REL_APK_URL" ] || [ "$REL_APK_URL" = "null" ]; then
    echo "FinaSU 最近的 Release 中均未找到管理器 APK"
    exit 1
  fi

  echo "下载 FinaSU 发行版管理器: Release $REL_TAG"
  rm -rf manager-artifacts
  mkdir -p manager-artifacts
  APK_NAME=$(basename "$REL_APK_URL")
  if ! curl -sL --fail --retry 3 --max-time 300 -o "manager-artifacts/$APK_NAME" "$REL_APK_URL"; then
    echo "下载 FinaSU 管理器失败: $REL_APK_URL"
    exit 1
  fi
  APK_FILE="manager-artifacts/$APK_NAME"

  # APK 文件名形如 FinaSU_v1.0.10_33030-release.apk，末段数字即 versionCode
  ACTUAL_VERSION=$(apk_version "$APK_FILE")
  if ! [[ "$ACTUAL_VERSION" =~ ^[0-9]+$ ]]; then
    echo "无法从 FinaSU 管理器 APK 文件名解析版本 ($(basename "$APK_FILE"))"
    exit 1
  fi
  MANAGER_VERSION="$ACTUAL_VERSION"

  # 最新：内核锁定 master HEAD；正式回退：锁定 Release 标签提交
  if [ "$PIN_MODE" = "head" ]; then
    KSU_COMMIT=$(git -C KernelSU rev-parse "origin/${EXPECTED_BRANCH}^{commit}" 2>/dev/null \
      || git ls-remote "https://github.com/LyraVoid/FinaSU.git" "refs/heads/${EXPECTED_BRANCH}" 2>/dev/null | awk '{print $1}')
  else
    KSU_COMMIT=$(git -C KernelSU rev-parse "${REL_TAG}^{commit}" 2>/dev/null \
      || git ls-remote "https://github.com/LyraVoid/FinaSU.git" "refs/tags/${REL_TAG}^{}" 2>/dev/null | awk '{print $1}')
  fi
  if [ -z "$KSU_COMMIT" ]; then
    echo "::warning::无法解析内核对齐提交，内核侧将跟随默认分支 HEAD"
  else
    PIN_COUNT=$(git -C KernelSU rev-list --count "$KSU_COMMIT" 2>/dev/null || echo "")
    if [ -n "$PIN_COUNT" ]; then
      echo "内核 KSU 版本将对齐 ${KSU_COMMIT:0:8}: $(ksu_version_of "$VARIANT" "$PIN_COUNT")"
    fi
  fi

  # 提取管理器签名证书（DER size + sha256），供内核侧第二信任槽
  # （EXPECTED_SIZE2/HASH2）对齐；不注入时内核信任上游 KernelSU 默认槽，
  # root 会被官方 KernelSU 管理器抢占、FinaSU 管理器显示"未安装"
  CERT_INFO=$(python3 "$GITHUB_WORKSPACE/scripts/finasu_compat/extract_manager_cert.py" "$APK_FILE" | head -n1)
  if [ -z "$CERT_INFO" ]; then
    echo "::error::未能从 FinaSU 管理器 APK 提取签名证书"
    exit 1
  fi
  CERT_SIZE=$(echo "$CERT_INFO" | awk '{print $1}')
  CERT_HASH=$(echo "$CERT_INFO" | awk '{print $2}')
  echo "管理器签名证书: size=$CERT_SIZE sha256=$CERT_HASH"

  echo "选择 FinaSU Release $REL_TAG, APK 实测版本 $MANAGER_VERSION"
  echo "MANAGER_VERSION=$MANAGER_VERSION" >> $GITHUB_ENV
  echo "managerVer=$MANAGER_VERSION" >> $GITHUB_OUTPUT
  echo "ksuCommit=$KSU_COMMIT" >> $GITHUB_OUTPUT
  echo "ksuBranch=$REL_TAG" >> $GITHUB_OUTPUT
  echo "managerCertSize=$CERT_SIZE" >> $GITHUB_OUTPUT
  echo "managerCertHash=$CERT_HASH" >> $GITHUB_OUTPUT
  echo "MANAGER_FETCH_OK=true" >> $GITHUB_ENV
  exit 0
fi

# ==================== C. 最新通道：官方 CI 管理器 ====================
ACTIONS_API="https://api.github.com/repos/$REPO/actions"
actions_json() {
  curl -fsSL --retry 3 --max-time 30 -H "Authorization: Bearer $GH_TOKEN" "$ACTIONS_API/$1"
}

# FinaSU 沿用按日期窗口查找最新成功构建的策略。
finasu_builds() {
  local today from days page runs candidates
  today=$(date -u +%Y-%m-%d)
  for days in 0 7 30 90 365; do
    from=$(date -u -d "today - $days days" +%Y-%m-%d)
    candidates=$(
      for page in 1 2 3; do
        runs=$(actions_json "workflows/build-manager.yml/runs?status=success&created=$from..$today&per_page=30&page=$page") || exit 1
        jq -r '.workflow_runs[]
          | select(.event == "push" or .event == "workflow_dispatch")
          | [.created_at, .id, .head_sha, .head_branch] | @tsv' <<< "$runs"
        [ "$(jq '.workflow_runs | length' <<< "$runs")" -eq 30 ] || break
      done
    ) || return 1
    if [ -n "$candidates" ]; then
      sort -ru <<< "$candidates"
      return
    fi
  done
}

download_manager_artifact() {
  local id="$1" entry
  echo "下载构建 $MANAGER_BUILD_ID ($MANAGER_BRANCH, $CREATED, ${MANAGER_HEAD_SHA:0:8}) 的管理器..."
  rm -rf manager-artifacts || return 1
  mkdir -p manager-artifacts || return 1
  curl -fsSL --retry 3 --max-time 300 -H "Authorization: Bearer $GH_TOKEN" \
    -o manager-artifacts/manager.zip "$ACTIONS_API/artifacts/$id/zip" || return 1

  if [ "$VARIANT" != "FinaSU" ]; then
    # 仅上传选中的正式签名 APK，排除 Next 的 spoofed 版和中间产物。
    entry=$(unzip -Z1 manager-artifacts/manager.zip | awk -F/ -v abi="$MANAGER_ABI" -v prefix="$MANAGER_PREFIX" '
      /-release\.apk$/ && tolower($0) !~ /wear|spoofed|debug|armeabi|x86|riscv/ {
        if (prefix != "" && index($NF, prefix) != 1) next
        if (abi == "arm64-v8a" && !/-arm64-v8a-release\.apk$/) next
        if (!found) { print; found=1 }
      }') || return 1
    [ -n "$entry" ] || return 1
    unzip -oqj manager-artifacts/manager.zip "$entry" -d manager-artifacts || return 1
    APK_FILE="manager-artifacts/${entry##*/}"
  else
    unzip -oq manager-artifacts/manager.zip -d manager-artifacts || return 1
    APK_FILE=$(find manager-artifacts -type f -name "*-arm64-v8a-release.apk" -print -quit)
    if [ -z "$APK_FILE" ]; then
      APK_FILE=$(find manager-artifacts -type f -name "*release.apk" ! -name "*debug*" -print -quit)
    fi
  fi
  rm -f manager-artifacts/manager.zip
  [ -f "$APK_FILE" ] || return 1
  unzip -tq "$APK_FILE" >/dev/null || return 1
  MANAGER_VERSION=$(apk_version "$APK_FILE")
  [[ "$MANAGER_VERSION" =~ ^[0-9]+$ ]]
}

MANAGER_VERSION=""
if [ "$VARIANT" != "FinaSU" ]; then
  # 按产物上传时间查找，跳过其他分支、PR、过期产物及未成功的构建。
  PAGE=1
  while :; do
    DATA=$(actions_json "artifacts?name=$MANAGER_ARTIFACT&per_page=100&page=$PAGE")
    CANDIDATES=$(jq -r --arg name "$MANAGER_ARTIFACT" --arg branch "$KSU_BRANCH" '
      [.artifacts[]
       | select(.name == $name and .expired == false)
       | select(.workflow_run.head_branch == $branch)
       | select(.workflow_run.repository_id == .workflow_run.head_repository_id)]
      | sort_by(.created_at, .id) | reverse[]
      | [.created_at, .workflow_run.id, .workflow_run.head_sha, .workflow_run.head_branch, .id]
      | @tsv' <<< "$DATA")
    while IFS=$'\t' read -r CREATED MANAGER_BUILD_ID MANAGER_HEAD_SHA MANAGER_BRANCH ARTIFACT_ID; do
      [ -n "$ARTIFACT_ID" ] || continue
      RUN=$(actions_json "runs/$MANAGER_BUILD_ID") || continue
      jq -e --arg sha "$MANAGER_HEAD_SHA" --arg branch "$KSU_BRANCH" --arg workflow "$MANAGER_WORKFLOW" '
        .path == (".github/workflows/" + $workflow) and .head_branch == $branch
        and .head_sha == $sha and .conclusion == "success"
        and (.event == "push" or .event == "workflow_dispatch")' <<< "$RUN" >/dev/null || continue
      if download_manager_artifact "$ARTIFACT_ID"; then
        break 2
      fi
    done <<< "$CANDIDATES"
    [ "$(jq '.artifacts | length' <<< "$DATA")" -eq 100 ] || break
    PAGE=$((PAGE + 1))
  done
else
  # FinaSU 的 manager 是重新签名后的可发布 APK。
  CANDIDATES=$(finasu_builds)
  while IFS=$'\t' read -r CREATED MANAGER_BUILD_ID MANAGER_HEAD_SHA MANAGER_BRANCH; do
    [ -n "$MANAGER_BUILD_ID" ] || continue
    ARTIFACTS=$(actions_json "runs/$MANAGER_BUILD_ID/artifacts?per_page=100") || continue
    ARTIFACT_ID=$(jq -r '[.artifacts[] | select(.name == "manager" and .expired == false)][0].id // empty' <<< "$ARTIFACTS")
    [ -n "$ARTIFACT_ID" ] || continue
    if download_manager_artifact "$ARTIFACT_ID"; then
      break
    fi
  done <<< "$CANDIDATES"
fi

if [ -z "$MANAGER_VERSION" ]; then
  echo "未获取到可用的 Manager artifact。"
  exit 1
fi
echo "选择 Manager 构建 $MANAGER_BUILD_ID ($MANAGER_BRANCH, ${MANAGER_HEAD_SHA:0:8}), APK 实测版本 $MANAGER_VERSION"

if [ "$VARIANT" == "FinaSU" ]; then
  # 最新通道的 FinaSU 管理器来自 CI artifact，签名证书需从该 APK 提取，
  # 供内核第二信任槽对齐。
  CERT_INFO=$(python3 "$GITHUB_WORKSPACE/scripts/finasu_compat/extract_manager_cert.py" "$APK_FILE" | head -n1)
  if [ -z "$CERT_INFO" ]; then
    echo "::error::未能从 FinaSU 管理器 APK 提取签名证书"
    exit 1
  fi
  CERT_SIZE=$(echo "$CERT_INFO" | awk '{print $1}')
  CERT_HASH=$(echo "$CERT_INFO" | awk '{print $2}')
  echo "管理器签名证书: size=$CERT_SIZE sha256=$CERT_HASH"
  echo "managerCertSize=$CERT_SIZE" >> $GITHUB_OUTPUT
  echo "managerCertHash=$CERT_HASH" >> $GITHUB_OUTPUT
fi

# 内核侧将对齐到该构建的同一提交，
# 因此对比"该提交对应的 KSU 版本"而非默认分支 HEAD 的版本
PIN_COUNT=$(git -C KernelSU rev-list --count "$MANAGER_HEAD_SHA" 2>/dev/null || echo "")
if [ -n "$PIN_COUNT" ]; then
  PINNED_KSU_VERSION=$(ksu_version_of "$VARIANT" "$PIN_COUNT")
  if [ -n "$PINNED_KSU_VERSION" ]; then
    echo "内核 KSU 版本将对齐构建提交 ${MANAGER_HEAD_SHA:0:8}: $PINNED_KSU_VERSION"
    if [ "$MANAGER_VERSION" != "$PINNED_KSU_VERSION" ]; then
      echo "::warning::Manager 实测版本 $MANAGER_VERSION 与构建提交对应的 KSU 版本 $PINNED_KSU_VERSION 不一致"
    fi
  elif [ -n "${KSU_VERSION:-}" ] && [ "$MANAGER_VERSION" != "$KSU_VERSION" ]; then
    echo "::warning::Manager 实测版本 $MANAGER_VERSION 与内核 KSU 版本 ${KSU_VERSION} 不一致"
  fi
elif [ -n "${KSU_VERSION:-}" ] && [ "$MANAGER_VERSION" != "$KSU_VERSION" ]; then
  echo "::warning::Manager 实测版本 $MANAGER_VERSION 与内核 KSU 版本 ${KSU_VERSION} 不一致（无法计算构建提交对应的版本）"
fi

echo "MANAGER_VERSION=$MANAGER_VERSION" >> $GITHUB_ENV
echo "managerVer=$MANAGER_VERSION" >> $GITHUB_OUTPUT
echo "ksuCommit=$MANAGER_HEAD_SHA" >> $GITHUB_OUTPUT
echo "ksuBranch=$MANAGER_BRANCH" >> $GITHUB_OUTPUT
echo "MANAGER_FETCH_OK=true" >> $GITHUB_ENV
