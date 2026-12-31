"""Run patch checks against small stand-ins for the downloaded sources."""

import os
import shutil
import subprocess
import sys
import tempfile
import unittest
from pathlib import Path

SCRIPTS = Path(__file__).resolve().parents[1] / "scripts"


class PatchTests(unittest.TestCase):
    def setUp(self):
        temp = tempfile.TemporaryDirectory()
        self.addCleanup(temp.cleanup)
        self.root = Path(temp.name)
        self.patch = self.root / "source.patch"

    def test_zone_mark_tracepoint(self):
        files = {
            "include/trace/hooks/vmscan.h": "#endif /* _TRACE_HOOK_VMSCAN_H */\n",
            "mm/vmscan.c": ("\t\tmark = high_wmark_pages(zone);\n"
                            "\t\tif (zone_watermark_ok_safe(zone, order, mark, highest_zoneidx))\n"),
            "drivers/android/vendor_hooks.c": "EXPORT_TRACEPOINT_SYMBOL_GPL(android_vh_mm_customize_file_is_tiny);\n",
        }
        for name, text in files.items():
            path = self.root / name
            path.parent.mkdir(parents=True)
            path.write_text(text, newline="\n")

        def run(sublevel, android="android15"):
            (self.root / "Makefile").write_text(f"VERSION = 6\nPATCHLEVEL = 6\nSUBLEVEL = {sublevel}\n")
            return subprocess.run([sys.executable, SCRIPTS / "oneplus_compat/apply_kernel_fixes.py", self.root],
                                  env=dict(os.environ, OP_ANDROID_VERSION=android), capture_output=True)

        def snapshot():
            return {f: (self.root / f).read_text() for f in files}

        for level, system in [(117, "android15"), (118, "android16")]:
            self.assertEqual(run(level, system).returncode, 0)
            self.assertEqual(snapshot(), files)
        vendor = self.root / "drivers/android/vendor_hooks.c"
        vendor.write_text("/* no anchor */\n")
        before = snapshot()
        self.assertNotEqual(run(118).returncode, 0)
        self.assertEqual(snapshot(), before)
        # Complete an existing partial backport without duplicating its export.
        vendor.write_text("EXPORT_TRACEPOINT_SYMBOL_GPL(android_vh_mm_get_zone_mark);\n")
        self.assertEqual(run(118).returncode, 0)
        result = snapshot()
        self.assertTrue(all(s.count("android_vh_mm_get_zone_mark") == 1 for s in result.values()))
        self.assertIn("trace_android_vh_mm_get_zone_mark(zone, &mark);\n\n\t\tif (", result["mm/vmscan.c"])
        self.assertEqual(run(118).returncode, 0)
        self.assertEqual(snapshot(), result)

    @unittest.skipUnless(shutil.which("bash") and shutil.which("patch"), "requires bash and patch")
    def test_next_unified_port(self):
        # A unified bundle has no per-file fixes and needs no generic driver patch.
        kernel = self.root / "kernel"
        fixes = self.root / "next/susfs_fix_patches/v2.4.0"
        headers = self.root / "kernel_patches/include/linux"
        for folder in (kernel / "hook", fixes, headers):
            folder.mkdir(parents=True)
        (headers / "susfs.h").write_bytes(b'#define SUSFS_VERSION "v2.4.0"\n')
        (kernel / "Kbuild").write_bytes(b"ccflags-y += -DKSU_VERSION=0\n")
        (kernel / "Kconfig").write_bytes(b"config KSU\n")
        (kernel / "hook/setuid_hook.c").write_bytes(b"""static int handle_zygote_setresuid(uid_t ruid, bool isNext) {
    if (likely(ksu_is_manager_appid_valid()) && unlikely(is_uid_manager(ruid))) {
        ksu_install_fd();
        return 0;
    }
}
""")
        port = fixes / "0001-susfs-port-to-kernelsu-next-dev.patch"
        header = b"--- a/kernel/Kconfig\n+++ b/kernel/Kconfig\n"
        (fixes / "overwrite_hook_mode.patch").write_bytes(
            header + b"@@ -2 +2 @@\n-config TEMP\n+config KSU_SUSFS\n"
        )
        env = dict(os.environ, KSU_VARIANT="KernelSU-Next", KSUVER="33778", KERNEL_VER="6.1",
                   KSU_FOLDER=self.root.as_posix(), KERNEL_PATCHES_FOLDER=self.root.as_posix(),
                   SUSFS_FOLDER=self.root.as_posix(), GITHUB_WORKSPACE=SCRIPTS.parent.as_posix())
        args = ["bash", (SCRIPTS / "susfs_compat/apply_driver_susfs.sh").as_posix()]
        port.write_bytes(header + b"@@ -1 +1 @@\n-mismatch\n+config TEMP\n")
        failure = subprocess.run(args, cwd=self.root, env=env, capture_output=True)
        self.assertNotEqual(failure.returncode, 0)
        self.assertIn(b"Unified v2.4.0 patch", failure.stdout)
        self.assertEqual((kernel / "Kconfig").read_bytes(), b"config KSU\n")

        port.write_bytes(header + b"@@ -1 +1,2 @@\n config KSU\n+config TEMP\n")
        result = subprocess.run(args, cwd=self.root, env=env, capture_output=True)
        self.assertEqual(result.returncode, 0, result.stdout + result.stderr)
        self.assertIn(b"-DKSU_VERSION=33778", (kernel / "Kbuild").read_bytes())
        self.assertIn(b"config KSU_SUSFS\n", (kernel / "Kconfig").read_bytes())
        self.assertFalse(list(kernel.rglob("*.rej")))

    def test_driver_references(self):
        self.patch.write_text("""diff --git a/kernel/test.c b/kernel/test.c
+static int ksu_local;
+ksu_test(); /* ksu_comment */
+const char *label = "ksu_string";
diff --git a/scripts/test.c b/scripts/test.c
+ksu_host();
""")
        args = [sys.executable, SCRIPTS / "susfs_compat/check_finasu_symbols.py", self.patch, self.root]
        missing = subprocess.run(args, capture_output=True)
        self.assertEqual(missing.returncode, 1)
        self.assertIn(b"ksu_test", missing.stdout)
        (self.root / "driver.h").write_text("void ksu_test(void);")
        subprocess.run(args, check=True, capture_output=True)

    @unittest.skipUnless(shutil.which("patch"), "requires patch")
    def test_hmbird_preserves_vendor_layout(self):
        sched = self.root / "include/linux/sched.h"
        sched.parent.mkdir(parents=True)
        source = """struct task_struct {
#ifdef CONFIG_SLIM_SCHED
ANDROID_KABI_USE(1, unsigned long sched_prop);
ANDROID_KABI_USE(2, struct sched_ext_entity *scx);
#else
ANDROID_KABI_USE(1, struct task_dma_buf_info *dmabuf_info);
ANDROID_KABI_RESERVE(2);
#endif
};
"""
        sched.write_bytes(source.encode())
        self.patch.write_bytes(b"""diff --git a/include/linux/sched.h b/include/linux/sched.h
--- a/include/linux/sched.h
+++ b/include/linux/sched.h
@@ -1 +1 @@
-ANDROID_KABI_USE(1, unsigned long sched_prop);
+ANDROID_KABI_RESERVE(1);
""")
        args = [sys.executable, SCRIPTS / "oneplus_compat/fix_hmbird_patch_drift.py", self.root, self.patch]
        subprocess.run(args, check=True, capture_output=True)
        result = self.patch.read_bytes()
        self.assertIn(b" ANDROID_KABI_USE(1, struct task_dma_buf_info *dmabuf_info);", result)
        subprocess.run(args, check=True, capture_output=True)
        self.assertEqual(self.patch.read_bytes(), result)
        self.assertEqual(sched.read_bytes(), source.encode())


class NextPatchTests(unittest.TestCase):
    header = b"diff --git a/first b/first\n--- a/first\n+++ b/first\n"
    shared = b"@@ -1,3 +1,2 @@\n top\n-obsolete\n one\n"
    remaining = b"""@@ -6,3 +5,3 @@
 four
-old
+new
 end
diff --git a/second b/second
--- a/second
+++ b/second
@@ -1,2 +1,2 @@
 top
-before
+after
"""

    def setUp(self):
        temp = tempfile.TemporaryDirectory()
        self.addCleanup(temp.cleanup)
        self.root = Path(temp.name)
        self.first = self.root / "first"
        self.second = self.root / "second"
        self.first.write_bytes(b"top\none\ntwo\nthree\nfour\nold\nend\n")
        self.second.write_bytes(b"top\nbefore\n")
        self.driver = self.root / "driver.patch"
        self.driver.write_bytes(self.header + self.shared.replace(b"1,", b"11,"))
        self.fix = self.root / "fix.patch"
        self.fix.write_bytes(self.header + self.shared + self.remaining)

    def run_fix(self, success=True):
        before = self.first.read_bytes(), self.second.read_bytes()
        result = subprocess.run(
            [sys.executable, SCRIPTS / "susfs_compat/apply_next_fix.py", self.driver, self.fix],
            cwd=self.root, env=os.environ.copy(), capture_output=True,
        )
        if success:
            self.assertEqual(result.returncode, 0, result.stderr)
            self.assertEqual(self.first.read_text(), "top\none\ntwo\nthree\nfour\nnew\nend\n")
            self.assertEqual(self.second.read_text(), "top\nafter\n")
        else:
            self.assertNotEqual(result.returncode, 0)
            self.assertEqual(before, (self.first.read_bytes(), self.second.read_bytes()))

    def test_complete_fix(self):
        self.first.write_bytes(b"top\nobsolete\none\ntwo\nthree\nfour\nold\nend\n")
        self.run_fix()

    def test_shared_hunk_with_different_offsets(self):
        self.run_fix()

    def test_unrelated_hunk_is_not_skipped(self):
        self.driver.write_bytes(self.header.replace(b"first", b"other") + self.shared)
        self.run_fix(success=False)

    def test_different_hunk_on_same_path_is_rejected(self):
        self.driver.write_bytes(self.header + self.shared.replace(b"obsolete", b"different"))
        self.run_fix(success=False)

    def test_unverified_worktree_is_rejected(self):
        self.first.write_bytes(b"top\nunexpected\none\ntwo\nthree\nfour\nold\nend\n")
        self.run_fix(success=False)

    def test_remaining_conflict_is_atomic(self):
        self.second.write_bytes(b"top\nunexpected\n")
        self.run_fix(success=False)
