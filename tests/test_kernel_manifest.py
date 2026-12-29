"""Check manifest coverage, mirror names and cache fallback without the network."""

import sys
import tempfile
import unittest
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parents[1] / "scripts"))
import kernel_manifest as manifest


class ManifestTests(unittest.TestCase):
    def test_device_archives(self):
        devices = manifest.load_devices()
        rows = manifest.mirror_matrix(devices)["include"]
        names = {r["cache_file"] for r in rows}
        self.assertEqual(len(names), len(rows))
        for device in devices:
            xml = manifest.load_manifest(device["branch"], device["manifest"], device["os_version"])
            projects = list(manifest.projects(xml))
            self.assertTrue(projects)
            for project in projects:
                if project["cache_file"]:
                    self.assertIn(project["cache_file"], names)
            if device["susfs"]:
                self.assertIn(f"susfs-gki-{device['android_version']}-{device['kernel_version']}.tar.gz", names)

    def test_default_revision_and_subdirectory(self):
        project, = manifest.projects('''<manifest>
          <remote name="aosp" fetch="https://android.googlesource.com/"/>
          <default remote="aosp" revision="abc"/>
          <project name="platform/prebuilts/rust" archive-subdir="1.91.1.p2"/>
        </manifest>''')
        self.assertTrue(project["url"].endswith("/+archive/abc/1.91.1.p2.tar.gz"))
        self.assertEqual(project["cache_file"], "rust-abc-1.91.1.p2.tar.gz")
        self.assertFalse(project["strip"])
        with self.assertRaises(ValueError):
            list(manifest.projects('<manifest><project name="incomplete"/></manifest>'))

    def test_sync_plan(self):
        xml = """<manifest>
          <remote name="github" fetch="https://github.com/"/>
          <default remote="github" revision="abc"/>
          <project name="owner/kernel" path="source tree">
            <linkfile src="." dest="kernel_platform/common"/>
            <copyfile src="config" dest="build config"/>
          </project>
          <project name="owner/AnyKernel3" path="AnyKernel3"/>
        </manifest>"""
        with tempfile.TemporaryDirectory() as tmp:
            folder = Path(tmp)
            manifest.write_plan(xml, folder)
            self.assertEqual((folder / "projects").read_bytes().decode().split("\0"), [
                "owner/kernel", "source tree", "https://github.com/owner/kernel/archive/abc.tar.gz", "", "strip",
                "owner/AnyKernel3", "AnyKernel3", "https://github.com/owner/AnyKernel3/archive/abc.tar.gz",
                "AnyKernel3-abc.tar.gz", "strip", "",
            ])
            self.assertEqual((folder / "links").read_bytes().decode().split("\0"), [
                "linkfile", "../source tree", "kernel_platform/common",
                "copyfile", "source tree/config", "build config", "",
            ])
            with self.assertRaises(ValueError):
                manifest.write_plan("<manifest/>", folder)
