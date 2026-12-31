#!/usr/bin/env bash
set -euo pipefail
echo "::group::Install ccache"
if [ -s ccache-dl/ccache ]; then
  sudo cp -f ccache-dl/ccache /usr/bin/ccache
  sudo chmod +x /usr/bin/ccache
  echo "✅ installed custom ccache from shared artifact"
else
  echo "::warning::shared ccache artifact unavailable; using apt ccache"
fi
rm -rf ccache-dl
echo "[DEBUG] Ccache version : $(ccache --version | head -1)"
echo "::endgroup::"
echo "::group::Configure ccache environment"
if command -v ccache >/dev/null 2>&1; then
  CACHE_DIR="$GITHUB_WORKSPACE/.ccache"
  mkdir -p "$CACHE_DIR"

  SETTINGS=(
    "CCACHE_DIR=$CACHE_DIR"
    "CCACHE_MAXSIZE=12G"
    "CCACHE_COMPILERCHECK=content"
    "CCACHE_BASEDIR=${GITHUB_WORKSPACE}"
    "CCACHE_NOHASHDIR=true"
    "CCACHE_IGNOREOPTIONS=--sysroot*"
    "CCACHE_COMPRESS=true"
    "CCACHE_COMPRESSLEVEL=3"
    "CCACHE_DIRECT=true"
    "CCACHE_FILECLONE=true"
    "CCACHE_INODECACHE=true"
    "CCACHE_IS_KERNEL_COMPILING=true"
    "CCACHE_UMASK=002"
    "CCACHE_SLOPPINESS=time_macros,include_file_mtime,include_file_ctime,pch_defines,system_headers,locale"
  )
  if [[ ${BUILD_INPUT_DEBUG:-false} == true ]]; then
    SETTINGS+=("CCACHE_LOGFILE=$GITHUB_WORKSPACE/ccache.log")
  fi

  for setting in "${SETTINGS[@]}"; do
    export "$setting"
    echo "$setting" >> "$GITHUB_ENV"
  done

  if ccache -p 2>/dev/null | grep 'depend_mode' >/dev/null; then
    export CCACHE_DEPEND=true
    echo "CCACHE_DEPEND=true" >> "$GITHUB_ENV"
  fi

  echo "✅ ccache configured successfully"
  echo "Current ccache configuration:"
  ccache -p
else
  echo "ccache not found, skipping configuration."
fi
echo "::endgroup::"
