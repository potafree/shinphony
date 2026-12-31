#!/usr/bin/env python3
"""Merge shinphony.term-bench.v1 reports into one markdown table.

Usage: bench_table.py <report.json | dir> [...]

Each input is one app's run (SP-10's Flutter harness or SP-09's
native runner; same schema, tool/term-bench.v1.schema.json). Rows are
one per (scenario, metric); the union of both sides' metrics is
shown, and a missing scenario or a null metric renders "—", never a
fake 0 (the schema's rule, mirrored from tool/remote_screen_bench_table.py).
"""

import json
import pathlib
import sys

SCHEMA = "shinphony.term-bench.v1"
GAP = "—"
PREFERRED = ["p50", "p95", "min", "max", "mean",
             "mb_per_s", "max_heartbeat_lag_ms", "over_budget_fraction"]


def _num(value):
    if value is None:
        return GAP
    if isinstance(value, float) and value == int(value):
        return str(int(value))
    return str(value)


def _ordered(metric_names):
    head = [m for m in PREFERRED if m in metric_names]
    return head + sorted(metric_names - set(head))


def render(reports):
    sides = {}
    for rep in reports:
        if rep.get("schema") != SCHEMA:
            raise ValueError(
                f"unknown schema: {rep.get('schema')!r} (want {SCHEMA})")
        sides[rep["app"]] = {
            s["id"]: s.get("metrics", {}) for s in rep.get("scenarios", [])
        }
    ids = sorted({sid for side in sides.values() for sid in side},
                 key=lambda s: int(s[1:]))
    lines = ["| scenario | metric | flutter | native |",
             "|---|---|---|---|"]
    for sid in ids:
        names = set()
        for side in sides.values():
            names.update(side.get(sid, {}))
        for metric in _ordered(names):
            cells = []
            for app in ("flutter", "native"):
                value = sides.get(app, {}).get(sid, {}).get(metric)
                cells.append(_num(value))
            lines.append(f"| {sid} | {metric} | {cells[0]} | {cells[1]} |")
    return "\n".join(lines) + "\n"


def load(paths):
    reports = []
    for arg in paths:
        p = pathlib.Path(arg)
        files = sorted(p.rglob("*.json")) if p.is_dir() else [p]
        for f in files:
            reports.append(json.loads(f.read_text()))
    return reports


if __name__ == "__main__":
    if len(sys.argv) < 2:
        sys.exit(__doc__)
    sys.stdout.write(render(load(sys.argv[1:])))
