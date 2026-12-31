#!/usr/bin/env python3
"""Small idempotent kernel-source fixes synced from WildKernels upstream."""

import os
import re
import sys
from pathlib import Path

# Insert the native fragments verbatim so later vendor patches see the same context.
COMPAT = Path(__file__).resolve().parents[2] / "kernel" / "compat"


def log(message):
    print(f"[kernel-compat] {message}", flush=True)


def read_version(root):
    makefile = root / "Makefile"
    if not makefile.is_file():
        return None
    text = makefile.read_text(encoding="utf-8", errors="surrogateescape")
    values = {}
    for key in ("VERSION", "PATCHLEVEL", "SUBLEVEL"):
        match = re.search(rf"^{key}\s*=\s*(\d+)", text, re.MULTILINE)
        if not match:
            return None
        values[key] = int(match.group(1))
    return values["VERSION"], values["PATCHLEVEL"], values["SUBLEVEL"]


def restore_zone_mark_hook(root, version):
    """Restore the A15 6.6.118 tracepoint required by the stock zram module."""
    if version != (6, 6, 118) or os.environ.get("OP_ANDROID_VERSION", "android15") != "android15":
        return

    # Validate the whole port before writing. Some vendor trees already contain
    # one or more of the declaration, call and export.
    name = "android_vh_mm_get_zone_mark"
    edits = (
        ("include/trace/hooks/vmscan.h", f"DECLARE_HOOK({name},",
         "#endif /* _TRACE_HOOK_VMSCAN_H */",
         f"DECLARE_HOOK({name},\n"
         "\tTP_PROTO(struct zone *zone, unsigned long *mark),\n"
         "\tTP_ARGS(zone, mark));\n"),
        ("mm/vmscan.c", f"trace_{name}(",
         "if (zone_watermark_ok_safe(zone, order, mark, highest_zoneidx))",
         f"trace_{name}(zone, &mark);\n\n"),
        ("drivers/android/vendor_hooks.c", f"EXPORT_TRACEPOINT_SYMBOL_GPL({name});",
         "EXPORT_TRACEPOINT_SYMBOL_GPL(android_vh_mm_customize_file_is_tiny);",
         f"EXPORT_TRACEPOINT_SYMBOL_GPL({name});\n"),
    )
    pending = {}
    for rel, marker, anchor, insert in edits:
        path = root / rel
        text = path.read_text(encoding="utf-8", errors="surrogateescape")
        if re.search(r"^[ \t]*" + re.escape(marker), text, re.M):
            continue
        matches = list(re.finditer(r"^([ \t]*)" + re.escape(anchor) + r"$", text, re.M))
        if len(matches) != 1:
            raise ValueError(f"{rel}: expected one insertion point for {name}")
        match = matches[0]
        pos = match.start()
        pending[path] = text[:pos] + match[1] + insert + text[pos:]
    for path, text in pending.items():
        path.write_text(text, encoding="utf-8", errors="surrogateescape", newline="\n")
        log(f"restored {name} in {path.name}")


def fix_task_struct_kabi(root, version):
    """Reorder the 6.1.157+ task_struct KABI slots to the CE 5 layout."""
    if version[:2] != (6, 1) or version[2] < 157:
        return

    path = root / "include/linux/sched.h"
    if not path.is_file():
        return
    text = path.read_text(encoding="utf-8", errors="surrogateescape")

    old = (
        "\tANDROID_KABI_USE(1, unsigned int saved_state);\n"
        "#ifdef CONFIG_SLIM_SCHED\n"
        "\tANDROID_KABI_USE(2, unsigned long sched_prop);\n"
        "\tANDROID_KABI_USE(3, struct sched_ext_entity *scx);\n"
        "\tANDROID_KABI_USE(4, struct task_dma_buf_info *dmabuf_info);\n"
        "#else\n"
        "\tANDROID_KABI_USE(2, struct task_dma_buf_info *dmabuf_info);\n"
        "\tANDROID_KABI_RESERVE(3);\n"
        "\tANDROID_KABI_RESERVE(4);\n"
        "#endif\n"
    )
    new = (COMPAT / "task_struct_kabi.h").read_text(encoding="utf-8")

    if new in text:
        log("task_struct KABI alignment already applied")
        return
    if old not in text:
        log("task_struct KABI layout not found; skip")
        return

    path.write_text(text.replace(old, new, 1), encoding="utf-8", errors="surrogateescape")
    log("aligned task_struct KABI slots for 6.1.157+")


def drop_test_task_ux_export(root, version):
    """Vendor modules already export test_task_ux; avoid a duplicate export."""
    if version[:2] != (6, 1) or version[2] < 141:
        return

    path = root / "block/blk-mq.c"
    if not path.is_file():
        return
    text = path.read_text(encoding="utf-8", errors="surrogateescape")
    if "EXPORT_SYMBOL_GPL(test_task_ux);" not in text:
        log("test_task_ux export not present; skip")
        return

    pattern = re.compile(
        r"^[ \t]*EXPORT_SYMBOL_GPL\(test_task_ux\);[ \t]*(?:\n|$)",
        re.MULTILINE,
    )
    new, count = pattern.subn("", text, count=1)
    if count == 0:
        log("test_task_ux export not matched; skip")
        return

    path.write_text(new, encoding="utf-8", errors="surrogateescape")
    log("removed duplicate test_task_ux export")


def fix_mtk_firmware_dotdot(root, version, soc):
    """Allow MTK tfa98xx firmware under odm paths without disabling the guard."""
    if version[:2] != (5, 10) or version[2] < 226:
        return
    if not (soc.startswith("dimensity") or soc.startswith("helio")):
        return

    path = root / "drivers/base/firmware_loader/main.c"
    if not path.is_file():
        return
    text = path.read_text(encoding="utf-8", errors="surrogateescape")
    if "name_contains_dotdot" not in text:
        return
    if "name_is_confined_vendor_firmware" in text:
        log("MTK firmware dotdot exception already applied")
        return

    anchor = "static bool name_contains_dotdot("
    condition = "\tif (name_contains_dotdot(name)) {"
    if text.count(anchor) != 1 or text.count(condition) != 1:
        log("MTK firmware dotdot layout not matched; skip")
        return

    helper = (COMPAT / "mtk_firmware.h").read_text(encoding="utf-8") + "\n"
    replacement = (
        "\tif (name_contains_dotdot(name) &&\n"
        "\t    !name_is_confined_vendor_firmware(name)) {"
    )

    text = text.replace(anchor, helper + anchor, 1)
    text = text.replace(condition, replacement, 1)
    path.write_text(text, encoding="utf-8", errors="surrogateescape")
    log("allowed MTK tfa98xx firmware under odm paths")


def skip_mtk_mkp_module(root, soc):
    """Skip loading MTK mkp.ko cleanly so EL2 Stage-2 does not lock rodata."""
    if not (soc.startswith("dimensity") or soc.startswith("helio")):
        return

    path = root / "kernel/module/main.c"
    if not path.is_file():
        path = root / "kernel/module.c"
    if not path.is_file():
        return

    text = path.read_text(encoding="utf-8", errors="surrogateescape")
    if 'strcmp(info->name, "mkp") == 0' in text:
        log("MTK mkp module skip already applied")
        return

    anchor = (
        "\t/* Figure out module layout, and allocate all the memory. */\n"
        "\tmod = layout_and_allocate(info, flags);\n"
    )
    if text.count(anchor) != 1:
        log("MTK mkp module load_module anchor not matched; skip")
        return

    guard = (
        "\tif (strcmp(info->name, \"mkp\") == 0) {\n"
        "\t\tpr_info(\"Skipping module %s (incompatible with KernelSU)\\n\", info->name);\n"
        "\t\terr = 0;\n"
        "\t\tgoto free_copy;\n"
        "\t}\n\n"
    )

    path.write_text(
        text.replace(anchor, guard + anchor, 1),
        encoding="utf-8",
        errors="surrogateescape",
        newline="\n",
    )
    log("added clean skip for MTK mkp module in load_module()")


def main():
    if len(sys.argv) < 2:
        print("usage: apply_kernel_fixes.py <kernel-root> [soc]", file=sys.stderr)
        return 2

    root = Path(sys.argv[1]).resolve()
    soc = sys.argv[2].lower() if len(sys.argv) > 2 else ""
    version = read_version(root)
    if version is None:
        log("kernel version not found; skip all fixes")
        return 0

    log(f"kernel version: {version[0]}.{version[1]}.{version[2]}, soc: {soc or 'unknown'}")
    restore_zone_mark_hook(root, version)
    fix_task_struct_kabi(root, version)
    drop_test_task_ux_export(root, version)
    fix_mtk_firmware_dotdot(root, version, soc)
    skip_mtk_mkp_module(root, soc)
    return 0


if __name__ == "__main__":
    sys.exit(main())