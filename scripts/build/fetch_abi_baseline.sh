#!/usr/bin/env bash
set -eo pipefail
tag=$(gh release list --limit 30 --exclude-drafts --json tagName \
  --jq '[.[] | select(.tagName != "toolchain-cache" and .tagName != "ccache-cache")][0].tagName // empty' || true)
mkdir -p upstream
if [[ -n "$tag" ]] && gh release download "$tag" --pattern abi-symvers.tar.gz --dir upstream; then
  echo "Using ABI baseline from $tag"
else
  echo "Previous ABI baseline unavailable"
fi
