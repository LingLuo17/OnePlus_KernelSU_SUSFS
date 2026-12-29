"""Pick one official phone APK from a release or a CI archive."""

import json
import re
import shutil
import sys
from pathlib import Path
from tempfile import TemporaryDirectory
from zipfile import ZipFile, BadZipFile

APK = re.compile(r"[\w.+-]+_(\d+)(?:-(arm64-v8a|universal))?-release\.apk")
EXCLUDED = re.compile(r"debug|spoofed|wear|armeabi|riscv|x86", re.I)
TEST_TAG = re.compile(r"manager[-_]ci|nightly|latest|ci", re.I)


def choose(names, prefix, abi, *, require_arm64=False):
    candidates = []
    for name in names:
        leaf = name.rsplit("/", 1)[-1]
        match = APK.fullmatch(leaf)
        if not match or not leaf.startswith(prefix) or EXCLUDED.search(name):
            continue
        arch = match[2]
        if require_arm64 and arch != "arm64-v8a":
            continue
        rank = 0 if arch == abi else 1 if arch == "universal" else 2
        candidates.append((rank, name, match[1]))
    if candidates:
        _, name, version = min(candidates)
        return name, version
    return None


def select_release(data, channel, prefix, abi):
    releases = data if isinstance(data, list) else [data]
    releases = sorted(releases, key=lambda r: r.get("published_at") or r.get("created_at") or "", reverse=True)
    for release in releases:
        tag = release.get("tag_name", "")
        if release.get("draft", True) or not re.fullmatch(r"[\w.+-]+", tag):
            continue
        if channel == "latest":
            if tag != "manager-ci":
                continue
        elif release.get("prerelease") or TEST_TAG.fullmatch(tag):
            continue
        assets = {a["name"]: a["browser_download_url"] for a in release.get("assets", [])
                  if a.get("browser_download_url", "").startswith("https://") and "/" not in a["name"]}
        result = choose(assets, prefix, abi)
        if result:
            name, version = result
            sha = re.search(r"^- Commit: `([0-9a-f]{40})`", release.get("body") or "", re.M)
            return tag, name, assets[name], version, sha[1] if sha else ""
    return None


def extract(archive, dest, prefix, abi):
    with ZipFile(archive) as source:
        result = choose(source.namelist(), prefix, abi, require_arm64=abi == "arm64-v8a")
        if not result:
            raise ValueError("No matching phone APK")
        entry, version = result
        target = dest / entry.rsplit("/", 1)[-1]
        with TemporaryDirectory(dir=dest) as tmp:
            candidate = Path(tmp) / target.name
            with source.open(entry) as apk, candidate.open("wb") as output:
                shutil.copyfileobj(apk, output)
            with ZipFile(candidate) as apk:
                if "AndroidManifest.xml" not in apk.namelist() or apk.testzip() is not None:
                    raise ValueError("Invalid manager APK")
            candidate.replace(target)
    return target.name, version


if __name__ == "__main__":
    mode, arg, prefix, abi = sys.argv[1:]
    try:
        if mode == "release":
            selection = select_release(json.load(sys.stdin), arg, prefix, abi)
            if selection:
                print(*selection, sep="\t")
        elif mode == "extract":
            print(*extract(arg, Path(arg).parent, prefix, abi), sep="\t")
        else:
            sys.exit("Invalid manager selection mode")
    except (OSError, KeyError, ValueError, BadZipFile) as exc:
        sys.exit(f"Manager selection failed: {exc}")
