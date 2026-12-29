#!/usr/bin/env bash
set -e
# Check if the release already exists
TARGET_REPO="${GITHUB_REPOSITORY}"
TAG_NAME="toolchain-cache"

git config user.name "github-actions[bot]"
git config user.email "41898282+github-actions[bot]@users.noreply.github.com"

if ! git ls-remote --exit-code --tags origin "refs/tags/$TAG_NAME" >/dev/null; then
  echo "Tag not found. Creating backdated tag and release..."

  GIT_COMMITTER_DATE="2015-01-01T12:00:00" git tag -a "$TAG_NAME" -m "Internal Toolchains Cache"
  git push origin "$TAG_NAME"
fi

if ! gh release view "$TAG_NAME" --repo "$TARGET_REPO" >/dev/null 2>&1; then

  echo "Release not found. Creating..."
  gh release create "$TAG_NAME" --title "Toolchains Mirror Cache" --notes "Deduplicated Toolchains for Kernel Build" --repo "$TARGET_REPO"
fi
