import os
import tempfile
import unittest

import frame_gap_report

LOG = """start wall=100.000 pid=1
gap wall=100.040 ms=57.0
touch wall=100.100 phase=began y=200.0 t=1.0000
scroll wall=100.117 y=500.00 tracking=1 decel=0
touch wall=100.120 phase=moved y=240.0 t=1.0200
scroll wall=100.133 y=460.00 tracking=1 decel=0
touch wall=100.140 phase=moved y=280.0 t=1.0400
scroll wall=100.150 y=420.00 tracking=1 decel=0
touch wall=100.420 phase=moved y=280.0 t=1.3200
scroll wall=100.167 y=420.00 tracking=1 decel=0
scroll wall=100.183 y=420.00 tracking=1 decel=0
scroll wall=100.417 y=420.00 tracking=1 decel=0
touch wall=100.430 phase=ended y=290.0 t=1.3300
scroll wall=100.433 y=410.00 tracking=0 decel=1
busy wall=100.300 ms=30.5
stack wall=100.360 after_ms=55
  0   Shinphony  0x1 frameGapSampleHandler
  1   libsystem_platform.dylib  0x2 _sigtramp
  2   XCTAutomationSupport  0x3 -[XCTElementSnapshotRequest loadSnapshot]
  3   UIKitCore  0x4 -[UIApplication _run]
gap wall=100.400 ms=33.0
scroll wall=100.450 y=400.00 tracking=0 decel=1
tick wall=101.000 frames=90 max_ms=57.0
gap wall=104.100 ms=26.0
"""

FRAMES = """Timestamp               Ty Process[PID:TID]
2026-12-13 10:00:00.100 Df Shinphony[1:2] [net.potafree.shinphony:frames] frame seq=0 offset=0.0
2026-12-13 10:00:00.100000+0000 0x1 Notice Shinphony: [net.potafree.shinphony:frames] frame seq=1 offset=1.0
2026-12-13 10:00:00.120000+0000 0x1 Notice Shinphony: [net.potafree.shinphony:frames] frame seq=2 offset=2.0
2026-12-13 10:00:00.400000+0000 0x1 Notice Shinphony: [net.potafree.shinphony:frames] frame seq=3 offset=3.0
Filtering the log data using "subsystem == x"
"""


class ReportTests(unittest.TestCase):
    def test_fling_motion_input_scroll_and_stack(self):
        events = frame_gap_report.parse_log(LOG)
        marks = {"fling-1-begin": 100.0, "fling-1-returned": 100.5, "fling-2-begin": 104.0, "fling-2-returned": 104.05}
        lines = frame_gap_report.report(events, marks, window=2.5, limit=50)
        text = "\n".join(lines)
        self.assertIn("fling 1: gesture_call_ms=500 touch_at_ms=100 motion_ms=133-450", lines[0])
        self.assertIn("max_gap_in_motion_ms=33.0 (at 400 ms) max_gap_any_ms=57.0 (at 40 ms)", lines[0])
        self.assertIn("input: touches=5 down_ms=330 longest_touch_interval_ms=280 (at 140 ms) still_before_lift_ms=290", text)
        self.assertIn("scroll view: frames=8 longest_still_ms=267 (at 150 ms, during drag)", text)
        self.assertIn("XCTAutomationSupport", text)
        self.assertNotIn("_sigtramp", text)
        self.assertEqual(lines[-1], "max_gap_ms=33.0 max_still_ms=267 max_present_interval_ms=n/a limit_ms=50 verdict=fail",
                         "the scroll view held still for 267 ms while dragged")

    def test_touch_slop_before_the_first_move_is_not_motion(self):
        log = ("touch wall=10.000 phase=began y=1 t=0\n"
               + "".join(f"scroll wall={10.0 + i * 0.016:.3f} y=100.00 tracking=1 decel=0\n" for i in range(4))
               + "".join(f"scroll wall={10.08 + i * 0.016:.3f} y={100 - 5 * (i + 1)}.00 tracking=1 decel=0\n" for i in range(5)))
        lines = frame_gap_report.report(frame_gap_report.parse_log(log), {"fling-1-begin": 9.9}, limit=50)
        self.assertIn("motion_ms=180-", lines[0])
        self.assertIn("longest_still_ms=0", "\n".join(lines))
        self.assertTrue(lines[-1].endswith("verdict=pass"))

    def test_presented_frames_from_log_show(self):
        stamps = frame_gap_report.presents(FRAMES)
        self.assertEqual(len(stamps), 4)
        import datetime
        local = datetime.datetime(2026, 12, 13, 10, 0, 0, 100000).timestamp()
        self.assertIn(local, stamps, "compact style is local time")
        utc = [t for t in stamps if t != local]
        self.assertAlmostEqual(utc[2] - utc[1], 0.28, places=3)
        stamps = utc
        events = frame_gap_report.parse_log("touch wall=%.3f phase=began y=1 t=0\nscroll wall=%.3f y=1 tracking=1 decel=0\n"
                                            % (stamps[0] - 0.01, stamps[2] + 0.01))
        lines = frame_gap_report.report(events, {"fling-1-begin": stamps[0] - 0.05}, frames=stamps)
        self.assertIn("renderer: presented=3 longest_present_interval_ms=280", "\n".join(lines))

    def test_video_stalls_on_the_fling_clock(self):
        cadence = "89 16.1 7.6\n90 0.0 0.0 STALL\n91 0.0 0.0 stalled\n105 0.0 0.0 stalled\n106 10.7 4.2\nhitches=1 stalls=1 frames=200\n"
        stalls = frame_gap_report.video_stalls(cadence)
        self.assertEqual(stalls, [(90, 105)])
        marks = {"recording-started": 99.0, "fling-1-begin": 100.0, "fling-1-returned": 102.0}
        lines = frame_gap_report.report([], marks, stalls=stalls)
        self.assertIn("video stall: frames 90-105 (267 ms) at 500 ms", "\n".join(lines))

    def test_marks_from_files(self):
        with tempfile.TemporaryDirectory() as tmp:
            for name, value in {"fling-1-begin": "5.5", "start": "1.0", "junk": "x"}.items():
                with open(os.path.join(tmp, name), "w") as handle:
                    handle.write(value)
            self.assertEqual(frame_gap_report.read_marks(tmp), {"fling-1-begin": 5.5, "start": 1.0})

    def test_no_gaps_pass(self):
        lines = frame_gap_report.report(frame_gap_report.parse_log("start wall=1.0 pid=1\n"),
                                        {"fling-1-begin": 1.0}, limit=50)
        self.assertEqual(lines[-1], "max_gap_ms=0.0 max_still_ms=0 max_present_interval_ms=n/a limit_ms=50 verdict=pass")


if __name__ == "__main__":
    unittest.main()
