#!/usr/bin/env bash
set -eo pipefail
# 汇总产物上传成功后删除中间产物，避免重复占用空间
if ! ARTIFACT_IDS=$(gh api --paginate \
  -H "Accept: application/vnd.github+json" \
  "/repos/$GITHUB_REPOSITORY/actions/runs/$GITHUB_RUN_ID/artifacts?per_page=100" \
  --jq '.artifacts[] | select(.name | endswith("-Build-Logs")) | .id'); then
  echo "::warning::获取独立构建日志列表失败，跳过清理"
  exit 0
fi

while IFS= read -r artifact_id; do
  [ -n "$artifact_id" ] || continue
  if gh api --method DELETE \
    -H "Accept: application/vnd.github+json" \
    "/repos/$GITHUB_REPOSITORY/actions/artifacts/$artifact_id" > /dev/null; then
    echo "已删除中间日志产物: $artifact_id"
  else
    echo "::warning::删除中间日志产物 $artifact_id 失败"
  fi
done <<< "$ARTIFACT_IDS"
