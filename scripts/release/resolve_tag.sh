#!/usr/bin/env bash
set -euo pipefail
# Only search for tags starting with this SUSFS version
LATEST_MATCHING_TAG=$(gh api --paginate "repos/$REPO_OWNER/$REPO_NAME/tags?per_page=100" \
  --jq '.[] | .name' \
  | awk -v prefix="${SUSFS_BASE_VERSION}-r" '
      index($0, prefix) == 1 {
        n = substr($0, length(prefix) + 1)
        if (n ~ /^[0-9]+$/ && (best == "" || n + 0 > max)) {
          max = n + 0
          best = $0
        }
      }
      END { print best }
    ')

if [ -z "$LATEST_MATCHING_TAG" ]; then
  # No existing release for this version SUSFS → first release
  NEW_TAG="${SUSFS_BASE_VERSION}-r1"
else
  # Only increment the -r* suffix of the latest release for this version
  NEW_TAG=$(echo "$LATEST_MATCHING_TAG" | awk -F'-r' '{printf "%s-r%d", $1, $2+1}')
fi

# If the branch was force-pushed while the build matrix was running,
# github.sha becomes unreachable and tagging it fails GitHub's
# workflow-permission check for GITHUB_TOKEN. Fall back to the branch tip.
TARGET_SHA="${GITHUB_SHA}"
BRANCH_SHA=$(gh api "repos/$REPO_OWNER/$REPO_NAME/git/ref/heads/${GITHUB_REF_NAME}" --jq '.object.sha' 2>/dev/null || true)
if [ -n "$BRANCH_SHA" ] && [ "$BRANCH_SHA" != "$TARGET_SHA" ]; then
  CMP_STATUS=$(gh api "repos/$REPO_OWNER/$REPO_NAME/compare/${TARGET_SHA}...${BRANCH_SHA}" --jq '.status' 2>/dev/null || echo "diverged")
  if [ "$CMP_STATUS" != "ahead" ] && [ "$CMP_STATUS" != "identical" ]; then
    echo "::warning::${TARGET_SHA} is no longer an ancestor of ${GITHUB_REF_NAME} (${CMP_STATUS}); targeting ${BRANCH_SHA} instead"
    TARGET_SHA="$BRANCH_SHA"
  fi
fi

echo "New tag: $NEW_TAG"
echo "Target commit: $TARGET_SHA"
echo "NEW_TAG=${NEW_TAG}" >> "$GITHUB_ENV"
echo "TARGET_SHA=${TARGET_SHA}" >> "$GITHUB_ENV"
