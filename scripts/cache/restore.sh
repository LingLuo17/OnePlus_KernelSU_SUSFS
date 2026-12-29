#!/usr/bin/env bash
set -eo pipefail
source "$(dirname "${BASH_SOURCE[0]}")/assets.sh"
if [ "${DEBUG}" = "true" ]; then set -x; fi

cd "$GITHUB_WORKSPACE"

# An empty cache_path (e.g. CCACHE_DIR not configured upstream) would make
# the extraction step run `mkdir -p ""` and kill the job only when a cache
# is actually hit. Skip the restore with a loud warning instead.
if [ -z "$CACHE_PATH" ]; then
  echo "::warning title=Cache restore skipped::cache_path input is empty - skipping cache restore and continuing without it"
  exit 0
fi

BASE_URL="https://github.com/${TARGET_REPO}/releases/download/$TAG_NAME"

ARIA2_OPTS=(
  "-x16" "-s16" "-k1M" "-j5" "--file-allocation=none"
  "--header=User-Agent: Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/120.0.0.0 Safari/537.36"
  "--header=Accept: */*"
  "--header=Connection: keep-alive"
)

if [ "${DEBUG}" != "true" ]; then
  ARIA2_OPTS+=("--quiet" "--summary-interval=0" "--console-log-level=error")
fi

load_cache_assets

if [ -z "$ALL_ASSETS" ]; then
  echo "No assets found in bucket '$TAG_NAME'. Skipping search."
else
  echo "Successfully fetched asset list. Has $(echo "$ALL_ASSETS" | wc -l) assets."

  SEARCH_LIST=$(printf "%s\n%s" "${CACHE_KEY}" "${RESTORE_KEYS}" | sed '/^$/d')

  # Recheck the complete set through the API before deleting stale parts.
  cleanup_incomplete_split() {
    local prefix="$1.part" release_id cutoff
    [ -n "${GH_TOKEN:-}" ] || return 0
    cutoff=$(( $(date +%s) - 3600 ))
    release_id=$(gh api "repos/$TARGET_REPO/releases/tags/$TAG_NAME" --jq '.id') || return 0
    gh api "repos/$TARGET_REPO/releases/$release_id/assets" --paginate --slurp |
      jq -r --arg p "$prefix" --argjson cutoff "$cutoff" '
        [ .[][] | select(.name | startswith($p)) ] |
        select(all(.[]; .name != ($p + "aa") and (.created_at | fromdateiso8601) < $cutoff)) |
        .[].id' |
      while read -r id; do
        gh api --method DELETE "repos/$TARGET_REPO/releases/assets/$id" >/dev/null || true
      done || true
  }

  FOUND=false
  while read -r KEY; do
    [ -z "$KEY" ] && continue
    echo "::group:: Searching Prefix: $KEY"

    MATCH=""
    while read -r candidate; do
      if [[ "$candidate" == *.part?? ]]; then
        archive="${candidate%.part??}"
        if ! grep -Fxq "$archive.partaa" <<< "$ALL_ASSETS"; then
          echo "::warning::Ignoring incomplete split cache $archive"
          cleanup_incomplete_split "$archive" || true
          continue
        fi
      fi
      MATCH="$candidate"
      break
    done < <(awk -v prefix="cache-$KEY" 'index($0, prefix) == 1 && /\.(tzst|tar)(\.part[a-z][a-z])?$/ {
      base=$0; sub(/\.part[a-z][a-z]$/, ".partaa", base); print base
    }' <<< "$ALL_ASSETS" | sort -Vru)

    if [ -z "$MATCH" ]; then
        echo "Not found."
        echo "::endgroup::"
        continue
    fi

    BASE_FILENAME=$(echo "$MATCH" | sed -E 's/\.(tzst|tar)(\.part[a-z]{2})?$//')
    EXT=$(echo "$MATCH" | grep -oP '\.(tzst|tar)' | head -n 1)

    [[ "$MATCH" == *".part"* ]] && IS_SPLIT=true || IS_SPLIT=false
    [ "$EXT" = ".tzst" ] && COMPRESSED=true || COMPRESSED=false
    FOUND=true

    echo "✅ Hit! Restoring $BASE_FILENAME$EXT"
    echo "::endgroup::"

    echo "::group:: Downloading Cache"

    download_asset() {
      local filename="$1"
      local url="$2"
      local max_retries=3
      local attempt=1

      while [ $attempt -le $max_retries ]; do
        echo "  Attempt $attempt: Downloading $filename..."

        if timeout 10m aria2c "${ARIA2_OPTS[@]}" --retry-wait=10 --max-tries=10 -o "$filename" "$url"; then
          return 0
        fi

        echo "  ⚠️ Download failed or timed out. Retrying in 5s..."
        sleep 5
        attempt=$((attempt + 1))
      done
      return 1
    }

    if [ "$IS_SPLIT" = "true" ]; then
      for part in {a..z}{a..z}; do
        PART_NAME="$BASE_FILENAME$EXT.part$part"
        if grep -Fxq "$PART_NAME" <<< "$ALL_ASSETS"; then
          if ! download_asset "$PART_NAME" "$BASE_URL/$PART_NAME"; then
            echo "::warning::Failed to download $PART_NAME after multiple retries; skipping this cache entry."
            rm -f "$BASE_FILENAME$EXT".part* 2>/dev/null || true
            FOUND=false
            echo "::endgroup::"
            continue 2
          fi
        else break; fi
      done
    else
      if ! download_asset "$BASE_FILENAME$EXT" "$BASE_URL/$BASE_FILENAME$EXT"; then
        echo "::warning::Failed to download $BASE_FILENAME$EXT after multiple retries; skipping this cache entry."
        rm -f "$BASE_FILENAME$EXT" 2>/dev/null || true
        FOUND=false
        echo "::endgroup::"
        continue
      fi
    fi
    echo "::endgroup::"

    echo "::group:: Extracting Cache"
    # Stage extraction beside the cache. A corrupt archive must not
    # leave partial entries or remove files from an existing cache.
    FINAL_ARCHIVE="$BASE_FILENAME$EXT"
    if [ "$IS_SPLIT" = "true" ]; then
      parts=("$FINAL_ARCHIVE".part*)
      if [ ! -f "${parts[0]}" ]; then
        echo "::warning::No cache parts downloaded for $FINAL_ARCHIVE"
        FOUND=false
        echo "::endgroup::"
        continue
      fi
    else
      parts=("$FINAL_ARCHIVE")
    fi
    mkdir -p "$(dirname "$CACHE_PATH")"
    stage=$(mktemp -d "$(dirname "$CACHE_PATH")/.cache-restore.XXXXXXXX")
    tar_args=(-x -f - --strip-components=1 -C "$stage")
    if [ "$COMPRESSED" = "true" ]; then
      tar_args+=(-I 'zstd -d -T0')
    fi
    set -o pipefail
    if ! cat "${parts[@]}" | tar "${tar_args[@]}" 2>"$stage.log"; then
      echo "::warning::Cache extraction failed. Trying the next cache key."
      tail -n 20 "$stage.log" || true
      rm -rf -- "$stage"
      rm -f -- "$stage.log" "${parts[@]}"
      FOUND=false
      echo "::endgroup::"
      continue
    fi
    rm -f -- "$stage.log" "${parts[@]}"
    # The runner creates an empty ccache directory. Rename the staged
    # tree in place instead of copying several gigabytes a second time.
    if ! mv -T -- "$stage" "$CACHE_PATH" 2>/dev/null; then
      cp -a "$stage/." "$CACHE_PATH/"
      rm -rf -- "$stage"
    fi
    echo "✅ Restore complete."
    echo "::endgroup::"
    break
  done <<< "$SEARCH_LIST"

  if [ "$FOUND" = "false" ]; then
      echo "⚠️ No cache matches found. Proceeding with fresh run."
  fi
fi
