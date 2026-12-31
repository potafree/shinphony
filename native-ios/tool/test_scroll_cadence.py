import os
import random
import shutil
import subprocess
import tempfile
import unittest

import scroll_cadence


def texture(rows, seed=7):
    rng = random.Random(seed)
    return [rng.randrange(256) for _ in range(rows)]


def frames_for(offsets, width=8, height=240):
    """Raw gray frames of a vertical texture moved down by each offset (rows)."""
    base = texture(height + max(offsets) + 10)
    data = bytearray()
    for offset in offsets:
        for row in range(height):
            data += bytes([base[row + max(offsets) - offset]]) * width
    return bytes(data), width, height


class HitchDefinitionTests(unittest.TestCase):
    def test_steady_and_decaying_have_none(self):
        self.assertEqual(scroll_cadence.hitches([20.0] * 30), [])
        self.assertEqual(scroll_cadence.hitches([60 * 0.95 ** i for i in range(60)]), [])

    def test_held_frame_then_catch_up(self):
        deltas = [20.0] * 30
        deltas[10], deltas[11] = 0, 40
        self.assertEqual(scroll_cadence.hitches(deltas), [10])

    def test_three_held_frames_are_one_hitch(self):
        deltas = [20.0] * 30
        deltas[20:24] = [0, 0, 0, 80]
        self.assertEqual(scroll_cadence.hitches(deltas), [21])

    def test_short_frame_without_catch_up_and_motion_onset(self):
        deltas = [20.0] * 30
        deltas[5] = 15
        self.assertEqual(scroll_cadence.hitches(deltas), [])
        self.assertEqual(scroll_cadence.hitches([0, 0, 0, 0, 30, 30, 28, 26, 24, 22, 20]), [])

    def test_issue_590_pattern(self):
        # Frames 42-44 of the TF 9 recording: 16 -> 0 -> 60 among ~20-30.
        deltas = [28, 24, 20, 16, 0, 60, 20, 18, 16, 14]
        self.assertEqual(scroll_cadence.hitches(deltas), [4])


class DisplacementTests(unittest.TestCase):
    def test_synthetic_recording_round_trip(self):
        steps = [0, 6, 6, 6, 0, 12, 6, 6, 6, 6, 5, 5, 0, 0, 15, 5, 4, 4, 3, 3]
        offsets, total = [], 0
        for step in steps:
            total += step
            offsets.append(total)
        data, width, height = frames_for(offsets)
        frames = scroll_cadence.profiles(data, width, height)
        rows = scroll_cadence.displacements(frames, scale=4.0, max_shift=30)
        self.assertEqual([d for _, d, _ in rows], [s * 4.0 for s in steps[1:]])
        self.assertEqual(len(scroll_cadence.hitches([d for _, d, _ in rows])), 2)

    def test_cli_on_raw_frames(self):
        offsets = [i * 5 for i in range(12)]
        data, width, height = frames_for(offsets)
        with tempfile.TemporaryDirectory() as tmp:
            path = os.path.join(tmp, "frames.gray")
            with open(path, "wb") as handle:
                handle.write(data)
            import io
            import contextlib
            out = io.StringIO()
            with contextlib.redirect_stdout(out):
                scroll_cadence.main([path, "--raw", f"{width}x{height}", "--max-shift", "20"])
        lines = out.getvalue().strip().splitlines()
        self.assertEqual(lines[-1], "hitches=0 stalls=0 frames=12")
        self.assertEqual(lines[0].split()[:2], ["1", "5.0"])


class StallTests(unittest.TestCase):
    def test_hold_inside_a_fling_that_resumes_slower(self):
        # Round 2 B recording, cfr frames 89-107: 22 px/frame -> 0 x16 -> 11.
        deltas = [21.5] * 6 + [16.1] + [0.0] * 16 + [10.7] * 6
        self.assertEqual(scroll_cadence.stalls(deltas), [(7, 22)])

    def test_stray_frame_inside_the_hold_does_not_split_it(self):
        deltas = [21.5] * 4 + [0.0] * 6 + [-48.3] + [0.0] * 6 + [10.7] * 4
        self.assertEqual(scroll_cadence.stalls(deltas), [(4, 16)])

    def test_fling_end_drag_start_and_faster_resume_are_not_stalls(self):
        self.assertEqual(scroll_cadence.stalls([20, 10, 5, 2, 0, 0, 0, 0]), [])
        self.assertEqual(scroll_cadence.stalls([0, 0, 0, 0, 30, 40, 50]), [])
        self.assertEqual(scroll_cadence.stalls([10, 10, 0, 0, 0, 30, 30]), [], "a finger lifted and flung again")

    def test_single_held_frame_is_left_to_the_per_frame_rule(self):
        self.assertEqual(scroll_cadence.stalls([20, 20, 0, 40, 20, 20]), [])


class AliasTests(unittest.TestCase):
    def test_periodic_text_follows_the_previous_shift(self):
        period = 20
        base = [(r % period) * 10 + (1 if r % period == 0 else 0) for r in range(400)]
        offsets = [0, 0, 5, 14, 27, 40]  # a fling speeding up: 5, 9, 13, 13 rows per frame
        frames = [[base[r + 60 - k] for r in range(300)] for k in offsets]
        rows = scroll_cadence.displacements(frames, max_shift=40)
        # 13 - 20 = -7 matches as well as 13; the previous frame's shift picks the real one.
        self.assertEqual([d for _, d, _ in rows], [0, 5, 9, 13, 13])


@unittest.skipUnless(shutil.which("ffmpeg") and shutil.which("ffprobe"), "needs ffmpeg")
class VariableRateTests(unittest.TestCase):
    def test_variable_rate_recording_is_resampled_to_constant_fps(self):
        # 30 distinct frames moving 2 rows each, shown for 1-10 ticks of 1/60 s like simctl's VFR output.
        height, width = 240, 120
        base = texture(height * 2, seed=3)
        durations = [1, 3, 1, 10, 2, 1, 4, 1, 1, 6] * 3
        with tempfile.TemporaryDirectory() as tmp:
            listing = []
            for i, ticks in enumerate(durations):
                path = os.path.join(tmp, f"f{i:03d}.pgm")
                with open(path, "wb") as handle:
                    handle.write(f"P5 {width} {height} 255\n".encode())
                    for row in range(height):
                        handle.write(bytes([base[row + 60 - 2 * i]]) * width)
                listing.append(f"file '{path}'\nduration {ticks / 60:.6f}\n")
            listing.append(f"file '{path}'\n")
            concat = os.path.join(tmp, "list.txt")
            with open(concat, "w") as handle:
                handle.write("".join(listing))
            video = os.path.join(tmp, "vfr.mp4")
            subprocess.run(["ffmpeg", "-v", "error", "-f", "concat", "-safe", "0", "-i", concat,
                            "-fps_mode", "vfr", "-c:v", "libx264", "-qp", "0", "-pix_fmt", "yuv420p",
                            "-video_track_timescale", "600", video], check=True)
            stamps = subprocess.run(["ffprobe", "-v", "error", "-select_streams", "v:0", "-show_entries",
                                     "frame=pts_time", "-of", "csv=p=0", video],
                                    check=True, capture_output=True, text=True).stdout.replace(",", " ").split()
            gaps = {round((float(b) - float(a)) * 60) for a, b in zip(stamps, stamps[1:])}
            self.assertGreater(len(gaps), 1, f"precondition: variable frame durations {gaps}")
            data, w, h, scale = scroll_cadence.decode(video, width, 0, 0, fps=60)
        frames = scroll_cadence.profiles(data, w, h)
        self.assertGreaterEqual(len(frames), sum(durations[:-1]))
        rows = scroll_cadence.displacements(frames, scale, max_shift=30)
        moves = [d for _, d, _ in rows]
        # At constant 60 fps a long-shown frame becomes repeated still frames, each move is one step.
        self.assertTrue(all(d in (0.0, 2.0) for d in moves), moves)
        self.assertEqual(sum(1 for d in moves if d == 2.0), len(durations) - 1)


if __name__ == "__main__":
    unittest.main()
