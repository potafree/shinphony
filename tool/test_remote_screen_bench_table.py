import json
import pathlib
import subprocess
import sys
import tempfile
import unittest

sys.path.insert(0, str(pathlib.Path(__file__).resolve().parent))
import remote_screen_bench_table as table  # noqa: E402


def run(**over):
    base = {
        "schema": "shinphony.remote-screen-bench.v1",
        "engine": "a-rfb-royalvnc", "scene": "flip", "network": "lan", "client": "iOS",
        "startedAt": "2026-11-30T12:00:00.000Z", "timeToFirstFrameMs": 420, "durationMs": 15000,
        "framesDelivered": 300, "fps": 20.0, "latencyMs": [80, 40], "latencyP50Ms": 40,
        "latencyP95Ms": 80, "latencyLost": 1, "bytesIn": 1000, "bytesOut": 10,
        "bitrateKbps": 1234.56, "cpuPercent": 12.345, "framebuffer": {"width": 1920, "height": 1080},
    }
    base.update(over)
    return base


class BenchTableTest(unittest.TestCase):
    def test_remote_screen_bench_table_one_row_per_run_sorted(self):
        md = table.render([run(scene="scroll"), run(engine="c-host", network="lan"), run()])
        lines = md.strip().splitlines()
        self.assertTrue(lines[0].startswith("| set | engine | client | network | scene |"))
        rows = lines[2:]
        self.assertEqual(len(rows), 3)
        self.assertIn("| a-rfb-royalvnc | iOS | lan | flip |", rows[0])
        self.assertIn("| a-rfb-royalvnc | iOS | lan | scroll |", rows[1])
        self.assertIn("| c-host |", rows[2])

    def test_remote_screen_bench_table_formats_numbers_and_gaps(self):
        md = table.render([run(), run(scene="idle", latencyMs=[], latencyP50Ms=None,
                                      latencyP95Ms=None, latencyLost=0, cpuPercent=None,
                                      timeToFirstFrameMs=None, ocrAccuracy=0.9876)])
        self.assertIn("| 420 | 20.0 | 40 / 80 (1 lost) | 1235 | 12.3 | — |", md)
        self.assertIn("| — | 20.0 | — | 1235 | — | 98.8% |", md)

    def test_remote_screen_bench_table_rejects_unknown_schema(self):
        with self.assertRaises(ValueError):
            table.render([run(schema="other")])

    def test_remote_screen_bench_table_cli_reads_files_and_dirs(self):
        with tempfile.TemporaryDirectory() as d:
            p = pathlib.Path(d)
            (p / "a.json").write_text(json.dumps(run()))
            (p / "sub").mkdir()
            (p / "sub" / "b.json").write_text(json.dumps(run(scene="ocr")))
            out = subprocess.run([sys.executable, str(pathlib.Path(table.__file__)), d],
                                 capture_output=True, text=True, check=True).stdout
        self.assertEqual(out.count("| a-rfb-royalvnc |"), 2)


    def test_remote_screen_bench_table_names_the_result_set_of_each_run(self):
        with tempfile.TemporaryDirectory() as d:
            for name in ("fake-loopback", "a-rfb-royalvnc"):
                (pathlib.Path(d) / name).mkdir()
                (pathlib.Path(d) / name / "run.json").write_text(json.dumps(run()))
            md = table.render(table.load([d]))
        self.assertTrue(md.splitlines()[0].startswith("| set | engine |"))
        rows = md.splitlines()[2:]
        self.assertTrue(rows[0].startswith("| a-rfb-royalvnc | a-rfb-royalvnc |"))
        self.assertTrue(rows[1].startswith("| fake-loopback | a-rfb-royalvnc |"))


if __name__ == "__main__":
    unittest.main()
