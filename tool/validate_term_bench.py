#!/usr/bin/env python3
"""Validate a shinphony.term-bench.v1 report without a jsonschema install.

Usage: validate_term_bench.py <report.json> [...]

Mirrors the essential constraints of tool/term-bench.v1.schema.json (the
canonical schema, drafted by SP-10 and reused by SP-09): required
top-level keys, schema/app enums, scenario ids L1-L6 unique, and
sample_count == len(samples). Exits non-zero and prints every problem.
"""
import json
import pathlib
import sys

SCHEMA = "shinphony.term-bench.v1"
IDS = {"L1", "L2", "L3", "L4", "L5", "L6"}


def validate(report):
    errors = []
    for key in ("schema", "app", "device", "build", "generated_at", "scenarios"):
        if key not in report:
            errors.append(f"missing top-level key: {key}")
    if errors:
        return errors
    if report["schema"] != SCHEMA:
        errors.append(f"schema must be {SCHEMA}, got {report['schema']!r}")
    if report["app"] not in ("flutter", "native"):
        errors.append(f"app must be flutter|native, got {report['app']!r}")
    device = report["device"]
    if not isinstance(device, dict):
        errors.append("device must be an object")
    else:
        for key in ("model", "os", "os_version"):
            if not isinstance(device.get(key), str) or (key != "os_version" and not device[key]):
                errors.append(f"device.{key} must be a non-empty string")
    scenarios = report["scenarios"]
    if not isinstance(scenarios, list):
        errors.append("scenarios must be an array")
        return errors
    seen = set()
    for i, s in enumerate(scenarios):
        if not isinstance(s, dict):
            errors.append(f"scenarios[{i}] must be an object")
            continue
        if s.get("id") not in IDS:
            errors.append(f"scenarios[{i}].id must be L1..L6, got {s.get('id')!r}")
        elif s["id"] in seen:
            errors.append(f"duplicate scenario id: {s['id']}")
        else:
            seen.add(s["id"])
        samples = s.get("samples")
        if not isinstance(samples, list) or any(not isinstance(x, (int, float)) for x in samples):
            errors.append(f"scenarios[{i}].samples must be an array of numbers")
        elif s.get("sample_count") != len(samples):
            errors.append(
                f"scenarios[{i}].sample_count {s.get('sample_count')} != samples length {len(samples)}"
            )
        if not isinstance(s.get("metrics"), dict):
            errors.append(f"scenarios[{i}].metrics must be an object")
    return errors


if __name__ == "__main__":
    if len(sys.argv) < 2:
        sys.exit(__doc__)
    failed = False
    for arg in sys.argv[1:]:
        report = json.loads(pathlib.Path(arg).read_text())
        errors = validate(report)
        if errors:
            failed = True
            print(f"{arg}: INVALID")
            for e in errors:
                print(f"  - {e}")
        else:
            print(f"{arg}: ok ({report['app']}, {len(report['scenarios'])} scenarios)")
    sys.exit(1 if failed else 0)
