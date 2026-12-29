#!/usr/bin/env bash
set -euo pipefail
source "$(dirname "${BASH_SOURCE[0]}")/assets.sh"
if [ "${DEBUG}" = "true" ]; then set -x; fi
if [[ -n "$WORKING_DIR" ]]; then cd "$WORKING_DIR"; fi
if [[ ! "$LEVEL" =~ ^([0-9]|1[0-9])$ ]]; then
  echo "::error::Compression level must be between 0 and 19"
  exit 1
fi
if [[ -z "$CACHE_PATH" || ! -e "$CACHE_PATH" ]]; then
  echo "Cache path missing, skipping upload."
  exit 0
fi

# Spread concurrent uploads from large matrices
if [ "${STAGGER}" = "true" ]; then
  STAGGER_DELAY=$((RANDOM % 1200))
  echo "Staggering cache upload by $((STAGGER_DELAY / 60))m $((STAGGER_DELAY % 60))s"
  sleep "$STAGGER_DELAY"
fi

# A cache hit requires no Git tag fetch or second checkout.
if ! gh release view "$TAG_NAME" --repo "$TARGET_REPO" --json id >/dev/null 2>&1; then
  if ! git ls-remote --exit-code --tags origin "refs/tags/$TAG_NAME" >/dev/null; then
    GIT_COMMITTER_DATE="2015-01-01T12:00:00" git -c user.name='github-actions[bot]' \
      -c user.email='41898282+github-actions[bot]@users.noreply.github.com' \
      tag -a "$TAG_NAME" -m "General Cache Storage"
    git push origin "refs/tags/$TAG_NAME" || git ls-remote --exit-code --tags origin "refs/tags/$TAG_NAME"
  fi
  gh release create "$TAG_NAME" --verify-tag --title "General Cache" --notes "Automated storage for build assets" --repo "$TARGET_REPO" ||
    gh release view "$TAG_NAME" --repo "$TARGET_REPO" --json id >/dev/null
fi

echo "::group::Archiving $CACHE_PATH"
FILENAME="cache-$CACHE_KEY.tar"
args=(--posix -h)
if [[ "$LEVEL" != 0 ]]; then
  FILENAME="cache-$CACHE_KEY.tzst"
  args+=(-I "zstd -T0 -$LEVEL")
fi
if [[ "${DEBUG}" == true ]]; then args+=(-v); fi
tar "${args[@]}" -cf "$FILENAME" -C "$(dirname "$CACHE_PATH")" -- "$(basename "$CACHE_PATH")"

# Fail fast if tar/zstd above silently failed instead of retrying
# a nonexistent upload for minutes
if [ ! -s "$FILENAME" ]; then
  echo "::error::Archive creation failed: $FILENAME is missing or empty"
  exit 1
fi
FILE_SIZE=$(stat -c%s "$FILENAME")
echo "Archive created: $FILENAME ($FILE_SIZE bytes)"
echo "::endgroup::"

load_cache_assets

echo "::group:: Uploading Assets"
MAX_SIZE=2000000000 # ~1.86GB

upload_with_retry() {
  local file=$1 i
  local max_attempts=3
  local delay=10
  local jitter=$((RANDOM % 31))
  if [ "$jitter" -gt 0 ]; then
    echo "  Jitter sleep ${jitter}s before uploading $file (desync parallel legs)..."
    sleep "$jitter"
  fi
  for ((i=1; i<=max_attempts; i++)); do
    echo "  Attempt $i for $file..."
    if timeout 30m gh release upload "$TAG_NAME" "$file" --clobber --repo "$TARGET_REPO" >upload.log 2>&1; then
      echo "  Successfully uploaded $file"
      rm -f upload.log
      return 0
    fi
    if [ "${DEBUG}" = "true" ]; then
      cat upload.log
    fi
    if [ "$i" -eq "$max_attempts" ]; then
      echo "  Last upload error output:"
      tail -n 5 upload.log
    fi
    if [ "$i" -lt "$max_attempts" ]; then
      echo "  ⚠ Attempt $i failed or timed out. Retrying in ${delay}s..."
      sleep "$delay"
      delay=$((delay * 2))
    fi
  done
  rm -f upload.log
  return 1
}

UPLOAD_OK=true
UPLOADED_ASSETS=()
cleanup_partial_upload() {
  trap - EXIT INT TERM
  for asset in "${UPLOADED_ASSETS[@]}"; do
    echo "::warning::Removing partial upload $asset"
    gh release delete-asset "$TAG_NAME" "$asset" --repo "$TARGET_REPO" -y || true
  done
}

if [ "$FILE_SIZE" -gt "$MAX_SIZE" ]; then
  split -b 1500M -a 2 "$FILENAME" "$FILENAME.part"
  parts=("$FILENAME".part*)
  # Restore treats .partaa as the ready marker. Invalidate an old
  # marker before replacing any parts, then upload the new one last.
  if grep -Fxq "$FILENAME.partaa" <<< "$ALL_ASSETS"; then
    if ! gh release delete-asset "$TAG_NAME" "$FILENAME.partaa" --repo "$TARGET_REPO" -y; then
      echo "::warning::Cannot replace the previous split cache. Skipping save."
      rm -f -- "$FILENAME" "${parts[@]}"
      exit 0
    fi
  fi
  trap cleanup_partial_upload EXIT
  trap 'exit 130' INT
  trap 'exit 143' TERM
  for ((i=${#parts[@]}-1; i>=0; i--)); do
    part="${parts[i]}"
    if ! upload_with_retry "$part"; then
      UPLOAD_OK=false
      break
    fi
    UPLOADED_ASSETS+=("$part")
  done
else
  upload_with_retry "$FILENAME" || UPLOAD_OK=false
fi

if [ "$UPLOAD_OK" = true ]; then
  trap - EXIT INT TERM
  # Remove old single or excess split assets only after success.
  while read -r asset; do
    if [[ "$asset" == "$FILENAME" || "$asset" == "$FILENAME.part"[a-z][a-z] ]]; then
      if [[ "$FILE_SIZE" -gt "$MAX_SIZE" && "$asset" != "$FILENAME" && -f "$asset" ]] ||
         [[ "$FILE_SIZE" -le "$MAX_SIZE" && "$asset" == "$FILENAME" ]]; then
        continue
      fi
      gh release delete-asset "$TAG_NAME" "$asset" --repo "$TARGET_REPO" -y || true
    fi
  done <<< "$ALL_ASSETS"
else
  echo "::warning::Cache upload failed after retries. Continuing without saving."
fi
rm -f -- "$FILENAME" "$FILENAME".part*

if [ "$UPLOAD_OK" = "true" ] && [ "${DELETE_AFTER_UPLOAD}" = "true" ]; then
  rm -rf -- "$CACHE_PATH"
fi

echo "::endgroup::"
