#!/usr/bin/env bash
set -euo pipefail
mapfile -t assets < release-assets.txt
flags=()
if [[ "${RELEASE_TYPE}" == Pre-Release ]]; then flags+=(--prerelease); fi
# Never adopt a tag created by a different run or replace its assets.
if gh release view "$NEW_TAG" >/dev/null 2>&1; then
  echo "::error::Release $NEW_TAG already exists. Rerun the release job for a fresh tag."
  exit 1
fi
gh release create "$NEW_TAG" --title "$RELEASE_NAME" --target "$TARGET_SHA" \
  --notes-file release_notes.md "${flags[@]}" "${assets[@]}"
