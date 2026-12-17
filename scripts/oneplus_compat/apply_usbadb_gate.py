#!/usr/bin/env python3
"""Apply usbadb_gate driver and wire the KernelSU runtime RC trigger."""

import re
import shutil
import subprocess
import sys
import tempfile
from pathlib import Path

ADDED_RC_LINES = [
    '    "\\n"',
    '    "service usbadb_gate_reader /system/bin/sh -c \\""',
    '    "say() { echo usbadb_gate: $$* > /dev/kmsg 2>/dev/null; }; act() { case $$1 in on) say "',
    '    "adb on; if [ $$(/system/bin/settings get global adb_enabled) = 1 ]; then "',
    '    "/system/bin/settings put global adb_enabled 0; fi; /system/bin/settings put global "',
    '    "adb_enabled 1; /system/bin/start adbd; say adb on done ;; off) say adb off; "',
    '    "if [ $$(/system/bin/settings get global adb_enabled) = 0 ]; then "',
    '    "/system/bin/settings put global adb_enabled 1; fi; /system/bin/stop adbd; "',
    '    "/system/bin/setprop sys.usb.config mtp; /system/bin/setprop sys.usb.state "',
    '    "mtp; /system/bin/settings put global adb_enabled 0; say adb off "',
    '    "done ;; esac; }; sync() { v=$$(sed -n \'s/.*published=on.*/on/p\' "',
    '    "/sys/kernel/usbadb_gate/link 2>/dev/null); [ -n $$v ] || v=$$(sed -n "',
    '    "\'s/.*published=off.*/off/p\' /sys/kernel/usbadb_gate/link 2>/dev/null); say sync verdict "',
    '    "$${v:-unset}; if [ -n $$v ]; then act $$v; fi; }; [ -r /dev/usbadb_gate ] || { say "',
    '    "cannot read /dev/usbadb_gate; exit 0; }; exec 3< /dev/usbadb_gate; say reader started; "',
    '    "sync; while :; do if read -r verdict udc seq <&3; then say verdict $$verdict udc $$udc "',
    '    "seq $$seq; case $$verdict in on|off) act $$verdict ;; *) say unrecognised verdict "',
    '    "$$verdict ;; esac; elif [ ! -e /dev/usbadb_gate ]; then say device gone, exiting; exit "',
    '    "0; elif [ $$SECONDS -ge $$((warn + 10)) ]; then warn=$$SECONDS; say read keeps failing, "',
    '    "check the driver; fi; done\\"\\n"',
    '    "    seclabel u:r:ksu:s0\\n"',
    '    "    user root\\n"',
    '    "    oneshot\\n"',
    '    "    disabled\\n"',
    '    "    stdio_to_kmsg\\n"',
    '    "\\n"',
    '    "on property:sys.boot_completed=1\\n"',
    '    "    setprop sys.usbadb_gate.rc 1\\n"',
    '    "    start usbadb_gate_reader\\n"',
    '    "\\n"',
]

DUMMY_KSUN_RC = (
    "// clang-format off\n"
    "static const char KERNEL_SU_RC[] =\n"
    '    "\\n"\n'
    '    "on property:sys.boot_completed=1\\n"\n'
    '    "    exec u:r:" KERNEL_SU_DOMAIN ":s0 root -- " KSUD_PATH " boot-completed\\n"\n'
    '    "\\n"\n'
    '    "\\n";\n'
    "// clang-format on\n"
)


def run_upstream_apply(kernel_root: Path, patches_root: Path):
    apply_sh = patches_root / "common/usbadb-gate/patches/apply.sh"
    if not apply_sh.is_file():
        raise SystemExit(f"usbadb-gate apply.sh not found: {apply_sh}")

    tmp_ksu = Path(tempfile.mkdtemp(prefix="usbadb_ksu_"))
    try:
        dummy_rc = tmp_ksu / "kernel/runtime/ksud_integration.c"
        dummy_rc.parent.mkdir(parents=True, exist_ok=True)
        dummy_rc.write_text(DUMMY_KSUN_RC, encoding="utf-8")
        result = subprocess.run(["sh", str(apply_sh), str(kernel_root), str(tmp_ksu)])
        if result.returncode != 0:
            raise SystemExit(f"usbadb-gate apply.sh failed with exit code {result.returncode}")
    finally:
        shutil.rmtree(tmp_ksu, ignore_errors=True)

    driver = kernel_root / "drivers/misc/usbadb_gate/usbadb_gate.c"
    if not driver.is_file():
        raise SystemExit("usbadb-gate driver missing after apply.sh")

    makefile = (kernel_root / "drivers/misc/Makefile").read_text(encoding="utf-8", errors="ignore")
    if "usbadb_gate/" not in makefile:
        raise SystemExit("usbadb-gate Makefile entry missing after apply.sh")

    kconfig = (kernel_root / "drivers/misc/Kconfig").read_text(encoding="utf-8", errors="ignore")
    if "usbadb_gate/Kconfig" not in kconfig:
        raise SystemExit("usbadb-gate Kconfig entry missing after apply.sh")

    gadget_core = (kernel_root / "drivers/usb/gadget/udc/core.c").read_text(encoding="utf-8", errors="ignore")
    gadget_hdr = (kernel_root / "include/linux/usb/gadget.h").read_text(encoding="utf-8", errors="ignore")
    if "usb_gadget_register_state_notifier" not in gadget_core or "usb_gadget_register_state_notifier" not in gadget_hdr:
        raise SystemExit("usbadb-gate gadget state notifier patch not applied")


def find_rc_file(ksu_dir: Path, kernel_root: Path):
    candidates = [
        ksu_dir / "kernel/runtime/ksud_integration.c",
        ksu_dir / "runtime/ksud_integration.c",
        kernel_root / "drivers/kernelsu/runtime/ksud_integration.c",
        kernel_root / "drivers/KernelSU/runtime/ksud_integration.c",
        kernel_root / "drivers/kernelsu/ksud_integration.c",
    ]
    for candidate in candidates:
        if candidate.is_file():
            return candidate
    return None


def patch_runtime_rc(path: Path):
    with open(path, "r", encoding="utf-8", errors="surrogateescape", newline="") as f:
        text = f.read()

    if "usbadb_gate" in text:
        print(f"   already applied: {path}")
        return

    decl = re.search(r"KERNEL_SU_RC\s*\[\s*\]\s*=", text)
    if not decl:
        raise SystemExit(f"KERNEL_SU_RC declaration not found in {path}")
    match = re.search(r'(?m)^([ \t]*)"\\n"[ \t]*;', text[decl.end():])
    if not match:
        raise SystemExit(f"KERNEL_SU_RC terminator not found in {path}")

    pos = decl.end() + match.start()
    indent = match.group(1)
    newline = "\r\n" if "\r\n" in text else "\n"
    block = "".join(
        indent + (line[4:] if line.startswith("    ") else line) + newline
        for line in ADDED_RC_LINES
    )

    new_text = text[:pos] + block + text[pos:]
    with open(path, "w", encoding="utf-8", errors="surrogateescape", newline="") as f:
        f.write(new_text)
    print(f"   patched runtime rc: {path}")


def main():
    if len(sys.argv) < 4:
        print("usage: apply_usbadb_gate.py <kernel-root> <ksu-dir> <kernel-patches-dir>", file=sys.stderr)
        return 2

    kernel_root = Path(sys.argv[1]).resolve()
    ksu_dir = Path(sys.argv[2]).resolve()
    patches_root = Path(sys.argv[3]).resolve()

    run_upstream_apply(kernel_root, patches_root)

    rc_file = find_rc_file(ksu_dir, kernel_root)
    if rc_file is None:
        raise SystemExit(f"ksud_integration.c not found under {ksu_dir} or {kernel_root}/drivers/kernelsu")
    patch_runtime_rc(rc_file)
    return 0


if __name__ == "__main__":
    sys.exit(main())
