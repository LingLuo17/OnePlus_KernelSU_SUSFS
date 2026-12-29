"""Apply Next's combined fix when the driver patch already supplied its first hunk."""

import re
import subprocess
import sys
from pathlib import Path


def apply_fix(driver: bytes, fix: bytes) -> None:
    apply = ["git", "apply"]
    if subprocess.run([*apply, "--check"], input=fix, stderr=subprocess.DEVNULL).returncode == 0:
        subprocess.run(apply, input=fix, check=True)
        return

    parts = re.split(rb"(?m)(?=^@@ -)", fix, maxsplit=2)
    if len(parts) != 3 or not parts[0].startswith(b"diff --git ") or b"\ndiff --git " in parts[1]:
        sys.exit("::error::Unrecognized Next patch layout")
    header, first, rest = parts
    file_header = header.partition(b"\n")[0] + b"\n"
    section = driver.partition(file_header)[2].split(b"\ndiff --git ", 1)[0]
    bodies = re.split(rb"(?m)^@@ [^\n]*\n", section)[1:]
    shared = first.partition(b"\n")[2].rstrip(b"\n")
    if not shared or not any(body.rstrip(b"\n") == shared for body in bodies):
        sys.exit("::error::Next correction conflicts with the driver patch")

    check_applied = [*apply, "--reverse", "--check"]
    subprocess.run(check_applied, input=header + first, check=True)
    subprocess.run(apply, input=header + rest, check=True)
    subprocess.run(check_applied, input=fix, check=True)
    print("Verified the shared driver hunk and applied the remaining Next changes")


if __name__ == "__main__":
    try:
        apply_fix(Path(sys.argv[1]).read_bytes(), Path(sys.argv[2]).read_bytes())
    except subprocess.CalledProcessError:
        sys.exit("::error::Could not verify the complete KernelSU-Next patch")
