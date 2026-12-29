#!/usr/bin/env bash
set -euo pipefail
shopt -s nullglob
ksu_type="${KSU_VARIANT}"
JSON_BUILD_DATA=$(jq -ce 'select(type=="array" and length>0)' downloaded-artifacts/matrix.json)
device_count=$(jq length <<< "$JSON_BUILD_DATA")
kernels=(downloaded-artifacts/*-AnyKernel3.zip)
managers=(downloaded-artifacts/"$ksu_type"-Manager*.zip)
modules=(downloaded-artifacts/susfs-*.zip)
nomount=(downloaded-artifacts/nomount-*.zip)
[[ ${#kernels[@]} == "$device_count" ]] || { echo "::error::Expected $device_count kernel archives, got ${#kernels[@]}"; exit 1; }
[[ ${#managers[@]} == 1 ]] || { echo "::error::Missing or duplicate manager archive"; exit 1; }
[[ ${#modules[@]} == 1 ]] || { echo "::error::Missing or duplicate SUSFS module"; exit 1; }
nomount_row=""
if [[ "${USE_NOMOUNT}" == true ]]; then
  [[ ${#nomount[@]} == 1 ]] || { echo "::error::Missing or duplicate NoMount module"; exit 1; }
  nomount_row='| `nomount-*.zip` | NoMount 配套元模块 |'
else
  nomount=()
fi
ksu_ver_global="${MANAGER_VERSION}"
[[ "$ksu_ver_global" =~ ^[0-9]+$ && "${managers[0]##*/}" == "$ksu_type-Manager($ksu_ver_global).zip" ]] || {
  echo "::error::Unexpected manager version or archive name"
  exit 1
}
expected=$(jq -r '.[] | "\(.model_display)-\(.os_display)"' <<< "$JSON_BUILD_DATA")
while read -r device; do
  file="downloaded-artifacts/$ksu_type-$ksu_ver_global-$device-AnyKernel3.zip"
  [[ -s "$file" ]] || { echo "::error::Missing $file"; exit 1; }
done <<< "$expected"
mkdir -p release-manager
unzip -oqj "${managers[0]}" '*.apk' -d release-manager
apks=(release-manager/*.apk)
[[ ${#apks[@]} == 1 && -s "${apks[0]}" ]] || { echo "::error::Expected exactly one manager APK"; exit 1; }
printf '%s\n' "${kernels[@]}" "${apks[@]}" "${modules[@]}" "${nomount[@]}" > release-assets.txt

enabled() {
  if [[ $1 == true ]]; then echo "开启"; else echo "未开启"; fi
}

declare -A susfs_map
active_gki_keys=()
while IFS=$'\t' read -r key sha; do
  [ -n "$key" ] || continue
  active_gki_keys+=("$key")
  susfs_map[$key]="$sha"
done < <(jq -r 'to_entries[] | [.key, .value] | @tsv' <<< "$SUSFS_REFS")

manager_commit="${MANAGER_COMMIT}"
[[ "$manager_commit" =~ ^[0-9a-f]{40}$ ]] || { echo "::error::Missing manager commit"; exit 1; }
ksu_display="${manager_commit:0:7}"
KSU_REPO_URL="${MANAGER_REPO}/commit/$manager_commit"

# Build scope display: android12-5.10 -> Android 12 / 5.10
build_scope=""
for key in "${active_gki_keys[@]}"; do
  [ -z "$key" ] && continue
  scope_item=$(echo "$key" | sed -E 's/^android([0-9]+)-([0-9.]+)$/Android \1 \/ \2/')
  if [ -z "$build_scope" ]; then build_scope="$scope_item"; else build_scope="$build_scope, $scope_item"; fi
done

echo "RELEASE_NAME=OnePlus Kernel: ${ksu_type} ${ksu_ver_global} + SUSFS ${SUSFS_BASE_VERSION}" >> "$GITHUB_ENV"

# Show common features and ADIOS when available in this release.
CF=()
jq -e 'all(.[]; (.unicode  // false) == true)' <<< "$JSON_BUILD_DATA" >/dev/null 2>&1 && CF+=("🔧 Unicode Fix")
jq -e 'all(.[]; (.sdp900ma // false) == true)' <<< "$JSON_BUILD_DATA" >/dev/null 2>&1 && CF+=("🔌 Faster SDP Charging")
jq -e 'all(.[]; (.usbadb_gate // false) == true)' <<< "$JSON_BUILD_DATA" >/dev/null 2>&1 && CF+=("♆♆ USB-ADB Gate")
jq -e 'any(.[]; .adios == true)' <<< "$JSON_BUILD_DATA" >/dev/null && CF+=("🧭 ADIOS I/O Scheduler")
COMMON_FEATURES="${CF[*]}"
COMMON_FEATURES="${COMMON_FEATURES:-按设备而异}"

cat << EOF > release_notes.md
## OnePlus Kernel Release

**${ksu_type} ${ksu_ver_global}** + **SUSFS $SUSFS_BASE_VERSION**

| 项目 | 内容 |
|:---|:---|
| 发布类型 | ${RELEASE_TYPE} |
| 构建通道 | ${BUILD_CHANNEL} |
| 发布时间 | $(date -u '+%Y-%m-%d %H:%M UTC') |
| 构建范围 | $build_scope |
| 构建设备 | $device_count 台 |

### 构建配置

| 项目 | 内容 |
|:---|:---|
| KernelSU 变体 | $ksu_type |
| KernelSU 版本 | $ksu_ver_global |
| SUSFS | $SUSFS_BASE_VERSION |
| Hook 类型 | SUSFS Inline Hooks |
| LTO | thin |
| BBG 基带保护 | $(enabled "${ENABLE_BBG}") |
| 网络增强（BBR/BBRv3、qdisc、IPSet + IPv6 NAT、TTL） | $(enabled "${ENABLE_NETWORK_ENHANCEMENT}") |
| Re-Kernel 驱动 | $(enabled "${USE_REKERNEL}") |
| NoMount 挂载元模块 | $(enabled "${USE_NOMOUNT}") |
| Droidspaces & NTSync | $(enabled "${ENABLE_DROIDSPACES_NTSYNC}") |
| 优化级别 | $OPTIMIZE_LEVEL |
| MLGO | $(enabled "$MLGO") |
| 功能 | $COMMON_FEATURES |
EOF

# SUSFS commit list for the collapsible section
: > susfs_commits.md
for key in "${active_gki_keys[@]}"; do
  [ -z "$key" ] && continue
  scope_label=$(echo "$key" | sed -E 's/^android([0-9]+)-([0-9.]+)$/Android \1 \/ \2/')
  commit_url="https://gitlab.com/simonpunk/susfs4ksu/-/commit"
  if [[ "$key" == "android17-6.18" ]]; then
    commit_url="https://github.com/LingLuo17/susfs4ksu/commit"
  fi
  echo "- ${scope_label}: [\`${susfs_map[$key]:-unknown}\`](${commit_url}/${susfs_map[$key]:-unknown})" >> susfs_commits.md
done
[ -s susfs_commits.md ] || echo "- 未获取到本次构建对应的 SUSFS 提交信息" > susfs_commits.md

cat << EOF >> release_notes.md

### 下载说明

请在下方 **Assets** 中下载对应文件。

| 文件类型 | 用途 |
|:---|:---|
| \`*-AnyKernel3.zip\` | AnyKernel3 内核刷入包 |
| \`*.apk\` | Root 管理器 |
| \`susfs-*.zip\` | SUSFS 配套模块 |
$nomount_row

> [!IMPORTANT]
> 刷入前请备份原厂 Boot 镜像。
> 如果设备无法启动，请先恢复原厂镜像，再提取 KernelSU 日志进行反馈。

<details>
<summary>刷入后处理</summary>

### 正常启动

安装或更新 KernelSU 管理器后，检查 root、模块和 SUSFS 状态是否正常。

### 无法启动

1. 恢复原厂 Boot 镜像
2. 使用 KernelSU 管理器或 recovery 提取日志
3. 提交到 [Issues](${GITHUB_SERVER_URL}/${GITHUB_REPOSITORY}/issues)，并附上设备型号、Android 版本、内核版本和刷入文件名

</details>

<details>
<summary>上游提交信息</summary>

**KernelSU**

- ${ksu_type}: [\`$ksu_display\`]($KSU_REPO_URL)

**SUSFS4KSU**

$(cat susfs_commits.md)

</details>

---

刷写工具：https://github.com/Bacillusf/ReKernelFlasher

推荐模块：https://github.com/sidex15/ksu_module_susfs

Unicode 零宽绕过修复请使用 Xposed 模块：https://github.com/5ec1cff/FuseFixer

EOF

echo "--- Final Release Notes ---"
cat release_notes.md
