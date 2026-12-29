"""Shared schema for generated device files and both CI entry points."""

# Field schema: ONE entry per config JSON key, in emission order.
# To add a new feature flag: add ONE line here (position = JSON key order,
# type "bool" for boolean flags) + its default value in devices.yml. Done.
#   identity=True  -> per-device field, not layered from defaults
#   type="bool"    -> coerced to a real boolean in generated JSON
#   type="blacklist" -> special: resolved from blacklist_profiles (see render_config)
SCHEMA = {
    "model": {"identity": True},
    "soc": {"identity": True},
    "branch": {"identity": True},
    "manifest": {"identity": True},
    "android_version": {"identity": True},
    "kernel_version": {"identity": True},
    "os_version": {"identity": True},
    "lto": {},
    "zyc_compiler": {},
    "c_compiler": {},
    "rust_compiler": {},
    "bindgen": {},
    "rust_build": {"type": "bool"},
    "disk_cleanup": {"type": "bool"},
    "hmbird": {"type": "bool"},
    "susfs": {"type": "bool"},
    "opt": {"type": "bool"},
    "ds": {"type": "bool"},
    "bbg": {"type": "bool"},
    "bbr": {"type": "bool"},
    "bbr3": {"type": "bool"},
    "ttl": {"type": "bool"},
    "ip_set": {"type": "bool"},
    "unicode": {"type": "bool"},
    "ntsync": {"type": "bool"},
    "sdp900ma": {"type": "bool"},
    "usbadb_gate": {"type": "bool"},
    "adios": {"type": "bool"},
    "blacklist_modules": {"type": "blacklist"},
}
CONFIG_ORDER = list(SCHEMA)
IDENTITY_FIELDS = [n for n, sp in SCHEMA.items() if sp.get("identity")]
CONFIGURED_FIELDS = [n for n, sp in SCHEMA.items()
                     if not sp.get("identity") and sp.get("type") != "blacklist"]
BOOL_FIELDS = {n for n, sp in SCHEMA.items() if sp.get("type") == "bool"}
