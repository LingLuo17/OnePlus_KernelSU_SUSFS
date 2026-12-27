#!/usr/bin/env bash
# Prepare a single set of patch sources for every device in a batch.
set -euo pipefail

fetch() {
  curl -fsSL --proto '=https' --connect-timeout 30 --max-time 600 \
    --retry 4 --retry-all-errors --retry-delay 5 "$1" -o "$2" && test -s "$2"
}

snapshot() {
  local url="$1" sha="$2" destination="$3" cached_url="${4:-}" actual=""
  [[ "$sha" =~ ^[0-9a-f]{40}$ ]] || { echo "::error::Invalid commit for $destination"; exit 1; }
  if [[ -n "$cached_url" ]] &&
     curl -fsSL --proto '=https' --connect-timeout 10 --max-time 60 --retry 2 \
       "$cached_url" -o source.tar.gz && gzip -t source.tar.gz; then
    actual=$(git get-tar-commit-id < <(gzip -dc source.tar.gz) 2>/dev/null || true)
  fi
  if [[ "$actual" != "$sha" ]]; then
    fetch "$url" source.tar.gz
  fi
  mkdir -p "$destination"
  tar -xzf source.tar.gz --strip-components=1 --no-same-owner -C "$destination"
  printf '%s\n' "$sha" > "$destination/.wild-upstream-sha"
  rm -f source.tar.gz
  echo "Prepared $destination at $sha"
}

refs=$(jq -r 'to_entries[] | select(.value != "unknown") | "\(.key) \(.value)"' <<< "${SUSFS_REFS:?}")
snapshot "https://github.com/WildKernels/kernel_patches/archive/$KERNEL_PATCHES_SHA.tar.gz" \
  "$KERNEL_PATCHES_SHA" upstream/kernel_patches

# Use immutable source URLs when a moving mirror is missing or behind the matrix.
while read -r key sha; do
  [[ -n "$key" ]] || continue
  if [[ "$key" == android17-6.18 ]]; then
    url="https://github.com/LingLuo17/susfs4ksu/archive/$sha.tar.gz"
  else
    url="https://gitlab.com/api/v4/projects/simonpunk%2Fsusfs4ksu/repository/archive.tar.gz?sha=$sha"
  fi
  snapshot "$url" "$sha" "upstream/$key" \
    "https://github.com/$GITHUB_REPOSITORY/releases/download/toolchain-cache/susfs-gki-$key.tar.gz"
  test -s "upstream/$key/kernel_patches/50_add_susfs_in_gki-$key.patch"
done <<< "$refs"

# Only BakaSU uses a remote kernel setup script in this fork.
if [[ "$KSU_VARIANT" == BakaSU ]]; then
  fetch https://raw.githubusercontent.com/Baka-SU/BakaSU/main/kernel/setup.sh upstream/bakasu-setup.sh
  grep -q '^#!' upstream/bakasu-setup.sh
fi
if [[ "$ENABLE_BBG" == true ]]; then
  if ! fetch https://github.com/vc-teahouse/Baseband-guard/raw/main/setup.sh upstream/bbg-setup.sh ||
     ! grep -q '^#!' upstream/bbg-setup.sh; then
    rm -f upstream/bbg-setup.sh
    echo "::warning::BBG prefetch failed. Device jobs will retry."
  fi
fi
tar -czf upstream-sources.tar.gz upstream
