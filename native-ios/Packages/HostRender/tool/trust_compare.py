#!/usr/bin/env python3
"""Compare HostRender trust sets: catalyst (host) vs simulator geometry JSON.

Usage: trust_compare.py <host_dir> <sim_dir> [--json <report.json>]
Verdict: trusted when every reference view's text-baseline deviation <= 1 pt and control-frame deviation <= 2 pt.
"""
import argparse
import json
import sys
from pathlib import Path

VIEWS = ("textRoles", "controls", "groupedList")
BASELINE_LIMIT_PT = 1.0
FRAME_LIMIT_PT = 2.0


def frame_deviation(a, b):
    (ax, ay), (aw, ah) = a
    (bx, by), (bw, bh) = b
    return max(abs(ax - bx), abs(ay - by), abs(aw - bw), abs(ah - bh))


def compare(host_dir, sim_dir):
    host_dir, sim_dir = Path(host_dir), Path(sim_dir)
    problems = []
    views = {v: {"files": 0, "max_baseline_deviation_pt": 0.0, "max_frame_deviation_pt": 0.0,
                 "worst_baseline_id": None, "worst_frame_id": None} for v in VIEWS}
    for host_file in sorted(host_dir.glob("*.json")):
        sim_file = sim_dir / host_file.name
        if not sim_file.exists():
            problems.append(f"{host_file.name}: no simulator counterpart")
            continue
        host = json.loads(host_file.read_text())
        sim = json.loads(sim_file.read_text())
        view = views.setdefault(host["view"], {"files": 0, "max_baseline_deviation_pt": 0.0,
                                               "max_frame_deviation_pt": 0.0, "worst_baseline_id": None,
                                               "worst_frame_id": None})
        view["files"] += 1
        for identifier, h in sorted(host["geometry"].items()):
            s = sim["geometry"].get(identifier)
            if s is None:
                problems.append(f"{host_file.name}: {identifier} missing on simulator")
                continue
            frame = frame_deviation(h["frame"], s["frame"])
            if frame > view["max_frame_deviation_pt"]:
                view["max_frame_deviation_pt"], view["worst_frame_id"] = frame, identifier
            if h.get("baseline") is not None and s.get("baseline") is not None:
                baseline = abs(h["baseline"] - s["baseline"])
                if baseline > view["max_baseline_deviation_pt"]:
                    view["max_baseline_deviation_pt"], view["worst_baseline_id"] = baseline, identifier
    for name in VIEWS:
        if views[name]["files"] == 0:
            problems.append(f"{name}: no geometry files")
    max_baseline = max(v["max_baseline_deviation_pt"] for v in views.values())
    max_frame = max(v["max_frame_deviation_pt"] for v in views.values())
    trusted = not problems and max_baseline <= BASELINE_LIMIT_PT and max_frame <= FRAME_LIMIT_PT
    return {"verdict": "trusted" if trusted else "not trusted", "max_baseline_deviation_pt": max_baseline,
            "max_frame_deviation_pt": max_frame, "baseline_limit_pt": BASELINE_LIMIT_PT,
            "frame_limit_pt": FRAME_LIMIT_PT, "views": views, "problems": problems}


def main(argv=None):
    parser = argparse.ArgumentParser(description=__doc__.splitlines()[0])
    parser.add_argument("host_dir")
    parser.add_argument("sim_dir")
    parser.add_argument("--json")
    args = parser.parse_args(argv)
    report = compare(args.host_dir, args.sim_dir)
    for name, view in report["views"].items():
        print(f"{name}: files={view['files']} baseline={view['max_baseline_deviation_pt']:.2f} pt "
              f"({view['worst_baseline_id']}) frame={view['max_frame_deviation_pt']:.2f} pt ({view['worst_frame_id']})")
    for problem in report["problems"]:
        print(f"problem: {problem}")
    print(f"verdict: {report['verdict']} (baseline <= {BASELINE_LIMIT_PT} pt, frame <= {FRAME_LIMIT_PT} pt)")
    if args.json:
        Path(args.json).write_text(json.dumps(report, indent=2, sort_keys=True))
    return 0 if report["verdict"] == "trusted" else 1


if __name__ == "__main__":
    sys.exit(main())
