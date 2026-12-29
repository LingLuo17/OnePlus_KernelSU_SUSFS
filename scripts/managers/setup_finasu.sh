#!/usr/bin/env bash
set -euo pipefail
echo "::group::Add FinaSU"
source "$(dirname "$0")/driver_common.sh" FinaSU
cd "$KERNEL_PLATFORM_FOLDER"
git clone --no-checkout "$KSU_REPO_URL.git" "$KSU_FOLDER"
checkout_manager

# FinaSU 自带的 kernel/setup.sh 仍克隆上游 tiann/KernelSU，此处手动完成
# in-tree 集成：软链驱动目录并挂载 Makefile / Kconfig
DRIVER_DIR="$COMMON_KERNEL_FOLDER/drivers"
ln -sfn "$(realpath --relative-to="$DRIVER_DIR" "$KERNEL_PLATFORM_FOLDER/KernelSU/kernel")" "$DRIVER_DIR/kernelsu"
# FinaSU 把 UAPI 头文件放在仓库根目录 uapi/，内核源码里按 "uapi/xxx.h" 引用
# （allowlist.h / dispatch.c / dynamic_manager.c 等）。in-tree 集成只软链了
# KernelSU/kernel，drivers/kernelsu/uapi 不存在 → 编译报
# "fatal error: 'uapi/app_profile.h' file not found"。
# 在 kernel/ 下补一个指向仓库 uapi/ 的相对软链，让 -I$(KSU_KERNEL_DIR)
# 能解析这些引用；老版本树没有根 uapi/ 时自动跳过。
if [ -d KernelSU/uapi ] && [ ! -e KernelSU/kernel/uapi ]; then
  ln -s ../uapi KernelSU/kernel/uapi
  echo "Linked KernelSU/uapi -> KernelSU/kernel/uapi for in-tree build"
fi
# FinaSU 固定使用 SUSFS Inline 后端；所选提交必须包含该后端。
if ! grep -qE '^[[:space:]]*config KSU_HOOK_SUSFS_INLINE' KernelSU/kernel/Kconfig || \
   [ ! -x KernelSU/kernel/tools/check_susfs_inline.sh ]; then
  echo "::error::选定的 FinaSU 提交不支持 SUSFS Inline，请使用最新构建通道或更新的提交"
  exit 1
fi
if [ "${OP_SUSFS}" != "true" ]; then
  echo "::error::SUSFS Inline 需要设备配置启用 SUSFS"
  exit 1
fi
# 6.12 树上 drivers/kernelsu/include 的 -I 未生效（klog.h / arch.h / util.h
# 走 "klog.h" 形式引用会 fatal error not found），而 -I$(KSU_KERNEL_DIR)
# 本身是可用的。把 include/ 下的头文件在驱动根目录补一层同名软链，
# 让两种引用形式都能落到同一份头文件上；已存在同名文件时不动。
for h in KernelSU/kernel/include/*.h; do
  [ -e "$h" ] || continue
  hbase="$(basename "$h")"
  [ -e "KernelSU/kernel/$hbase" ] || ln -s "include/$hbase" "KernelSU/kernel/$hbase"
done
echo "KernelSU headers: $(ls KernelSU/kernel/include/*.h 2>/dev/null | wc -l) in include/, klog.h root link: $(readlink KernelSU/kernel/klog.h 2>/dev/null || echo none)"
# 先补一个空行再追加：部分 vendor 树（如 mt6835 n6x）的 drivers/Makefile
# 末行没有换行符，直接 append 会把 kernelsu 条目拼进上一行而被静默丢弃
grep -q "obj-.*CONFIG_KSU.*kernelsu/" "$DRIVER_DIR/Makefile" || \
  { echo "" >> "$DRIVER_DIR/Makefile"; echo 'obj-$(CONFIG_KSU) += kernelsu/' >> "$DRIVER_DIR/Makefile"; }
if ! grep -q 'source "drivers/kernelsu/Kconfig"' "$DRIVER_DIR/Kconfig"; then
  sed -i "/endmenu/i source \"drivers/kernelsu/Kconfig\"" "$DRIVER_DIR/Kconfig"
fi
"$COMMON_KERNEL_FOLDER/scripts/config" --file "$COMMON_KERNEL_FOLDER/arch/arm64/configs/gki_defconfig" \
  -e KSU \
  -e KALLSYMS_ALL \
  -e KSU_HOOK_SUSFS_INLINE

# 将 FinaSU 官方管理器签名证书注入内核第二信任槽（EXPECTED_SIZE2/HASH2）。
# 不注入时内核仅信任上游 KernelSU 默认槽，官方 KernelSU 管理器会抢占
# manager 身份，FinaSU 管理器显示"未安装"。
if [ -z "$KSU_CERT_SIZE" ] || [ -z "$KSU_CERT_HASH" ]; then
  echo "管理器证书未由 get-manager 传入，回退到 FinaSU 最新 Release APK 提取..."
  REL_APK=$(mktemp -d)/manager.apk
  REL_JSON=""
  for ATTEMPT in 1 2 3; do
    REL_JSON=$(curl -s --fail --max-time 30 \
      "https://api.github.com/repos/LyraVoid/FinaSU/releases/latest") \
      && [ -n "$REL_JSON" ] && break
    echo "获取 Release 信息失败，重试 ($ATTEMPT/3)..."
    sleep 5
  done
  REL_URL=$(printf '%s' "$REL_JSON" | python3 -c \
    "import json,sys; d=json.load(sys.stdin); print(next(a['browser_download_url'] for a in d.get('assets',[]) if a['name'].endswith('.apk')))" 2>/dev/null || true)
  if [ -z "$REL_URL" ]; then
    echo "::error::无法获取 FinaSU 管理器签名证书：get-manager 未传入且最新 Release 中没有 APK 资产"
    exit 1
  fi
  curl -sL --fail --retry 3 --max-time 300 -o "$REL_APK" "$REL_URL" || {
    echo "::error::下载 FinaSU Release APK 失败，无法提取管理器签名证书"
    exit 1
  }
  CERT_INFO=$(python3 "$GITHUB_WORKSPACE/scripts/finasu_compat/extract_manager_cert.py" "$REL_APK" | head -n1)
  KSU_CERT_SIZE=$(echo "$CERT_INFO" | awk '{print $1}')
  KSU_CERT_HASH=$(echo "$CERT_INFO" | awk '{print $2}')
fi
if [ -z "$KSU_CERT_SIZE" ] || [ -z "$KSU_CERT_HASH" ]; then
  echo "::error::FinaSU 管理器签名证书提取失败，FinaSU 管理器将无法被内核识别"
  exit 1
fi
echo "注入 FinaSU 管理器签名证书到内核第二信任槽: size=$KSU_CERT_SIZE sha256=$KSU_CERT_HASH"
awk -v size="$KSU_CERT_SIZE" -v hash="$KSU_CERT_HASH" '
  !done && /^ccflags-y \+= -DEXPECTED_HASH=/ {
    print
    print "# injected by OnePlus_KernelSU_SUSFS: trust the official FinaSU manager via the second signature slot"
    print "KSU_EXPECTED_SIZE2 := " size
    print "KSU_EXPECTED_HASH2 := " hash
    print "KSU_SECOND_SIGNATURE_RELEASE := 1"
    done = 1
    next
  }
  { print }
' KernelSU/kernel/Kbuild > KernelSU/kernel/Kbuild.new && mv KernelSU/kernel/Kbuild.new KernelSU/kernel/Kbuild
grep -q "^KSU_EXPECTED_SIZE2 := " KernelSU/kernel/Kbuild \
  && grep -q "^KSU_EXPECTED_HASH2 := " KernelSU/kernel/Kbuild \
  && grep -q "^KSU_SECOND_SIGNATURE_RELEASE := 1" KernelSU/kernel/Kbuild \
  || { echo "::error::Kbuild 注入失败（锚点行缺失，FinaSU 上游 Kbuild 结构可能已变化）"; exit 1; }

# 6.12 GKI 树（canoe/mt6789/mt6993 等）以 O=out 构建：make -C out 时
# kbuild 给 drivers/kernelsu 的 $(src) 是 "../drivers/kernelsu"（相对），
# FinaSU Kbuild 的 "KSU_KERNEL_DIR := $(srctree)/$(src)"（其 ifeq filter
# 只拦绝对路径）再拼一层相对 $(srctree) 得到 "../../drivers/kernelsu"，
# preinit runner 规则在 make 规则求值阶段即报
#   No rule to make target '../../drivers/kernelsu/preinit/runner/runner.c'
# （此前两步法补丁强制 KSU_NO_PREINIT 关掉 preinit 故未暴露；切到内置
# SUSFS 保留 kprobe preinit 后必现）。改为 $(wildcard) 自校验拼接
# （SukiSU-Nova builtin 同款手法）：拼出的路径看得到 runner.c 才用它，否则
# 退回 $(src)；≤6.6 树 $(src) 相对 + $(srctree) 绝对，取值与原来一致。
FINA_KB="$KSU_FOLDER/kernel/Kbuild"
if [ -f "$FINA_KB" ] && grep -qF 'KSU_KERNEL_DIR := $(srctree)/$(src)' "$FINA_KB"; then
  sed -i 's|^KSU_KERNEL_DIR := \$(srctree)/\$(src)$|KSU_KERNEL_DIR := $(if $(wildcard $(srctree)/$(src)/preinit/runner/runner.c),$(srctree)/$(src),$(src))|' "$FINA_KB"
  grep -qF 'KSU_KERNEL_DIR := $(if $(wildcard $(srctree)/$(src)/preinit/runner/runner.c),$(srctree)/$(src),$(src))' "$FINA_KB" \
    || { echo "::error::FinaSU Kbuild KSU_KERNEL_DIR 重写失败（上游 Kbuild 结构可能已变化）"; exit 1; }
  echo "🔧 compat: FinaSU KSU_KERNEL_DIR wildcard-guarded against 6.12 relative \$(src)"
fi

# FinaSU 内置实现尚未接入 SUSFS 2.4.0 新增的 sus_path UID 过滤。
# 按其官方 driver patch 补齐 supercall 和包变更时的 UID 表刷新；只改
# 检出副本，版本计算仍基于原始上游提交。
if [ -f KernelSU/kernel/extension/susfs.c ] && \
   [ -f KernelSU/kernel/manager/pkg_observer.c ]; then
  PY=python3
  "$PY" -c '' >/dev/null 2>&1 || PY=python
  "$PY" <<'PY'
from pathlib import Path
p = Path("KernelSU/kernel/extension/susfs.c")
s = p.read_text(encoding="utf-8")
old = "    case CMD_SUSFS_ADD_SUS_PATH_LOOP:\n        susfs_add_sus_path_loop(arg);\n        return 0;\n"
new = old + "    case CMD_SUSFS_SET_SUS_PATH_UID_FILTER:\n        susfs_set_sus_path_uid_filter(arg);\n        return 0;\n"
if s.count(old) != 1:
    raise SystemExit("FinaSU sus_path supercall anchor changed")
p.write_text(s.replace(old, new, 1), encoding="utf-8")

p = Path("KernelSU/kernel/manager/pkg_observer.c")
s = p.read_text(encoding="utf-8")
old = "    susfs_parse_priority_app_strings();\n#endif\n"
new = old + "#ifdef CONFIG_KSU_SUSFS_SUS_PATH\n    susfs_parse_sus_path_app_strings();\n#endif\n"
if s.count(old) != 1:
    raise SystemExit("FinaSU package observer filter anchor changed")
p.write_text(s.replace(old, new, 1), encoding="utf-8")
PY
  grep -q 'case CMD_SUSFS_SET_SUS_PATH_UID_FILTER:' KernelSU/kernel/extension/susfs.c \
    && grep -q 'susfs_parse_sus_path_app_strings();' KernelSU/kernel/manager/pkg_observer.c \
    || { echo "::error::FinaSU path UID filter integration failed"; exit 1; }
  echo "compat: connected the SUSFS path UID filter to FinaSU"
fi

# 内核完整版本号（KSU_VERSION_FULL，形如 v<tag>-<sha>@<branch>）分支段校准：
# 工作流以 --detach 检出（master / 管理器对齐提交），rev-parse --abbrev-ref
# 返回 "HEAD"，管理器「内核完整版本」显示 v1.0.x-xxxx@HEAD。
# 与 SukiSU-Nova/BakaSU 一致替换为品牌名 @LingLuo（set_version_label.sh finasu 模式）
bash "$manager_dir/set_version_label.sh" "$KSU_FOLDER" finasu
grep -qF 'KSU_VERSION_FULL := v$(if $(KSU_VERSION_TAG),$(KSU_VERSION_TAG),unknown)-$(KSU_VERSION_SHA)@LingLuo' KernelSU/kernel/Kbuild \
  || { echo "::error::FinaSU 内核完整版本号分支段替换失败（上游 Kbuild 版本行可能已变化）"; exit 1; }

record_driver
echo "::endgroup::"
