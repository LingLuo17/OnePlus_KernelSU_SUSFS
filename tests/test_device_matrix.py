"""Check device selection and configuration for both build workflows."""

import io
import itertools
import sys
import unittest
from unittest.mock import patch
from pathlib import Path

import yaml

ROOT = Path(__file__).resolve().parents[1]
sys.path.insert(0, str(ROOT / "scripts"))
import device_matrix as matrix
import generate_devices as generator


def menu(workflow):
    data = yaml.safe_load((ROOT / ".github/workflows" / workflow).read_text(encoding="utf-8"))
    return data[True]["workflow_dispatch"]["inputs"]


class DeviceTests(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        cls.devices = matrix.load_devices()
        cls.single = menu("oneplus-custom.yml")
        cls.batch = menu("build-kernel-release.yml")

    def test_all_device_menus(self):
        for group in matrix.OS_GROUPS:
            key = "op_model_" + group
            choices = self.single[key]
            names = [name for name in choices["options"] if name != choices["default"]]
            self.assertCountEqual(names, [d["model_display"] for d in self.devices
                                         if d["os_version"].lower() == group])
            for name in names:
                device, = matrix.select(self.devices, {key: name})
                self.assertEqual(device["model_display"], name)
                self.assertTrue((ROOT / "manifests" / group / device["manifest"]).is_file())

    def test_exclusive_choice(self):
        for inputs in ({}, {"op_model_c15": "a", "op_model_c16": "b"}):
            with self.assertRaises(ValueError):
                matrix.select(self.devices, inputs)

    def test_scopes(self):
        for scope in self.batch["op_model"]["options"]:
            devices = matrix.select(self.devices, {"op_model": scope, "release_type": "Actions"})
            self.assertTrue(devices, scope)
            if scope == "CANARY":
                self.assertEqual(len(devices), len({d["model"].split("-")[-1] for d in self.devices}))
            elif scope.startswith("android"):
                self.assertTrue(all(d["android_version"] + "-" + d["kernel_version"] == scope for d in devices))
            else:
                self.assertEqual({d["os_version"][1:] for d in devices}, set(scope[7:].split("+")))
        with self.assertRaises(ValueError):
            matrix.select(self.devices, {"op_model": "CANARY", "release_type": "Release"})

    def test_overrides_and_exports(self):
        for device in self.devices:
            for dn, net, bbg in itertools.product((True, False), repeat=3):
                configured = matrix.configure(device, dict(enable_droidspaces_ntsync=dn,
                                              enable_network_enhancement=net, enable_bbg=bbg))
                self.assertEqual((configured["ds"], configured["ntsync"]), (dn, dn))
                self.assertEqual(configured["bbg"], device["bbg"] and bbg)
                for key in matrix.NETWORK_FLAGS:
                    self.assertEqual(configured[key], device[key] and net)
                self.assertEqual(configured["lto"], device["lto"])
                self.assertEqual(configured["susfs"], device["susfs"])
            out = io.StringIO()
            matrix.export_device(configured, out)
            self.assertIn("OP_MODEL_DISPLAY=" + device["model_display"] + "\n", out.getvalue())

    def test_sm8975_gpu_dependencies(self):
        devices = [d for d in self.devices if d["branch"] == "wild/sm8975"]
        self.assertTrue(devices)
        for device in devices:
            with self.subTest(device=device["model"]):
                blocked = set(device["blacklist_modules"].split(","))
                self.assertFalse(blocked & {"msm_kgsl", "coresight", "coresight_qmi", "qmi_helpers"})

    def test_import_preserves_colliding_profiles(self):
        # Two equally common profiles plus two minority profiles for the same SoC.
        rows = []
        for i, name in enumerate(["a"] * 3 + ["b"] * 3 + ["c"] * 2 + ["d"] * 2):
            config = {key: self.devices[0][key] for key in generator.CONFIG_ORDER}
            config.update(model=f"OP{i}", blacklist_modules=name)
            rows.append((Path(f"OnePlus-{i}.json"), config))
        with patch.object(generator, "load_configs", return_value=rows):
            data = generator.build_devices_data(ROOT)
        self.assertEqual(len(data["blacklist_profiles"]), 4)
        for device, (_, cfg) in zip(data["devices"], rows):
            self.assertEqual(generator.render_config(device, data), cfg)

    def test_raw_config_export(self):
        device = dict(self.devices[0])
        display = device.pop("model_display")
        device.pop("os_display")
        out = io.StringIO()
        matrix.export_device(device, out)
        self.assertIn(f"OP_MODEL_DISPLAY={display}\n", out.getvalue())
        self.assertIn("OP_SUSFS=true\n", out.getvalue())

    def test_invalid_config(self):
        for update in (dict(bbg="false"), dict(lto="yes"), dict(soc="bad\nvalue"), dict(model="../x")):
            with self.assertRaises(ValueError):
                matrix.validate(dict(self.devices[0], **update))

    def test_same_managers(self):
        self.assertEqual(self.single["ksu_variant"]["options"], self.batch["ksu_variant"]["options"])
