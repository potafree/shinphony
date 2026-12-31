import json
import pathlib
import tempfile
import unittest

import bench_table


def report(app, scenarios):
    return {
        "schema": "shinphony.term-bench.v1",
        "app": app,
        "device": {"model": "iPhone", "os": "iOS", "os_version": "26"},
        "build": {"version": "1"},
        "generated_at": "2026-12-10T00:00:00Z",
        "scenarios": scenarios,
    }


def scenario(sid, metrics):
    return {"id": sid, "name": sid, "unit": "ms",
            "sample_count": 0, "metrics": metrics, "samples": []}


FLUTTER = report("flutter", [
    scenario("L1", {"p50": 9.5, "p95": 18.25, "dropped": 2}),
    scenario("L4", {"mb_per_s": 8.0}),
])
NATIVE = report("native", [
    scenario("L1", {"p50": 5.0, "p95": None}),
])


class BenchTableTests(unittest.TestCase):
    def test_merges_both_sides(self):
        out = bench_table.render([FLUTTER, NATIVE])
        self.assertIn("| L1 | p50 | 9.5 | 5 |", out)
        self.assertIn("| L4 | mb_per_s | 8 | — |", out)

    def test_missing_scenario_is_dash_not_zero(self):
        out = bench_table.render([FLUTTER, NATIVE])
        self.assertIn("| L4 |", out)
        self.assertIn("—", out)
        self.assertNotIn("| L4 | mb_per_s | 8 | 0 |", out)

    def test_null_metric_is_dash_not_zero(self):
        out = bench_table.render([FLUTTER, NATIVE])
        self.assertIn("| L1 | p95 | 18.25 | — |", out)

    def test_missing_side_entirely(self):
        out = bench_table.render([FLUTTER])
        self.assertIn("| L1 | p50 | 9.5 | — |", out)

    def test_metric_union_includes_one_sided_metrics(self):
        out = bench_table.render([FLUTTER, NATIVE])
        self.assertIn("| L1 | dropped | 2 | — |", out)

    def test_bad_schema_rejected(self):
        bad = dict(FLUTTER, schema="shinphony.term-bench.v2")
        with self.assertRaises(ValueError):
            bench_table.render([bad])

    def test_loads_files_and_dirs(self):
        with tempfile.TemporaryDirectory() as td:
            root = pathlib.Path(td)
            (root / "flutter.json").write_text(json.dumps(FLUTTER))
            sub = root / "native"
            sub.mkdir()
            (sub / "native.json").write_text(json.dumps(NATIVE))
            out = bench_table.render(bench_table.load([str(root)]))
            self.assertIn("| L1 | p50 | 9.5 | 5 |", out)

    def test_header_lists_both_apps(self):
        out = bench_table.render([FLUTTER, NATIVE])
        self.assertTrue(out.startswith("| scenario | metric | flutter | native |"))


if __name__ == "__main__":
    unittest.main()
