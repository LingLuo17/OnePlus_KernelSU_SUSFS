#!/usr/bin/env bash
set -e
gh label create "notification" --color "BFD4F2" --repo ${GITHUB_REPOSITORY} --force || true
DATE_TITLE="Kernel Updates - $(date +'%Y-%m-%d')"
ISSUE_NUMBER=$(gh issue list --repo ${GITHUB_REPOSITORY} --label "notification" --state "open" --search "$DATE_TITLE" --json number --jq '.[0].number // empty')
RUN_URL="${GITHUB_SERVER_URL}/${GITHUB_REPOSITORY}/actions/runs/${GITHUB_RUN_ID}"

if [[ "${GITHUB_REPOSITORY_OWNER}" != "WildKernels" ]]; then
  TARGET="@${GITHUB_REPOSITORY_OWNER}"
else
  TARGET="@${GITHUB_REPOSITORY_OWNER}/oneplus-kernel-devs"
fi

if [ -z "$ISSUE_NUMBER" ]; then
  BODY=$(printf "Hi $TARGET,\n\nTracker for today.\n\n%s\n\n---\n🔗 [View Action Summary]($RUN_URL)" "$CHANGE_LOG")
  gh issue create --repo ${GITHUB_REPOSITORY} --title "$DATE_TITLE" --body "$BODY" --label "notification"
else
  BODY=$(printf "### 🔄 New Activity Detected ($(date -u +'%H:%M') UTC)\n\n%s\n\n---\n🔗 [View Action Summary]($RUN_URL)" "$CHANGE_LOG")
  gh issue comment $ISSUE_NUMBER --repo ${GITHUB_REPOSITORY} --body "$BODY"
fi
