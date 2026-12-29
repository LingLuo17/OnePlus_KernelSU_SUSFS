#!/usr/bin/env bash
# Release asset names are shared by the restore and save steps.
load_cache_assets() {
  local url="https://github.com/$TARGET_REPO/releases/expanded_assets/$TAG_NAME"
  local page status
  ALL_ASSETS=''
  page=$(mktemp)
  echo "::group::Fetching cache assets"
  if status=$(curl -sL --connect-timeout 30 --max-time 120 -A "Mozilla/5.0" -w "%{http_code}" "$url" -o "$page") && [[ "$status" == 200 ]]; then
    ALL_ASSETS=$(grep -oP "download/$TAG_NAME/\K[^\"' ]+" "$page" | sort -u || true)
  else
    echo "Unable to list assets for $TAG_NAME (HTTP $status)"
  fi
  rm -f -- "$page"
  echo "::endgroup::"
}
