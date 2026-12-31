#!/usr/bin/env bash
set -euo pipefail
echo "::group::ccache final statistics"

# Restored entries start one day old. Let ccache evict unused entries
# without deleting metadata or non-cache files from its directory.
ccache -c
ccache --evict-older-than 43200s || echo "Skipping age-based eviction with this ccache version"

if [ "${BUILD_INPUT_DEBUG}" == "true" ]; then
  if [ -f "${CCACHE_LOGFILE-}" ]; then
    echo "Rename ccache log"
    LOG_DIR=$(dirname "${CCACHE_LOGFILE-}")
    NEW_LOG_NAME="${MODEL_FLAT-}_${OP_OS_VERSION-}_${KERNEL_FULL_VER-}_ccache.log"
    mv "${CCACHE_LOGFILE-}" "$LOG_DIR/$NEW_LOG_NAME"
    echo "CCACHE_LOGFILE=$LOG_DIR/$NEW_LOG_NAME" >> $GITHUB_ENV
  else
    echo "⚠ ccache log not found, skipping rename."
  fi
fi

# Read stable counter names instead of localized, version-dependent -s labels.
stats=$(ccache --print-stats 2>/dev/null || true)
awk '
  $1 == "direct_cache_hit"       { direct = $2 }
  $1 == "preprocessed_cache_hit" { preprocessed = $2 }
  $1 == "cache_miss"             { misses = $2 }
  END {
    hits = direct + preprocessed
    total = hits + misses
    printf "hit_rate=%.1f%%\n", total ? 100 * hits / total : 0
    printf "direct_rate=%.1f%%\n", total ? 100 * direct / total : 0
  }
' <<< "$stats" >> "$GITHUB_OUTPUT"

echo "::endgroup::"
