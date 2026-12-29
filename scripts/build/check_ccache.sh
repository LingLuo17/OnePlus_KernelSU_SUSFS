#!/usr/bin/env bash
echo "::group::Check ccache"
set -euo pipefail

echo "/usr/lib/ccache" >> $GITHUB_PATH

echo "Current ccache configuration:"
ccache -p

if [ -d "$CCACHE_DIR" ] && find "$CCACHE_DIR" -maxdepth 2 -type f -print -quit 2>/dev/null | grep -q .; then
  echo "✅ Restored cache found"
  echo ""
  echo "Pre-build cache statistics:"
  ccache -s | head -n 20

  echo "Updating atime to achieve cache eviction"
  find "$CCACHE_DIR" -type f -exec touch -t "$(date -d "1 day ago" +%Y%m%d%H%M)" {} +
else
  echo "⚠️ No existing cache - building from scratch"
  echo "Cache will be populated for future builds"
fi

ccache -z
rm -f "$CCACHE_DIR/ccache.log"

# Blacklist Risky files from ccache
sed -i "1i // CI_RUN_ID: $GITHUB_RUN_ID" "$COMMON_KERNEL_FOLDER/kernel/configs.c"
sed -i '1i // ccache:disable' "$COMMON_KERNEL_FOLDER/kernel/configs.c"

if head -n 1 "$COMMON_KERNEL_FOLDER/kernel/configs.c" | grep -q "// ccache:disable"; then
    echo "Success: ccache is disabled for this file!"
else
    echo "Error: Modification failed or line is missing."
fi

echo "::endgroup::"
