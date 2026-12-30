#!/usr/bin/env bash
set -euo pipefail
mapfile -t assets < release-assets.txt
flags=()
if [[ "$RELEASE_TYPE" == Pre-Release ]]; then flags+=(--prerelease); fi

# A fast-forward during the build is fine. Rewritten history requires a fresh build.
repo="repos/$GITHUB_REPOSITORY"
if [[ "$(git rev-parse HEAD)" != "$GITHUB_SHA" ]]; then
  echo "::error::Release checkout does not match the build at $GITHUB_SHA"
  exit 1
fi
if [[ $GITHUB_REF == refs/heads/* ]]; then
  head=$(gh api "$repo/git/ref/${GITHUB_REF#refs/}" --jq '.object.sha')
  if [[ $head != "$GITHUB_SHA" ]]; then
    status=$(gh api "$repo/compare/$GITHUB_SHA...$head?per_page=1" --jq '.status')
    if [[ $status != ahead ]]; then
      echo "::error::$GITHUB_SHA is no longer on $GITHUB_REF. Rebuild before publishing."
      exit 1
    fi
  fi
fi

# Choose the next revision after all release assets have passed validation.
tag=$(gh api --paginate "$repo/tags?per_page=100" --jq '.[].name' |
  awk -v prefix="${SUSFS_BASE_VERSION:?}-r" '
    index($0, prefix) == 1 {
      n = substr($0, length(prefix) + 1)
      if (n ~ /^[0-9]+$/ && n + 0 > max) max = n + 0
    }
    END { print prefix (max + 1) }
  ')
if gh release view "$tag" >/dev/null 2>&1; then
  echo "::error::Release $tag already exists. Rerun the release job for a fresh tag."
  exit 1
fi

# Create, never update. If another run won the same tag, stop before uploading.
echo "Tagging $GITHUB_SHA as $tag"
gh api --method POST "$repo/git/refs" --silent -f "ref=refs/tags/$tag" -f "sha=$GITHUB_SHA"
gh release create "$tag" --verify-tag --title "$RELEASE_NAME" --target "$GITHUB_SHA" \
  --notes-file release_notes.md "${flags[@]}" "${assets[@]}"
echo "NEW_TAG=$tag" >> "$GITHUB_ENV"
