"""Resolve the project URLs and cache names used by source sync and mirroring."""

import argparse
import os
import posixpath
import re
import subprocess
import xml.etree.ElementTree as ET
from pathlib import Path
from urllib.parse import urlsplit

from device_matrix import ROOT, compact, load_devices

TOOLCHAINS = {
    "clang/host/linux-x86": "clang",
    "prebuilts/rust": "rust",
    "prebuilts/clang-tools": "clang-tools",
    "prebuilts/build-tools": "build-tools",
    "AnyKernel3": "AnyKernel3",
}


def load_manifest(branch, manifest, os_version):
    if not manifest.startswith("https://"):
        if branch.startswith("wild/"):
            return (ROOT / "manifests" / os_version.lower() / manifest).read_bytes()
        manifest = f"https://raw.githubusercontent.com/OnePlusOSS/kernel_manifest/refs/heads/{branch}/{manifest}"
    return subprocess.check_output([
        "curl", "-fsSL", "--proto", "=https", "--retry", "3", "--connect-timeout", "30",
        "--max-time", "120", manifest,
    ])


def archive_url(remote, name, revision, subdir, mirror):
    host = urlsplit(remote).hostname
    base = f"{remote}/{name}"
    if host == "github.com":
        return f"{base}/archive/{revision}.tar.gz", True
    if host and host.endswith(".googlesource.com"):
        ref = f"{revision}/{subdir}" if subdir else revision
        return f"{base}/+archive/{ref}.tar.gz", False
    if host == "git.codelinaro.org" and not mirror:
        return f"{base}/-/archive/{revision}/{name.rsplit('/', 1)[-1]}-{revision}.tar.gz", True
    if host in ("git.codelinaro.org", "gitlab.com"):
        return f"{base}/-/archive/{revision}.tar.gz", True
    raise ValueError(f"Unsupported archive provider for {name}: {remote}")


def projects(xml, *, mirror=False):
    root = ET.fromstring(xml)
    remotes = {r.attrib["name"]: r.attrib["fetch"].rstrip("/") for r in root.findall("remote")}
    default = root.find("default")
    defaults = default.attrib if default is not None else {}
    for project in root.findall("project"):
        name = project.attrib["name"]
        remote = remotes.get(project.get("remote", defaults.get("remote")))
        rev = project.get("revision", defaults.get("revision"))
        if not remote or not rev:
            raise ValueError(f"Missing remote or revision for {name}")
        subdir = project.get("archive-subdir")
        url, strip = archive_url(remote, name, rev, subdir, mirror)
        label = next((v for k, v in TOOLCHAINS.items() if k in name), None)
        cache_rev = f"{rev}-{subdir}" if subdir else rev
        filename = f"{label}-{cache_rev}.tar.gz" if label else None
        if filename and not re.fullmatch(r"[\w.+-]+", filename):
            raise ValueError(f"Invalid cache filename for {name}: {filename}")
        yield dict(name=name, rev=rev, type_label=label, url=url, cache_file=filename,
                   path=project.get("path", name), strip=strip,
                   links=[c for c in project if c.tag in ("linkfile", "copyfile")])


def mirror_matrix(devices):
    archives = {}
    branches = set()
    for device in devices:
        xml = load_manifest(device["branch"], device["manifest"], device["os_version"])
        for entry in projects(xml, mirror=True):
            filename = entry["cache_file"]
            if not filename:
                continue
            item = {k: entry[k] for k in ("name", "rev", "type_label", "url", "cache_file")}
            if archives.setdefault(filename, item) != item:
                raise ValueError(f"Different toolchains share cache key {filename}")
        if device["susfs"]:
            branches.add(f"gki-{device['android_version']}-{device['kernel_version']}")
    for branch in sorted(branches):
        if branch == "gki-android17-6.18":
            url = f"https://github.com/LingLuo17/susfs4ksu/archive/refs/heads/{branch}.tar.gz"
        else:
            url = f"https://gitlab.com/simonpunk/susfs4ksu/-/archive/{branch}/susfs4ksu-{branch}.tar.gz"
        filename = f"susfs-{branch}.tar.gz"
        archives[filename] = dict(name=f"susfs4ksu-{branch}", rev=branch, type_label="susfs",
                                  url=url, cache_file=filename)
    return {"include": list(archives.values())}


def write_plan(xml, folder):
    """Write NUL-separated arguments for xargs and the link installation loop."""
    entries = list(projects(xml))
    if not entries:
        raise ValueError("No projects in manifest.xml")
    with (folder / "projects").open("wb") as jobs, (folder / "links").open("wb") as links:
        for entry in entries:
            for value in (entry["name"], entry["path"], entry["url"], entry["cache_file"] or "",
                          "strip" if entry["strip"] else "keep"):
                jobs.write(value.encode() + b"\0")
            for link in entry["links"]:
                src = posixpath.normpath(posixpath.join(entry["path"], link.attrib["src"]))
                dest = link.attrib["dest"]
                if link.tag == "linkfile":
                    # Keep the logical target even when the source is itself a symlink.
                    src = posixpath.relpath(src, posixpath.dirname(dest) or ".")
                for value in (link.tag, src, dest):
                    links.write(value.encode() + b"\0")


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--plan", type=Path, help="Prepare one device for source sync")
    args = parser.parse_args()
    if args.plan:
        xml = load_manifest(os.environ["OP_BRANCH"], os.environ["OP_MANIFEST"], os.environ["OP_OS_VERSION"])
        write_plan(xml, args.plan)
        Path("manifest.xml").write_bytes(xml)
        return
    matrix = mirror_matrix(load_devices())
    print(f"Found {len(matrix['include'])} unique mirror archives")
    with Path(os.environ["GITHUB_OUTPUT"]).open("a", encoding="utf-8") as output:
        print("matrix=" + compact(matrix), file=output)


if __name__ == "__main__":
    main()
