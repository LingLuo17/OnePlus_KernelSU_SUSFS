"""Offline tests for selecting a manager APK from a release or CI archive."""

import io
import sys
import tempfile
import unittest
from pathlib import Path
from zipfile import ZipFile

sys.path.insert(0, str(Path(__file__).resolve().parents[1] / "scripts"))
from managers import select_apk as managers


class ManagerTests(unittest.TestCase):
    def test_phone_apks(self):
        for prefix in ("KernelSU_v", "KernelSU_Next_v", "FinaSU_v", "BakaSU_v", "SukiSU_Nova_v"):
            base = prefix + "3.0.0-19-g12345678_12345"
            files = [base + suffix + "-release.apk" for suffix in
                     ("-wear-arm64-v8a", "-spoofed", "-x86_64", "-armeabi-v7a", "-universal", "-arm64-v8a")]
            self.assertEqual(managers.choose(files, prefix, "arm64-v8a"), (files[-1], "12345"))
            self.assertIsNone(managers.choose(files[:-2], prefix, "arm64-v8a"))
            self.assertIsNone(managers.choose(files[:-1], prefix, "arm64-v8a", require_arm64=True))
            self.assertEqual(managers.choose([base + "-release.apk"], prefix, "universal")[1], "12345")

    def test_matching_tag_and_asset(self):
        asset = {"name": "FinaSU_v1_123-release.apk", "browser_download_url": "https://example.org/a"}
        release = dict(tag_name="v1", draft=False, prerelease=False, assets=[asset])
        data = [dict(release, tag_name="v3", assets=[]), dict(release, tag_name="v2", prerelease=True), release]
        self.assertEqual(managers.select_release(data, "release", "FinaSU_v", "universal")[0], "v1")
        self.assertIsNone(managers.select_release(data, "latest", "FinaSU_v", "universal"))

    def test_manager_ci(self):
        sha = "e" * 40
        data = dict(draft=False, tag_name="manager-ci", body=f"- Commit: `{sha}`",
                    assets=[dict(name="SukiSU_Nova_v3_400-arm64-v8a-release.apk",
                                 browser_download_url="https://example.org/a")])
        self.assertIsNone(managers.select_release(data, "release", "SukiSU_Nova_v", "arm64-v8a"))
        self.assertEqual(managers.select_release(data, "latest", "SukiSU_Nova_v", "arm64-v8a")[-1], sha)

    def test_extract_one_apk(self):
        apk = io.BytesIO()
        with ZipFile(apk, "w") as z:
            z.writestr("AndroidManifest.xml", b"fixture")
        with tempfile.TemporaryDirectory() as tmp:
            dest = Path(tmp)
            archive = dest / "manager.zip"
            with ZipFile(archive, "w") as z:
                for target in ("arm64-v8a", "universal", "wear-arm64-v8a"):
                    z.writestr(f"out/BakaSU_v1_123-{target}-release.apk", apk.getvalue())
            name, version = managers.extract(archive, dest, "BakaSU_v", "arm64-v8a")
            self.assertEqual((name, version), ("BakaSU_v1_123-arm64-v8a-release.apk", "123"))
            self.assertEqual(list(dest.glob("*.apk")), [dest / name])

    def test_invalid_archive_preserves_previous_apk(self):
        apk = io.BytesIO()
        with ZipFile(apk, "w") as z:
            z.writestr("missing-manifest", b"invalid")
        with tempfile.TemporaryDirectory() as tmp:
            dest = Path(tmp)
            previous = dest / "KernelSU_v3_123-release.apk"
            previous.write_bytes(b"previous")
            archive = dest / "manager.zip"
            with ZipFile(archive, "w") as z:
                z.writestr(previous.name, apk.getvalue())
            with self.assertRaisesRegex(ValueError, "Invalid manager APK"):
                managers.extract(archive, dest, "KernelSU_v", "universal")
            self.assertEqual(previous.read_bytes(), b"previous")
            self.assertCountEqual(dest.iterdir(), [archive, previous])
