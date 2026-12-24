#!/usr/bin/env python3
"""Keep inherited Android seccomp filters during KernelSU app startup."""

import re
import sys
from pathlib import Path


HANDLER = re.compile(
    r"^static int (handle_zygote(?:_next)?_setresuid)\(uid_t ruid(, bool isNext)?\)\s*\{.*?^}",
    re.MULTILINE | re.DOTALL,
)
MANAGER = "if (likely(ksu_is_manager_appid_valid()) && unlikely(is_uid_manager(ruid))) {"
ALLOWED_APP = "if (ksu_is_allow_uid_for_current(ruid)) {"
DISABLE = re.compile(r"^[ \t]*disable_seccomp\(\);[ \t]*\n", re.MULTILINE)
OLD_COMMENT = re.compile(r"^[ \t]*// (?:- )?Disable seccomp restriction for .*\n(?=[ \t]*\Z)", re.MULTILINE)


def preserve_branch(handler: str, guard: str) -> str:
    if handler.count(guard) != 1:
        raise ValueError(f"expected one {guard}")
    before, _, rest = handler.partition(guard)
    branch, end, after = rest.partition("}")
    branch = DISABLE.sub("", branch, count=1)
    if not end or "disable_seccomp" in branch or not branch.rstrip().endswith("return 0;"):
        raise ValueError(f"unexpected seccomp handling in {guard}")
    # The manager communicates through this fd with the original filter intact.
    if guard == MANAGER and not re.search(r"ksu_install_fd\(\);\s+return 0;\s*$", branch):
        raise ValueError("manager fd installation changed")
    return OLD_COMMENT.sub("", before) + guard + branch + end + after


def preserve_sukisu_cred(source: str) -> str:
    # The credential hook shares one exit for the manager and allowed apps.
    if "kill_seccomp" in source:
        label = "kill_seccomp:\n\tdisable_seccomp();\n\tset_thread_flag(TIF_KSU_MANAGED);"
        if source.count(label) != 1 or source.count("goto kill_seccomp;") != 1:
            raise ValueError("unexpected SukiSU credential hook")
        source = source.replace(label, "mark_managed:\n\tset_thread_flag(TIF_KSU_MANAGED);")
        source = source.replace("goto kill_seccomp;", "goto mark_managed;")
        source = source.replace(
            "\t// we dont have those new fancy things upstream has\n"
            "\t// lets just do the original thing where we disable seccomp\n", ""
        )
    if DISABLE.search(source):
        raise ValueError("unexpected SukiSU disable_seccomp call")
    return source


def preserve_seccomp(source: str, variant: str) -> str:
    sukisu = variant == "SukiSU-Nova"
    if sukisu and "ksu_seccomp_allow_cache" in source and not DISABLE.search(source):
        return source

    # Next v3.4.2 shares one handler between Zygote and Zygote Next.
    handlers = [(m[1], bool(m[2])) for m in HANDLER.finditer(source)]
    if handlers not in (
        [("handle_zygote_setresuid", True)],
        [("handle_zygote_setresuid", False), ("handle_zygote_next_setresuid", False)],
    ):
        raise ValueError("unrecognized Zygote handlers")

    def patch_handler(match):
        body = preserve_branch(match[0], MANAGER)
        return preserve_branch(body, ALLOWED_APP) if sukisu else body

    source = HANDLER.sub(patch_handler, source)
    return preserve_sukisu_cred(source) if sukisu else source


if __name__ == "__main__":
    variant, filename = sys.argv[1:]
    path = Path(filename)
    original = path.read_text(encoding="utf-8")
    try:
        updated = preserve_seccomp(original, variant)
    except ValueError as error:
        sys.exit(f"::error::{variant} {path.name}: {error}")
    if updated != original:
        path.write_text(updated, encoding="utf-8", newline="\n")
    scope = "manager and allowed apps" if variant == "SukiSU-Nova" else "manager"
    print(f"{variant}: preserving inherited seccomp filters for the {scope}")
