#!/usr/bin/env bash
set -euo pipefail
FILTER="${RUNS_WORKFLOW_FILTER:-ALL}"
if [ -z "$FILTER" ] || [ "$FILTER" = "ALL" ]; then
  gh run list --repo "$TARGET_REPO" --limit 1000 \
    --json databaseId,workflowName,createdAt,status,conclusion > runs.json
else
  gh api "repos/$TARGET_REPO/actions/workflows?per_page=100" --paginate \
    | jq -s '[.[].workflows[]]' > workflows.json
  FILTER_LC=$(printf '%s' "$FILTER" | tr '[:upper:]' '[:lower:]')
  WORKFLOW_ID=$(jq -r --arg f "$FILTER" --arg fl "$FILTER_LC" \
    '[.[] | select(.path == $f or (.path | ascii_downcase | contains($fl)) or (.name | ascii_downcase | contains($fl)))] | if length > 1 then error("Ambiguous workflow filter") else .[0].id // empty end' \
    workflows.json)
  if [ -z "$WORKFLOW_ID" ]; then
    echo "::error::Workflow '$FILTER' not found. Use ALL or a workflow file/name, e.g. build-kernel-release.yml"
    exit 1
  fi
  echo "Cleaning runs of workflow id=$WORKFLOW_ID (filter='$FILTER')"
  gh api "repos/$TARGET_REPO/actions/workflows/$WORKFLOW_ID/runs?per_page=100" --paginate \
    | jq -s '[.[].workflow_runs[]] | .[:1000] | map({databaseId: .id, workflowName: .name, createdAt: .created_at, status: .status, conclusion: .conclusion})' \
    > runs.json
fi
python3 "$(dirname "$0")/select_runs.py" runs.json
