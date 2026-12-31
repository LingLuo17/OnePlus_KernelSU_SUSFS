#!/usr/bin/env bash
# Exercise both workflow modes with machine-readable ccache counters.
set -euo pipefail
root=$(cd "$(dirname "$0")/.." && pwd)
tmp=$(mktemp -d)
trap 'rm -rf -- "$tmp"' EXIT
cd "$tmp"
export GITHUB_WORKSPACE=$tmp GITHUB_ENV=$tmp/env GITHUB_OUTPUT=$tmp/output
export MODEL_FLAT=OnePlus-13 OP_OS_VERSION=C16 KERNEL_FULL_VER=android15-6.6.118
export BUILD_INPUT_DEBUG=false
unset CCACHE_LOGFILE
ccache() {
  case "$1" in
    --version) echo 'ccache fixture' ;;
    -p|-c) return 0 ;;
    --evict-older-than) [[ $2 == 43200s && $BUILD_INPUT_DEBUG == false ]] && touch evicted ;;
    --print-stats) cat counters ;;
    *) return 1 ;;
  esac
}
export -f ccache
setup=$root/.github/actions/prepare-runner/configure_ccache.sh
report=$root/scripts/build/report_ccache.sh
bash "$setup"
if grep -q '^CCACHE_LOGFILE=' env; then exit 1; fi
printf 'direct_cache_hit\t7\npreprocessed_cache_hit\t1\ncache_miss\t2\n' > counters
bash "$report"
[[ -f evicted ]]
grep -Fxq 'hit_rate=80.0%' output
grep -Fxq 'direct_rate=70.0%' output

export BUILD_INPUT_DEBUG=true
: > env
: > output
: > counters
bash "$setup"
export CCACHE_LOGFILE=$tmp/ccache.log
grep -Fxq "CCACHE_LOGFILE=$CCACHE_LOGFILE" env
echo debug > "$CCACHE_LOGFILE"
bash "$report"
grep -Fxq 'hit_rate=0.0%' output
grep -Fxq 'direct_rate=0.0%' output
[[ -s OnePlus-13_C16_android15-6.6.118_ccache.log && ! -e .ccache/ccache.log ]]
