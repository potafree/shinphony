#!/usr/bin/env python3
"""Markdown table from remote screen bench runs (iter-20261130-remote-screen).

Usage: remote_screen_bench_table.py <run.json | dir>...
Each JSON is one run written by the lab; the "set" column is the folder it is in
(e.g. results/c-screen-host). Each JSON is one run written by the lab (schema shinphony.remote-screen-bench.v1),
optionally with "ocrAccuracy" merged in by remote_screen_bench_ocr.swift.
"""
import json
import pathlib
import sys

SCHEMA = "shinphony.remote-screen-bench.v1"
HEADER = ("set", "engine", "client", "network", "scene", "first frame ms", "fps",
          "input p50 / p95 ms", "kbit/s", "client CPU %", "OCR")
GAP = "—"


def _latency(run):
    p50, p95, lost = run.get("latencyP50Ms"), run.get("latencyP95Ms"), run.get("latencyLost", 0)
    if p50 is None:
        return GAP
    text = f"{p50} / {p95}"
    return f"{text} ({lost} lost)" if lost else text


def _num(value, fmt):
    return GAP if value is None else format(value, fmt)


def row(run):
    if run.get("schema") != SCHEMA:
        raise ValueError(f"unknown schema: {run.get('schema')!r}")
    ocr = run.get("ocrAccuracy")
    return (
        run.get("_set", GAP), run["engine"], run["client"], run["network"], run["scene"],
        _num(run.get("timeToFirstFrameMs"), "d"),
        _num(run.get("fps"), ".1f"),
        _latency(run),
        _num(run.get("bitrateKbps"), ".0f"),
        _num(run.get("cpuPercent"), ".1f"),
        GAP if ocr is None else f"{ocr * 100:.1f}%",
    )


def render(runs):
    rows = sorted((row(r) for r in runs), key=lambda r: r[:5])
    lines = ["| " + " | ".join(HEADER) + " |", "|" + "---|" * len(HEADER)]
    lines += ["| " + " | ".join(r) + " |" for r in rows]
    return "\n".join(lines) + "\n"


def load(paths):
    runs = []
    for arg in paths:
        p = pathlib.Path(arg)
        files = sorted(p.rglob("*.json")) if p.is_dir() else [p]
        runs += [{**json.loads(f.read_text()), "_set": f.parent.name} for f in files]
    return runs


if __name__ == "__main__":
    if len(sys.argv) < 2:
        sys.exit(__doc__)
    sys.stdout.write(render(load(sys.argv[1:])))
