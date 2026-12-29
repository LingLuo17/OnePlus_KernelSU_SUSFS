#!/usr/bin/env bash
set -euo pipefail
echo "::group::Build kernel"

cd "$COMMON_KERNEL_FOLDER"
: > "$COMMON_KERNEL_FOLDER/.scmversion"

export PYTHONWARNINGS="${PYTHONWARNINGS}"

echo "Getting last commit timestamp from kernel source..."
COMMIT_TIMESTAMP=$(git log -1 --format=%ct 2>/dev/null || echo "$(date +%s)")

WORKSPACE="${GITHUB_WORKSPACE}"
MAP="-fdebug-prefix-map=${WORKSPACE}=."
MPMAP="-fmacro-prefix-map=${WORKSPACE}=."
FPMAP="-ffile-prefix-map=${WORKSPACE}=."

# add_kcflag() - append kcflags without failing the build when the
# toolchain rejects a flag (probed with a tiny aarch64 compile)
add_kcflag() {
  if printf 'int g(int a){return a+1;} int f(int a){return g(a)*2;}\n' \
    | clang --target=aarch64-linux-gnu -O2 "$@" -x c - -c -o /dev/null 2>/dev/null; then
    KCFLAGS="${KCFLAGS:+$KCFLAGS }$*"
  else
    # Expected on older vendor toolchains: keep it out of annotations
    # so every kernel job does not get an MLGO warning.
    echo "Toolchain rejected flag(s), skipping: $*"
  fi
}

if [ "${BUILD_INPUT_MLGO}" = "true" ]; then
  add_kcflag -mllvm -regalloc-enable-advisor=release
fi

export KCFLAGS="${KCFLAGS:-} $MAP $MPMAP $FPMAP -no-canonical-prefixes -fdiagnostics-color=never -Qunused-arguments -Wno-unused-command-line-argument -D__ANDROID_COMMON_KERNEL__"
export KCPPFLAGS="${KCPPFLAGS:-} $MAP $MPMAP $FPMAP"

export LLVM=1 LLVM_IAS=1
export ARCH=arm64 SUBARCH=arm64
export CROSS_COMPILE=aarch64-linux-gnu-
export PAHOLE="$KERNEL_PLATFORM_FOLDER/prebuilts/kernel-build-tools/linux-x86/bin/pahole"
if [[ ! -x "$PAHOLE" && -x "$KERNEL_PLATFORM_FOLDER/prebuilts/kernel-build-tools/linux_musl-x86/bin/pahole" ]]; then
  export PAHOLE="$KERNEL_PLATFORM_FOLDER/prebuilts/kernel-build-tools/linux_musl-x86/bin/pahole"
fi
export LD=ld.lld HOSTLD=ld.lld AR=llvm-ar NM=llvm-nm
export OBJCOPY=llvm-objcopy OBJDUMP=llvm-objdump STRIP=llvm-strip

set +u
source "$KERNEL_PLATFORM_FOLDER/build/kernel/_setup_env.sh" 2>/dev/null || true
set -u

echo '#!/bin/bash' > "$COMMON_KERNEL_FOLDER/ld-wrapper"
echo 'ld.lld "$@" --thinlto-jobs=$(nproc --all)' >> "$COMMON_KERNEL_FOLDER/ld-wrapper"
chmod +x "$COMMON_KERNEL_FOLDER/ld-wrapper"

export SOURCE_DATE_EPOCH=$COMMIT_TIMESTAMP
export KBUILD_BUILD_TIMESTAMP="${EFFECTIVE_BUILD_TIMESTAMP:-$(TZ='CST-8' date +'%a %b %d %T UTC %Y')}"
echo "📅 Kernel build timestamp: $KBUILD_BUILD_TIMESTAMP"
echo "EFFECTIVE_BUILD_TIMESTAMP=$KBUILD_BUILD_TIMESTAMP" >> "$GITHUB_ENV"
export KBUILD_BUILD_USER="${BUILD_USER:-kernel}"
export KBUILD_BUILD_HOST="${BUILD_HOST:-kleaf}"
export KBUILD_BUILD_VERSION=1
echo "🔢 SOURCE_DATE_EPOCH: $SOURCE_DATE_EPOCH"
echo "👤 Build user: $KBUILD_BUILD_USER"
echo "🖥️  Build host: $KBUILD_BUILD_HOST"

if [ "${BUILD_INPUT_CLEAN}" = "false" ]; then
  export CC="ccache clang" CXX="ccache clang++"
  echo "🚀 ccache-accelerated build"
else
  export CCACHE_DISABLE=1
  export CC=clang CXX=clang++
  echo "🧹 Clean build mode"
fi
export HOSTCC="$CC" HOSTCXX="$CXX"

export OUT=out
kbuild=(make --no-print-directory -f "$GITHUB_WORKSPACE/kernel/Makefile")
mkdir -p "$OUT"

echo "============================================"
echo "🔍 Compiler & ccache Verification"
echo "============================================"
echo "PATH: ${PATH:0:200}..."
echo "which clang: $(which clang)"
echo "CC: $CC"
echo "CXX: $CXX"
clang --version 2>&1 | head -n1 || true
if [ "${BUILD_INPUT_CLEAN}" = "false" ]; then
  echo "ccache configuration:"
  ccache -p | grep -E "(compression|direct_mode|readonly_direct|depend|sloppiness)" || true
  echo "ccache pre-build status:"
  ccache -s | head -n 20
fi
echo "============================================"

"${kbuild[@]}" gki_defconfig
bash "$GITHUB_WORKSPACE/scripts/build/configure_kernel.sh" final
"${kbuild[@]}" olddefconfig
bash "$GITHUB_WORKSPACE/scripts/build/validate_manager_config.sh" "$BUILD_INPUT_KSU_TYPE" "$OUT/.config"

# Kbuild decides whether to include preinit when parsing the driver.
# Prepare its UAPI headers before Image even with a warm or disabled cache.
if [[ "${BUILD_INPUT_KSU_TYPE}" == KernelSU || "${BUILD_INPUT_KSU_TYPE}" == KernelSU-Next ]]; then
  if [ -f "$KSU_FOLDER/kernel/preinit/runner/runner.c" ]; then
    "${kbuild[@]}" -j"$(nproc)" headers
    test -s "$OUT/usr/include/linux/unistd.h"
  fi
fi

# ── 开机必需配置守卫 ─────────────────────────────────────────────────────
# 只有 DEVTMPFS 是真正致命的：缺失会让 ueventd 建不出设备节点，
# first-stage mount 失败卡第一屏。在编译前直接失败，比刷成砖再排查便宜。
#
# 不要把 SYSVIPC / POSIX_MQUEUE / IPC_NS / BT 之类列进来判死刑：
# 它们的取值由厂商 defconfig 片段决定，且 6.1 起 BT 受 RFKILL=m 钳制
# 只能是 m，判 =y 会让整个 6.x 矩阵在编译前就被误杀。其余项只打印
# 实际取值，供排障时对照，不改变构建结果。
echo "::group::Verify boot-critical configs"
if ! grep -qx "CONFIG_DEVTMPFS=y" "$OUT/.config"; then
  echo "::error::CONFIG_DEVTMPFS is not =y (actual: $(grep -E '^CONFIG_DEVTMPFS=|^# CONFIG_DEVTMPFS ' "$OUT/.config" | head -1 || echo 'absent'))"
  echo "The built Image would NOT boot. Aborting before packaging."
  exit 1
fi
echo "✅ CONFIG_DEVTMPFS=y"

echo "Config report (ds=${OP_DS:-unset}, informational only):"
for opt in CONFIG_SYSVIPC CONFIG_POSIX_MQUEUE CONFIG_IPC_NS \
           CONFIG_USER_NS CONFIG_PID_NS CONFIG_MACVLAN \
           CONFIG_BT CONFIG_RFKILL CONFIG_TLS; do
  echo "  $(grep -E "^${opt}=|^# ${opt} " "$OUT/.config" | head -1 || echo "${opt}: absent")"
done
echo "::endgroup::"

echo "============================================"
echo "🔧 Build Configuration"
echo "============================================"
echo "Device: ${OP_MODEL}"
echo "Kernel: ${KERNEL_FULL_VER}"
echo "Threads: $(nproc --all)"
echo "Optimization: ${BUILD_INPUT_OPTIMIZE_LEVEL}"
echo "Base KCFLAGS: ${KCFLAGS:0:150}..."
echo "Base KCPPFLAGS: ${KCPPFLAGS:0:150}..."
echo "Timestamp: $KBUILD_BUILD_TIMESTAMP"
echo "Workspace: $WORKSPACE"

if [ "${BUILD_INPUT_CLEAN}" = "false" ]; then
  echo "ccache: ENABLED ($CCACHE_DIR, $CCACHE_MAXSIZE)"
  if [ ! -d "$CCACHE_DIR" ] || [ -z "$(find "$CCACHE_DIR" -maxdepth 2 -type f -print -quit 2>/dev/null)" ]; then
    echo "🔥 Priming cache with header preprocessing..."
    "${kbuild[@]}" warmup 2>&1 | head -n 20 || true
  fi
else
  echo "ccache: DISABLED"
fi

# ---------------------------------------------------------------
# host 工具链兼容：Ubuntu 26.04 runner 的 glibc(>=2.42) 给 strchr()/strstr()
# 引入了 const 保留重载，strchr(const char *, int) 现在返回 const char *。
# 6.x 内核 tools/lib/bpf/libbpf.c 中把结果赋给 char * 的语句因此触发
#     -Werror,-Wincompatible-pointer-types-discards-qualifiers
# 使 resolve_btfids（BTF 编译必需）失败，6.1/6.6/6.12 全系设备挂掉。
# 对两条已知语句补显式 cast：幂等，5.10/5.15 无这些语句时自动跳过。
LIBBPF_PATCHED=0
while IFS= read -r LIBBPF_SRC; do
  [ -n "$LIBBPF_SRC" ] || continue
  LIBBPF_BEFORE=$(md5sum "$LIBBPF_SRC" | cut -d' ' -f1)
  sed -i -E \
    -e "s/^([[:space:]]*)next_path[[:space:]]*=[[:space:]]*strchr\(s,[[:space:]]*':'\);/\1next_path = (char *)strchr(s, ':');/" \
    -e "s/^([[:space:]]*)res[[:space:]]*=[[:space:]]*strstr\(sym_name,[[:space:]]*\"\.llvm\.\"\);/\1res = (char *)strstr(sym_name, \".llvm.\");/" \
    "$LIBBPF_SRC"
  LIBBPF_AFTER=$(md5sum "$LIBBPF_SRC" | cut -d' ' -f1)
  if [ "$LIBBPF_BEFORE" != "$LIBBPF_AFTER" ]; then
    echo "🩹 const-preserving strchr/strstr patched: ${LIBBPF_SRC#"$COMMON_KERNEL_FOLDER"/}"
    LIBBPF_PATCHED=$((LIBBPF_PATCHED + 1))
  fi
done <<< "$(find "$COMMON_KERNEL_FOLDER" -maxdepth 6 -type f -path '*/tools/lib/bpf/libbpf.c' 2>/dev/null)"
echo "🩹 libbpf.c host-tool patches applied: $LIBBPF_PATCHED file(s)"
# ---------------------------------------------------------------

BUILD_START=$(date +%s)
set -o pipefail

# 每次编译尝试独立落盘 compile-attempt-N.log（失败重试，上限 2 次）
BUILD_LOG_DIR="$GITHUB_WORKSPACE/build-logs"
mkdir -p "$BUILD_LOG_DIR"
MAX_ATTEMPTS=2
BUILD_ATTEMPTS=0
BUILD_EXIT_CODE=1

jobs=$(nproc --all)
for ((ATTEMPT=1; ATTEMPT<=MAX_ATTEMPTS; ATTEMPT++)); do
  BUILD_ATTEMPTS=$ATTEMPT
  echo "========== 编译尝试 $ATTEMPT/$MAX_ATTEMPTS =========="
  if "${kbuild[@]}" -j"$jobs" image 2>&1 | tee build.log "$BUILD_LOG_DIR/compile-attempt-$ATTEMPT.log"; then
    BUILD_EXIT_CODE=0
    break
  fi
  BUILD_EXIT_CODE=1
  echo "❌ Attempt $ATTEMPT failed"
  [ "$ATTEMPT" -lt "$MAX_ATTEMPTS" ] && echo "Retrying..."
done

echo "BUILD_ATTEMPTS=$BUILD_ATTEMPTS" >> "$GITHUB_ENV"
echo "BUILD_EXIT_CODE=$BUILD_EXIT_CODE" >> "$GITHUB_ENV"

if [ "$BUILD_EXIT_CODE" != "0" ]; then
  echo "::error::Kernel build failed after $BUILD_ATTEMPTS attempt(s)"
  echo "::group::Last 100 lines of build log"
  tail -n 100 "$BUILD_LOG_DIR/compile-attempt-$BUILD_ATTEMPTS.log" || true
  echo "::endgroup::"
  exit 1
fi

if [ "${BUILD_INPUT_DEBUG}" == "true" ]; then
  "${kbuild[@]}" -j"$jobs" modules_install 2>&1 | tee install.log

  cp build.log "$DEBUG_ARTIFACTS_FOLDER/build.log"
  cp install.log "$DEBUG_ARTIFACTS_FOLDER/install.log"
  rsync -av --no-links --exclude='build' "$COMMON_KERNEL_FOLDER/out/install/lib/modules"/*/ "$DEBUG_ARTIFACTS_FOLDER"
  cp "$COMMON_KERNEL_FOLDER/out/vmlinux" "$DEBUG_ARTIFACTS_FOLDER/vmlinux"
  cp "$COMMON_KERNEL_FOLDER/out/Module.symvers" "$DEBUG_ARTIFACTS_FOLDER/Module.symvers"
  cp "$COMMON_KERNEL_FOLDER/out/System.map" "$DEBUG_ARTIFACTS_FOLDER/System.map"

  ls -la "$DEBUG_ARTIFACTS_FOLDER"
fi

BUILD_END=$(date +%s)
BUILD_TIME=$((BUILD_END - BUILD_START))

echo "BUILD_TIME=$BUILD_TIME" >> "$GITHUB_ENV"

IMG="$OUT/arch/arm64/boot/Image"
if [ ! -f "$IMG" ]; then
  echo "::error::Kernel Image missing"
  echo "::group::Last 100 lines of build log"
  tail -n 100 build.log || echo "Build log not available"
  echo "::endgroup::"
  exit 1
fi

IMG_SIZE=$(stat -c%s "$IMG")

echo "============================================"
echo "✅ Build Completed Successfully"
echo "============================================"
echo "Duration: $((BUILD_TIME / 60))m $((BUILD_TIME % 60))s"
echo "Image: $(numfmt --to=iec-i --suffix=B "$IMG_SIZE")"

echo ""
echo "::endgroup::"
