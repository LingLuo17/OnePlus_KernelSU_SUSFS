"""Select expired cache sets. Delete only inspected asset IDs when explicitly enabled."""

import json
import os
import re
import string
import subprocess
import sys
from collections import defaultdict
from datetime import datetime, timedelta, timezone
from itertools import product
from pathlib import Path

PART = re.compile(r"(.+)\.part([a-z]{2})")
MODEL = re.compile(r"^cache-.+?-v3-(OnePlus-.+?)(?:-\d+\.\d+\.\d+)?-C\d\d-android")
TOOLS = ("clang-tools", "clang", "rust", "build-tools", "AnyKernel3", "susfs")
TOOLCHAIN = re.compile(r"(" + "|".join(TOOLS) + r")-(.+)\.tar\.gz")


def matches(bucket, name, scope):
    if bucket == "toolchain-cache":
        match = TOOLCHAIN.fullmatch(name)
        if not match or not scope:
            return False
        if scope in TOOLS:
            return match[1] == scope
        return scope == "ALL" or scope in match[2]
    if bucket != "ccache-cache" or not name.startswith("cache-") or not name.endswith((".tzst", ".tar")):
        return False
    if scope == "ALL":
        return True
    if re.fullmatch(r"C\d\d", scope):
        return f"-{scope}-android" in name
    if scope.startswith("android"):
        return f"-{scope}." in name
    model = MODEL.match(name)
    return bool(model and model[1] == scope)


def created(asset):
    try:
        date = datetime.fromisoformat(asset["created_at"].replace("Z", "+00:00"))
        if date.tzinfo:
            return date
    except (KeyError, ValueError, AttributeError):
        pass
    return datetime.max.replace(tzinfo=timezone.utc)


def select(assets, bucket, mode, scope, cutoff):
    groups = defaultdict(dict)
    for asset in assets:
        name = asset["name"]
        match = PART.fullmatch(name)
        base, suffix = match.groups() if match else (name, "")
        groups[base][suffix] = asset

    candidates = []
    complete = incomplete = fresh = 0
    for base, parts in sorted(groups.items()):
        if not matches(bucket, base, scope):
            continue
        expected = product(string.ascii_lowercase, repeat=2)
        if "" in parts or all(s == "".join(next(expected)) for s in sorted(parts)):
            complete += 1
            if mode != "all":
                continue
        else:
            incomplete += 1
        if mode not in ("all", "incomplete"):
            continue
        if any(created(asset) >= cutoff for asset in parts.values()):
            fresh += 1
        else:
            candidates.extend(parts.values())
    return candidates, len(groups), complete, incomplete, fresh


def main():
    bucket = os.environ["BUCKET"]
    mode = os.environ.get("MODE", "off")
    scope = os.environ.get("SCOPE", "ALL").strip()
    dry = os.environ.get("DRY_RUN", "true").lower() != "false"
    age = float(os.environ.get("MIN_AGE_HOURS") or "1")
    if age < 0:
        sys.exit("::error::Minimum age must be nonnegative")
    now = datetime.now(timezone.utc)
    assets = json.load(sys.stdin)
    items, total, complete, incomplete, fresh = select(assets, bucket, mode, scope, now - timedelta(hours=age))
    size = sum(int(a.get("size") or 0) for a in items)
    summary = (f"\n### {bucket} prune ({mode}, filter={scope}, {'dry-run' if dry else 'applied'})\n\n"
               f"- Assets scanned: {len(assets)} ({total} sets)\n"
               f"- In-scope complete/incomplete sets: {complete}/{incomplete}\n"
               f"- Deletion candidates: {len(items)} assets ({size / 1e9:.2f} GB)\n"
               f"- Age-kept sets: {fresh}\n")
    print(summary)
    if os.environ.get("GITHUB_STEP_SUMMARY"):
        with Path(os.environ["GITHUB_STEP_SUMMARY"]).open("a", encoding="utf-8") as output:
            output.write(summary)
    for item in items:
        hours = (now - created(item)).total_seconds() / 3600
        print(f"{'WOULD DELETE' if dry else 'DELETE'}: {item['name']} (age {hours:.1f}h)")
    if dry:
        return
    failures = 0
    for item in items:
        url = f"repos/{os.environ['GITHUB_REPOSITORY']}/releases/assets/{item['id']}"
        result = subprocess.run(["gh", "api", "--method", "DELETE", url], capture_output=True, text=True)
        if result.returncode:
            failures += 1
            print(f"::warning::Failed to delete {item['name']}: {result.stderr.strip()[:200]}")
    print(f"Deleted {len(items) - failures}/{len(items)} candidate assets, failures={failures}")


if __name__ == "__main__":
    main()
