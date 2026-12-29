#!/usr/bin/env bash
set -euo pipefail
echo "::group::Install dependencies"

# Remove third-party repos that cause rate-limiting/403s on GitHub runners
sudo rm -f /etc/apt/sources.list.d/*microsoft*.list /etc/apt/sources.list.d/*azure*.list || true

# Retry loop for network resilience
for i in {1..5}; do
  echo "Attempt $i: apt-get update..."
  if sudo apt-get update -qq; then
    break
  fi
  if [ "$i" -eq 5 ]; then
    echo "❌ Failed after 5 attempts."
    exit 1
  fi
  sleep 3
done

# ubuntu-latest 已切到 26.04：liblz4-tool 过渡包被移除，直接安装 lz4
PKGS="git curl ca-certificates build-essential clang lld flex bison
      libelf-dev libssl-dev libncurses-dev zlib1g-dev lz4
      libxml2 libxml2-utils rsync aria2 zip unzip zstd dwarves file python3 ccache jq bc dos2unix kmod libdw-dev elfutils pigz"

if ! sudo DEBIAN_FRONTEND=noninteractive apt-get install -y --no-install-recommends $PKGS; then
  echo "::warning::bulk install failed, retrying one package at a time"
  MISSING=""
  for p in $PKGS; do
    sudo DEBIAN_FRONTEND=noninteractive apt-get install -y --no-install-recommends "$p" \
      || { echo "::warning::unavailable in this image: $p"; MISSING="$MISSING $p"; }
  done
  if [ -n "$MISSING" ]; then
    echo "::warning::skipped packages:$MISSING"
  fi
fi

# 旧镜像（<=24.04）里 lz4 CLI 由 liblz4-tool 提供，兜底补装
if ! command -v lz4 >/dev/null 2>&1; then
  sudo DEBIAN_FRONTEND=noninteractive apt-get install -y --no-install-recommends liblz4-tool || true
fi
command -v lz4 >/dev/null 2>&1 || { echo "::error::lz4 is required but unavailable in this image"; exit 1; }

# ZyC 等预编译 ld.lld 动态链接旧 SONAME libxml2.so.2；26.04 的 libxml2 2.15
# 只提供 libxml2.so.16，缺 .so.2 会在 kconfig 阶段直接崩：
#   ld.lld: error while loading shared libraries: libxml2.so.2
# 先试发行版包名，再按需从旧版发行版取该库放到 /usr/local/lib（不替换系统包）。
if ! ldconfig -p 2>/dev/null | grep -F 'libxml2.so.2 ' >/dev/null; then
  for p in libxml2 libxml2-16 libxml2t64; do
    sudo DEBIAN_FRONTEND=noninteractive apt-get install -y --no-install-recommends "$p" >/dev/null 2>&1 || true
    if ldconfig -p 2>/dev/null | grep -F 'libxml2.so.2 ' >/dev/null; then
      echo "✅ libxml2.so.2 provided by $p"
      break
    fi
  done
fi
if ! ldconfig -p 2>/dev/null | grep -F 'libxml2.so.2 ' >/dev/null; then
  echo "::group::Fetch legacy libxml2.so.2"
  POOL="https://archive.ubuntu.com/ubuntu/pool/main/libx/libxml2"
  TMPD=$(mktemp -d)
  GOT=0
  LIST=$(curl -fsSL --connect-timeout 10 --max-time 40 "$POOL/" 2>/dev/null \
         | grep -oE 'libxml2_[0-9][^"]*_amd64\.deb' | sort -u | head -n 8 || true)
  for deb in $LIST; do
    echo "trying $deb"
    if curl -fsSL --connect-timeout 10 --max-time 60 -o "$TMPD/l.deb" "$POOL/$deb" 2>/dev/null \
       && dpkg-deb -x "$TMPD/l.deb" "$TMPD/root" 2>/dev/null; then
      if compgen -G "$TMPD/root/usr/lib/x86_64-linux-gnu/libxml2.so.2*" >/dev/null; then
        sudo cp -a "$TMPD/root/usr/lib/x86_64-linux-gnu/"libxml2.so.2* /usr/local/lib/
        sudo ldconfig
        echo "✅ legacy libxml2.so.2 installed from $deb"
        GOT=1
        break
      fi
    fi
  done
  rm -rf "$TMPD"
  [ "$GOT" = "1" ] || echo "::warning::legacy libxml2.so.2 unavailable; prebuilt ld.lld may fail"
  echo "::endgroup::"
fi

sudo apt-get clean
echo "✅ Dependencies installed"
echo "::endgroup::"
