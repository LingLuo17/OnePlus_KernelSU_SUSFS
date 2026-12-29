"""Install the boot version check in the downloaded AnyKernel3 script."""

import sys
from pathlib import Path


def patch_installer(script):
    text = script.read_text(encoding="utf-8")
    old = '  dev_ver=$(extract_kernel_version "$BLOCK")\n'
    new = Path(__file__).with_name("check_boot_version.sh").read_text(encoding="utf-8")
    if not new.strip() or not new.endswith("\n"):
        raise ValueError("Invalid AK3 boot check snippet")
    if new in text:
        print("AK3 boot version check already patched")
        return
    if text.count(old) != 1:
        raise ValueError("Expected one AK3 boot version check")
    script.write_text(text.replace(old, new, 1), encoding="utf-8", newline="\n")
    print("Patched AK3 boot version check to read a dumped boot image")


if __name__ == "__main__":
    try:
        patch_installer(Path(sys.argv[1]))
    except ValueError as exc:
        sys.exit(str(exc))
