import json
import os
import subprocess
import sys
import tempfile
import unittest
from pathlib import Path

HERE = Path(__file__).resolve().parent
NATIVE = HERE.parents[2]
SIM_TEST = NATIVE / "tool" / "sim_test.sh"
HOST_UI_TEST = NATIVE / "tool" / "host_ui_test.sh"
TRUST_CHECK = HERE / "trust_check.sh"
UDID = "0A1B2C3D-4E5F-4071-8293-A4B5C6D7E8F9"

sys.path.insert(0, str(HERE))


def run(args, env=None):
    merged = dict(os.environ)
    merged.pop("SIM_TEST_ASTRA", None)
    merged.pop("HOSTRENDER_OUT", None)
    merged.update(env or {})
    return subprocess.run(args, capture_output=True, text=True, env=merged, timeout=60)


class SimTestPrintCommandTests(unittest.TestCase):
    def test_print_command_targets_the_udid(self):
        result = run([str(SIM_TEST), "ShinDesign", "--udid", UDID, "--print-command"])
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertIn(f"-destination id={UDID}", result.stdout)
        self.assertIn("xcodebuild test -scheme ShinDesign", result.stdout)

    def test_print_command_runs_uikit_targets_by_default(self):
        result = run([str(SIM_TEST), "ShinDesign", "--udid", UDID, "--print-command"])
        self.assertIn("-only-testing:ShinDesignUIKitTests", result.stdout)
        self.assertNotIn("-only-testing:ShinDesignTests ", result.stdout + " ")

    def test_print_command_keeps_only_testing(self):
        result = run([str(SIM_TEST), "HostRender", "--udid", UDID, "--only-testing",
                      "HostRenderUIKitTests/TrustExportTests", "--print-command"])
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertIn("-only-testing:HostRenderUIKitTests/TrustExportTests", result.stdout)
        self.assertNotIn("-only-testing:HostRenderUIKitTests ", result.stdout + " ")

    def test_print_command_forwards_hostrender_out(self):
        result = run([str(SIM_TEST), "HostRender", "--udid", UDID, "--print-command"],
                     env={"HOSTRENDER_OUT": "/Volumes/work/tmp/trust"})
        self.assertIn("TEST_RUNNER_HOSTRENDER_OUT=/Volumes/work/tmp/trust", result.stdout)

    def test_refuses_booted(self):
        for value in ["booted", "Booted"]:
            result = run([str(SIM_TEST), "ShinDesign", "--udid", value, "--print-command"])
            self.assertEqual(result.returncode, 2)
            self.assertIn("refusing 'booted'", result.stderr)

    def test_refuses_missing_or_malformed_udid(self):
        self.assertEqual(run([str(SIM_TEST), "ShinDesign", "--print-command"]).returncode, 2)
        result = run([str(SIM_TEST), "ShinDesign", "--udid", "iPhone 17", "--print-command"])
        self.assertEqual(result.returncode, 2)
        self.assertIn("not a simulator UDID", result.stderr)

    def test_refuses_package_without_uikit_tests(self):
        result = run([str(SIM_TEST), "ShinModels", "--udid", UDID, "--print-command"])
        self.assertEqual(result.returncode, 3)

    def test_refuses_unknown_package_and_path_escape(self):
        self.assertEqual(run([str(SIM_TEST), "NoSuchPackage", "--udid", UDID, "--print-command"]).returncode, 2)
        self.assertEqual(run([str(SIM_TEST), "../tool", "--udid", UDID, "--print-command"]).returncode, 2)

    def test_real_run_requires_astra(self):
        result = run([str(SIM_TEST), "ShinDesign", "--udid", UDID])
        self.assertEqual(result.returncode, 5)
        self.assertIn("Astra-only", result.stderr)


class HostUITestPrintCommandTests(unittest.TestCase):
    def test_print_command_uses_mac_catalyst(self):
        result = run([str(HOST_UI_TEST), "ShinDesign", "--print-command"])
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertIn("variant=Mac\\ Catalyst", result.stdout)
        self.assertIn("-only-testing:ShinDesignUIKitTests", result.stdout)
        self.assertNotIn("id=", result.stdout)

    def test_refuses_package_without_uikit_tests(self):
        self.assertEqual(run([str(HOST_UI_TEST), "ShinModels"]).returncode, 3)


class TrustCheckPrintCommandTests(unittest.TestCase):
    def test_print_command_lists_host_sim_and_compare(self):
        result = run([str(TRUST_CHECK), "--udid", UDID, "--out", "/Volumes/work/tmp/trust", "--print-command"])
        self.assertEqual(result.returncode, 0, result.stderr)
        lines = result.stdout.strip().splitlines()
        self.assertEqual(len(lines), 3)
        self.assertIn("variant=Mac\\ Catalyst", lines[0])
        self.assertIn(f"id={UDID}", lines[1])
        self.assertIn("trust_compare.py", lines[2])

    def test_refuses_booted(self):
        self.assertNotEqual(run([str(TRUST_CHECK), "--udid", "booted", "--print-command"]).returncode, 0)


def geometry_doc(view, entries, platform):
    return {"view": view, "device": "iphone", "theme": "dark", "category": "L", "platform": platform,
            "size": [393, 852], "geometry": entries}


def entry(x, y, w, h, baseline=None):
    item = {"frame": [[x, y], [w, h]]}
    if baseline is not None:
        item["baseline"] = baseline
    return item


class TrustCompareTests(unittest.TestCase):
    def write_pair(self, root, name, host, sim):
        for platform, entries in (("catalyst", host), ("simulator", sim)):
            directory = Path(root) / platform
            directory.mkdir(parents=True, exist_ok=True)
            (directory / f"{name}.json").write_text(json.dumps(geometry_doc(name.split("-")[0], entries, platform)))

    def test_identical_sets_are_trusted(self):
        import trust_compare
        with tempfile.TemporaryDirectory() as root:
            for view in ("textRoles", "controls", "groupedList"):
                same = {f"{view}.a": entry(0, 0, 44, 44, 30.0)}
                self.write_pair(root, f"{view}-iphone-dark-L", same, same)
            report = trust_compare.compare(Path(root) / "catalyst", Path(root) / "simulator")
        self.assertEqual(report["verdict"], "trusted")
        self.assertEqual(report["max_baseline_deviation_pt"], 0)
        self.assertEqual(report["max_frame_deviation_pt"], 0)

    def test_baseline_over_one_point_is_not_trusted(self):
        import trust_compare
        with tempfile.TemporaryDirectory() as root:
            self.write_pair(root, "textRoles-iphone-dark-L", {"text.body": entry(0, 0, 100, 20, 16.0)},
                            {"text.body": entry(0, 0, 100, 20, 17.5)})
            self.write_pair(root, "controls-iphone-dark-L", {"control.switch": entry(0, 0, 51, 31)},
                            {"control.switch": entry(0, 0, 51, 31)})
            self.write_pair(root, "groupedList-iphone-dark-L", {"list.row.0.0": entry(0, 0, 353, 44)},
                            {"list.row.0.0": entry(0, 0, 353, 44)})
            report = trust_compare.compare(Path(root) / "catalyst", Path(root) / "simulator")
        self.assertEqual(report["verdict"], "not trusted")
        self.assertAlmostEqual(report["max_baseline_deviation_pt"], 1.5)
        self.assertEqual(report["views"]["textRoles"]["worst_baseline_id"], "text.body")

    def test_frame_over_two_points_is_not_trusted(self):
        import trust_compare
        with tempfile.TemporaryDirectory() as root:
            for view in ("textRoles", "groupedList"):
                same = {f"{view}.a": entry(0, 0, 44, 44, 30.0)}
                self.write_pair(root, f"{view}-iphone-dark-L", same, same)
            self.write_pair(root, "controls-iphone-dark-L", {"control.switch": entry(0, 0, 51, 31)},
                            {"control.switch": entry(0, 0, 51, 33.5)})
            report = trust_compare.compare(Path(root) / "catalyst", Path(root) / "simulator")
        self.assertEqual(report["verdict"], "not trusted")
        self.assertAlmostEqual(report["max_frame_deviation_pt"], 2.5)

    def test_missing_view_or_identifier_is_not_trusted(self):
        import trust_compare
        with tempfile.TemporaryDirectory() as root:
            self.write_pair(root, "textRoles-iphone-dark-L", {"text.body": entry(0, 0, 1, 1, 1.0)}, {})
            report = trust_compare.compare(Path(root) / "catalyst", Path(root) / "simulator")
        self.assertEqual(report["verdict"], "not trusted")
        self.assertIn("text.body", " ".join(report["problems"]))
        self.assertTrue(any("controls" in p for p in report["problems"]))


if __name__ == "__main__":
    unittest.main()
