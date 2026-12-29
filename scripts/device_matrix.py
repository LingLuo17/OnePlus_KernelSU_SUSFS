"""Select and validate OnePlus device configs before starting runner jobs."""

import json
import os
import re
import sys
from pathlib import Path

from device_schema import BOOL_FIELDS, SCHEMA

ROOT = Path(__file__).resolve().parents[1]
OS_GROUPS = ("c15", "c16", "c17")
NETWORK_FLAGS = ("bbr", "bbr3", "ttl", "ip_set")
PATTERNS = {
    "model": r"OP[A-Za-z0-9_.-]+",
    "soc": r"[A-Za-z0-9_-]+",
    "branch": r"[A-Za-z0-9._/-]+",
    "manifest": r"(?:https://[^\s]+\.xml(?:\?\S*)?|[^\s:/\\]+\.xml)",
    "android_version": r"android[0-9]+",
    "kernel_version": r"[0-9]+\.[0-9]+",
    "os_version": r"C1[567]",
    "lto": r"none|thin|full",
    "model_display": r"OnePlus-[A-Za-z0-9_.-]+",
}


def validate(device):
    missing = SCHEMA.keys() - device.keys()
    if missing:
        raise ValueError(f"Missing device fields: {sorted(missing)}")
    for key in BOOL_FIELDS | ({"network_enhancement"} & device.keys()):
        if not isinstance(device[key], bool):
            raise ValueError(f"{key} must be a boolean")
    for key, pattern in PATTERNS.items():
        if not re.fullmatch(pattern, device.get(key, "")):
            raise ValueError(f"Invalid {key}: {device.get(key)!r}")
    for key, value in device.items():
        if not re.fullmatch(r"[a-z][a-z0-9_]*", key) or not isinstance(value, (str, bool)):
            raise ValueError(f"Invalid device field: {key}")
        if isinstance(value, str) and any(c in value for c in "\r\n\0"):
            raise ValueError(f"Multiline device field: {key}")


def load_devices(root=ROOT):
    devices = []
    seen = set()
    for path in sorted((root / "configs").glob("*/*.json")):
        device = json.loads(path.read_text(encoding="utf-8"))
        device["model_display"] = path.stem
        validate(device)
        os_version = device["os_version"]
        key = (device["model"], os_version)
        if path.parent.name != os_version.lower() or key in seen:
            raise ValueError(f"Wrong directory or duplicate device: {path}")
        seen.add(key)
        device["os_display"] = "ColorOS" + os_version[1:]
        devices.append(device)
    return sorted(devices, key=lambda d: (-int(d["os_version"][1:]), d["model"]))


def canaries(devices, path):
    index = {(d["model"], d["os_version"]): d for d in devices}
    versions = {d["android_version"] + "-" + d["model"].split("-")[-1] for d in devices}
    selected = {}
    for line in path.read_text(encoding="utf-8").splitlines():
        if not line.strip() or line.lstrip().startswith("#"):
            continue
        version, model, os_version = line.split()
        device = index.get((model, os_version))
        if not device or version != device["android_version"] + "-" + model.split("-")[-1]:
            raise ValueError(f"Unknown canary: {line}")
        if version in selected:
            raise ValueError(f"Duplicate canary: {version}")
        selected[version] = device
    if versions - selected.keys():
        raise ValueError(f"Missing canaries: {sorted(versions - selected.keys())}")
    keys = {(d["model"], d["os_version"]) for d in selected.values()}
    return [d for d in devices if (d["model"], d["os_version"]) in keys]


def select(devices, inputs, root=ROOT):
    scope = inputs.get("op_model")
    if scope is None:
        choices = [(group, inputs.get("op_model_" + group)) for group in OS_GROUPS]
        selected = [(g, name) for g, name in choices if name and not name.startswith("不构建")]
        if len(selected) != 1:
            raise ValueError("请在 ColorOS15、ColorOS16 或 ColorOS17 中选择一个设备")
        group, name = selected[0]
        return [d for d in devices if d["os_version"].lower() == group and d["model_display"] == name]
    if scope == "CANARY":
        if inputs.get("release_type") != "Actions":
            raise ValueError("CANARY only supports Actions")
        return canaries(devices, root / ".github/canary-models.txt")
    if re.fullmatch(r"(?:ColorOS|C)1[567](?:\+1[567])*", scope):
        versions = {"C" + n for n in re.findall(r"\d+", scope)}
        return [d for d in devices if d["os_version"] in versions]
    return [d for d in devices if d["android_version"] + "-" + d["kernel_version"] == scope]


def configure(device, inputs):
    containers = inputs.get("enable_droidspaces_ntsync", False)
    network = inputs.get("enable_network_enhancement", False)
    result = dict(device, ds=containers, ntsync=containers, network_enhancement=network)
    result["bbg"] = inputs.get("enable_bbg", False) and device["bbg"]
    for key in NETWORK_FLAGS:
        result[key] = network and device[key]
    validate(result)
    return result


def compact(data):
    return json.dumps(data, separators=(",", ":"))


def generate(inputs, output):
    selected = select(load_devices(), inputs)
    if not selected:
        raise ValueError("No device matched the requested scope")
    devices = [configure(d, inputs) for d in selected]
    print(f"Selected {len(devices)} device configurations")
    payload = compact(devices)
    Path("matrix.json").write_text(payload + "\n", encoding="utf-8")
    if "op_model" in inputs:
        print('matrix={"include":' + payload + '}', file=output)
    else:
        device, = devices
        print("device=" + compact(device), file=output)
        print(f'model_display={device["model_display"]}-{device["os_display"]}', file=output)


def export_device(device, output):
    # The two workflows always supply the display name from the config filename.
    # Keep supporting callers that pass the original JSON without matrix fields.
    if "model_display" not in device:
        matches = [d for d in load_devices() if (d["model"], d["os_version"]) ==
                   (device["model"], device["os_version"])]
        if not matches:
            raise ValueError("Unknown device. Provide model_display for external configs")
        device["model_display"] = matches[0]["model_display"]
    validate(device)
    for key, value in device.items():
        print(f"OP_{key.upper()}={compact(value) if isinstance(value, bool) else value}", file=output)


if __name__ == "__main__":
    try:
        if sys.argv[1:] == ["export"]:
            with open(os.environ["GITHUB_ENV"], "a", encoding="utf-8") as output:
                export_device(json.loads(os.environ["DEVICE_JSON"]), output)
        else:
            with open(os.environ["GITHUB_OUTPUT"], "a", encoding="utf-8") as output:
                generate(json.loads(os.environ["BUILD_INPUTS"]), output)
    except (OSError, KeyError, TypeError, ValueError) as exc:
        sys.exit(f"::error::{exc}")
