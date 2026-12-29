import json, os, subprocess, sys
from collections import defaultdict
from datetime import datetime, timedelta, timezone

runs = json.load(open(sys.argv[1]))
dry = os.environ.get("DRY_RUN", "true").strip().lower() != "false"
wf_filter = os.environ.get("RUNS_WORKFLOW_FILTER", "ALL").strip() or "ALL"
try:
    keep = max(0, int(float(os.environ.get("KEEP_RECENT_RUNS", "3") or "3")))
except ValueError:
    keep = 3
try:
    days_keep = float(os.environ.get("DAYS_TO_KEEP", "7") or "7")
except ValueError:
    days_keep = 7.0
repo = os.environ.get("TARGET_REPO", "")
now = datetime.now(timezone.utc)
cutoff = now - timedelta(days=days_keep)

def parse_ts(s):
    try:
        return datetime.fromisoformat(str(s).replace("Z", "+00:00"))
    except Exception:
        return now  # unparseable -> treat as fresh, never delete

groups = defaultdict(list)
for r in runs:
    groups[r.get("workflowName", "")].append(r)

candidates = []
for wf, items in groups.items():
    ordered = sorted(items, key=lambda x: x.get("createdAt", ""), reverse=True)
    for idx, r in enumerate(ordered):
        if idx < keep:
            continue
        if r.get("status") != "completed":
            continue
        if parse_ts(r.get("createdAt")) < cutoff:
            candidates.append(r)

candidates.sort(key=lambda x: x.get("createdAt", ""))
print(f"Workflow runs: {len(runs)} total across {len(groups)} workflows, filter={wf_filter}")
print(f"Mode: {'DRY-RUN' if dry else 'APPLY'}, keep_recent_runs={keep}, older than {days_keep:g} days")
for r in candidates:
    age_d = (now - parse_ts(r.get("createdAt"))).total_seconds() / 86400
    print(f"  {'WOULD DELETE' if dry else 'DELETE'}: run {r.get('databaseId')} "
          f"[{r.get('workflowName')}] created={r.get('createdAt')} age={age_d:.1f}d conclusion={r.get('conclusion')}")
print(f"Candidates: {len(candidates)} runs")

summary_path = os.environ.get("GITHUB_STEP_SUMMARY")
if summary_path:
    with open(summary_path, "a") as f:
        f.write(f"\n### Workflow run cleanup ({'dry-run' if dry else 'applied'})\n\n")
        f.write(f"- Runs scanned: {len(runs)} across {len(groups)} workflows\n")
        f.write(f"- Candidates (keep {keep} newest/workflow, age > {days_keep:g}d): {len(candidates)}\n")

if dry:
    print("Dry-run: nothing deleted. Re-dispatch with dry_run=false to apply.")
    sys.exit(0)

failures = 0
for r in candidates:
    run_id = str(r.get("databaseId"))
    res = subprocess.run(["gh", "run", "delete", run_id, "--repo", repo],
                         capture_output=True, text=True)
    if res.returncode != 0:
        failures += 1
        print(f"::warning::Failed to delete run {run_id}: {res.stderr.strip()[:200]}")
print(f"Deleted {len(candidates) - failures}/{len(candidates)} runs, failures={failures}")
