#!/usr/bin/env bash
set -euo pipefail
echo "::group::ccache final statistics"

export CCACHE_DIR="${CCACHE_DIR-}"

echo "Clear Temporary cache files..."
ccache -c

echo "Perform ccache eviction!"
# 0.5 days = 12 Hrs. Delete cache unused in 12 hrs. 12 hrs is considered for safety.
# Yes. ccache uses mtime as a store of time due to cross compatibility with different OS.
find "$CCACHE_DIR" -type f -mtime +0.5 -delete
# Remove empty layout subdirectories
find "$CCACHE_DIR" -type d -empty -delete

cp "${CCACHE_LOGFILE-}" "$CCACHE_DIR"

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

STATS="$(ccache -s)"

CACHEABLE=$(echo "$STATS" | awk '/Cacheable calls:/ {
  match($0, /[0-9]+/);
  print substr($0, RSTART, RLENGTH)
}' | head -n1)

HITS=$(echo "$STATS" | awk '/^[[:space:]]*Hits:/ {
  match($0, /[0-9]+/);
  print substr($0, RSTART, RLENGTH)
}' | head -n1)

DIRECT=$(echo "$STATS" | awk '/Direct:/ {
  match($0, /[0-9]+/);
  print substr($0, RSTART, RLENGTH)
}' | head -n1)

if [ "${CACHEABLE:-0}" -gt 0 ]; then
  HIT_RATE=$(awk -v h="${HITS:-0}" -v c="$CACHEABLE" 'BEGIN{printf "%.1f", (h/c)*100}')
  DIRECT_RATE=$(awk -v d="${DIRECT:-0}" -v c="$CACHEABLE" 'BEGIN{printf "%.1f", (d/c)*100}')
else
  HIT_RATE="0.0"
  DIRECT_RATE="0.0"
fi

echo "hit_rate=${HIT_RATE}%" >> "$GITHUB_OUTPUT"
echo "direct_rate=${DIRECT_RATE}%" >> "$GITHUB_OUTPUT"

echo "::endgroup::"
