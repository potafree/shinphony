"""NR-99c B7 pusher (ShinphonyUITests/push_status_scene.sh) on the host, with a fake `xcrun` (no simulator).

M106 r3: the pusher read `shinphony.serverProfiles.v1`, but the app stores `flutter.shinphony.serverProfiles.v1`
(ShinStore DefaultsKey.storagePrefix), so it never found the computer and the test timed out after 180 s with an
empty log. The key is now derived from the Swift sources, and every way the pusher gives up is written to its log.
Since NR-99b's scene 6 joined `all`, the pusher pushes only after the B7 test logs "ready" (its computer is saved),
so nothing is pushed while scenes 1-6 run.
"""
import threading
import time
import os
import pathlib
import stat
import subprocess
import plistlib
import tempfile
import unittest

ROOT = pathlib.Path(__file__).resolve().parent.parent
SCRIPT = ROOT / "ShinphonyUITests" / "push_status_scene.sh"
UDID = "00000000-0000-0000-0000-000000000000"
BUNDLE = "net.potafree.shinphony"

FAKE_XCRUN = """#!/usr/bin/env bash
# fake xcrun: `simctl spawn <udid> launchctl list`, `simctl get_app_container <udid> <bundle> data`, `simctl push`
echo "$*" >>"$FAKE_CALLS"
case "$*" in
  *" launchctl list"*) [ -n "${FAKE_RUNNING:-}" ] && echo "123 0 UIKitApplication:%s[abcd][rb-legacy]" ; exit 0 ;;
  *" get_app_container "*) echo "$FAKE_CONTAINER"; exit 0 ;;
  *" push "*) exit 0 ;;
esac
exit 0
""" % BUNDLE


class PushStatusSceneTests(unittest.TestCase):
    def setUp(self):
        self.dir = pathlib.Path(tempfile.mkdtemp(dir=os.environ.get("TMPDIR")))
        bin_dir = self.dir / "bin"
        bin_dir.mkdir()
        xcrun = bin_dir / "xcrun"
        xcrun.write_text(FAKE_XCRUN)
        xcrun.chmod(xcrun.stat().st_mode | stat.S_IEXEC)
        self.log = self.dir / "push.log"
        self.env = dict(os.environ, PATH=f"{bin_dir}:{os.environ['PATH']}", FAKE_CALLS=str(self.dir / "calls"),
                        FAKE_CONTAINER=str(self.dir / "container"), TMPDIR=str(self.dir),
                        B7_READY_WAIT="3", B7_COMPUTER_WAIT="3", B7_STEP="0.1", B7_SETTLE="0", B7_GAP="0")

    def run_pusher(self, ready_after=None, **env):
        profiles = env.pop("FAKE_PROFILES", None)
        if profiles is not None:  # the app's preferences plist in its data container, value stored as a JSON string
            prefs = self.dir / "container" / "Library" / "Preferences"
            prefs.mkdir(parents=True, exist_ok=True)
            with open(prefs / f"{BUNDLE}.plist", "wb") as f:
                plistlib.dump({"flutter.shinphony.serverProfiles.v1": profiles}, f)
        if ready_after is not None:
            def ready():  # after the pusher has created (emptied) its log, as the real test starts later
                while not self.log.exists():
                    time.sleep(0.02)
                time.sleep(ready_after)
                with open(self.log, "a") as log:
                    log.write("ready 1\n")
            threading.Thread(target=ready, daemon=True).start()
        return subprocess.run(["bash", str(SCRIPT), UDID, str(self.log), BUNDLE], env=dict(self.env, **env),
                              capture_output=True, text=True, timeout=30)

    def log_lines(self):
        return self.log.read_text().splitlines()

    def test_the_key_is_the_one_the_app_stores(self):
        out = subprocess.run(["bash", str(SCRIPT), "--print-key"], capture_output=True, text=True, timeout=30)
        self.assertEqual(out.returncode, 0, out.stderr)
        self.assertEqual(out.stdout.strip(), "flutter.shinphony.serverProfiles.v1")

    def test_a_saved_computer_is_found_under_the_prefixed_key_and_both_pushes_are_logged(self):
        result = self.run_pusher(ready_after=0.5, FAKE_PROFILES='[{"id":"mac-mini","name":"Mac mini"}]')
        self.assertEqual(result.returncode, 0, result.stderr)
        categories = [line.split()[0] for line in self.log_lines()]
        self.assertEqual(categories, ["ready", "task_started", "task_complete"])
        calls = (self.dir / "calls").read_text()
        self.assertIn("get_app_container", calls)  # read from the app's data container, under the prefixed key

    def test_no_saved_computer_is_written_to_the_log_not_left_to_a_timeout(self):
        result = self.run_pusher(ready_after=0.2)
        self.assertNotEqual(result.returncode, 0)
        lines = [line for line in self.log_lines() if not line.startswith("ready ")]
        self.assertEqual(len(lines), 1, lines)
        self.assertTrue(lines[0].startswith("error no saved computer"), lines)
        self.assertIn("flutter.shinphony.serverProfiles.v1", lines[0])

    def test_nothing_is_pushed_before_the_test_says_ready(self):
        # A saved computer from earlier scenes is there, but the B7 test has not started: no push, and the reason.
        result = self.run_pusher(FAKE_PROFILES='[{"id":"mac-mini","name":"Mac mini"}]')
        self.assertNotEqual(result.returncode, 0)
        lines = self.log_lines()
        self.assertEqual(len(lines), 1, lines)
        self.assertTrue(lines[0].startswith("error the B7 test never logged ready"), lines)
        self.assertNotIn(" push ", (self.dir / "calls").read_text() if (self.dir / "calls").exists() else "")


if __name__ == "__main__":
    unittest.main()
