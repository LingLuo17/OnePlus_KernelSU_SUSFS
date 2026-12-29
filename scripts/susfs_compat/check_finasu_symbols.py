"""Check the kernel patch's external C references against the FinaSU driver."""

import re
import sys
from pathlib import Path

patch_path = Path(sys.argv[1])
ksu_kernel = Path(sys.argv[2])

patch_text = patch_path.read_text(encoding="utf-8", errors="replace")
strip_re = re.compile(
    r'//[^\n]*|/\*[\s\S]*?\*/|"(?:\\.|[^"\\])*"|\'(?:\\.|[^\'\\])*\'',
)
sym_pat = r'(?:_*ksu|my)_[A-Za-z0-9_]+|fake_status(?:_[A-Za-z0-9_]+)?|initialize_fake_status'
sym_re = re.compile(rf'\b(?:{sym_pat})\b')
local_static_re = re.compile(
    rf'(?m)^\s*static\b[^;{{}}()=]*?\b({sym_pat})\b\s*(?:\[|=|;|\()'
)

required = set()
for section in re.split(r'(?=^diff --git )', patch_text, flags=re.M):
    m = re.match(r'^diff --git a/(.+?) b/', section)
    if not m:
        continue
    rel = m.group(1)
    # Host tools/scripts (e.g. scripts/kallsyms.c, scripts/link-vmlinux.sh)
    # are not linked against the kernel or KSU driver.
    if rel.startswith("scripts/"):
        continue
    added = "\n".join(
        line[1:] for line in section.splitlines()
        if line.startswith("+") and not line.startswith("+++")
    )
    cleaned = strip_re.sub(" ", added)
    local_static = set(local_static_re.findall(cleaned))
    for sym in sym_re.findall(cleaned):
        if sym not in local_static:
            required.add(sym)

if not required:
    print("::error::未能从内核侧 SUSFS 补丁提取任何 KSU 符号，请检查补丁格式")
    sys.exit(1)

ksu_code = strip_re.sub(
    " ",
    "\n".join(
        p.read_text(encoding="utf-8", errors="replace")
        for p in (*ksu_kernel.rglob("*.c"), *ksu_kernel.rglob("*.h"))
    ),
)
missing = [s for s in sorted(required) if not re.search(rf'\b{re.escape(s)}\b', ksu_code)]
for sym in missing:
    print(f"::error::FinaSU 内置 SUSFS 实现缺少内核侧补丁引用的符号: {sym}")
if missing:
    sys.exit(1)
print(f"FinaSU built-in SUSFS symbol check passed ({len(required)} symbols)")
