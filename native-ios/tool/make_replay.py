#!/usr/bin/env python3
"""Generate the R1-R7 `shinphony.term-replay.v1` files (SP-09).

Sources are the existing synthetic fixtures in
fixtures/ghostty_vt/ plus deterministic synthetic lines
for the scrollback sets (spike_plan.md section 4.1). No timestamps and
no randomness: generating twice produces byte-identical files, which
is a done criterion of SP-09 (plan.md section 5).

Format (native-ios/Packages/Sessions/Sources/Sessions/Replay/Replay.swift is
the reader): one JSON header line with sorted keys, then records of
uint32be delay_ms, uint32be length, payload. The header's
payload_sha256 covers the record framing bytes exactly as written;
declared_duration_ms is the sum of the delays (flood = all zero).

  R1 agent       agent_stream.bin lines cycled to 1800 lines at
                 30 lines/s = 60 s (delays share the 1000/30 rounding)
  R2 htop        htop_10s.bin in 625 chunks x 16 ms = the 10 s capture
  R3 vim         vim_edit.bin in 1024-byte chunks, 50 ms apart
  R4 cjk         cjk_emoji.bin lines, 16 ms per line
  R5 flood       agent_stream.bin repeated to >= 20 MB, flood
  R6 scrollback  10_000 synthetic mixed lines, flood
  R7 scroll+stream R6, then R1's pacing for 30 s more

Usage: make_replay.py [--fixtures DIR] [--out DIR]
Default out: native-ios/Packages/Bench/Fixtures/Replays/ (gitignored).
"""

import argparse
import hashlib
import json
import pathlib
import struct
import sys

SCHEMA = "shinphony.term-replay.v1"
COLUMNS = 120
ROWS = 40
MAX_RECORD = 4 * 1024 * 1024


def distribute(total_ms, count):
    """Split total_ms into count integer delays summing exactly to it."""
    return [round((i + 1) * total_ms / count) - round(i * total_ms / count)
            for i in range(count)]


def chunks(data, size):
    return [data[i:i + size] for i in range(0, len(data), size)]


def lines_of(data):
    parts = data.split(b"\n")
    out = [p + b"\n" for p in parts[:-1]]
    if parts[-1]:
        out.append(parts[-1])
    return out


def agent_lines(data, count):
    src = lines_of(data)
    return [src[i % len(src)] for i in range(count)]


def scrollback_lines(count=10_000):
    out = []
    for i in range(count):
        colour = 31 + (i % 7)
        cjk = "中文行" if i % 3 == 0 else "mixed content"
        out.append(
            f"scrollback {i} \x1b[{colour}mcoloured\x1b[0m {cjk} "
            f"detail-{i % 97}\r\n".encode())
    return out


def build_sets(fixtures):
    agent = (fixtures / "agent_stream.bin").read_bytes()
    htop = (fixtures / "htop_10s.bin").read_bytes()
    vim = (fixtures / "vim_edit.bin").read_bytes()
    cjk = (fixtures / "cjk_emoji.bin").read_bytes()

    def paced(payloads, delays):
        return list(zip(delays, payloads))

    r1_delays = distribute(60_000, 1800)
    r1_records = paced(agent_lines(agent, 1800), r1_delays)

    r2_parts = chunks(htop, -(-len(htop) // 625))
    r2_records = paced(r2_parts, distribute(10_000, len(r2_parts)))

    r3_parts = chunks(vim, 1024)
    r3_records = paced(r3_parts, [50] * len(r3_parts))

    r4_parts = lines_of(cjk)
    r4_records = paced(r4_parts, [16] * len(r4_parts))

    flood_parts = []
    total = 0
    while total < 20_000_000:
        flood_parts.append(agent)
        total += len(agent)
    r5_records = [(0, part) for part in chunks(b"".join(flood_parts), 65536)]

    scroll_parts = chunks(b"".join(scrollback_lines()), 100 * 64)
    r6_records = [(0, part) for part in scroll_parts]

    r7_records = list(r6_records)
    r7_records += paced(agent_lines(agent, 900), distribute(30_000, 900))

    return [
        ("R1", "agent", "paced", r1_records,
         "agent_stream.bin lines cycled at 30 lines/s for 60 s"),
        ("R2", "htop", "paced", r2_records,
         "htop_10s.bin in 625 chunks x 16 ms (the 10 s capture)"),
        ("R3", "vim", "paced", r3_records,
         "vim_edit.bin in 1024-byte chunks, 50 ms apart"),
        ("R4", "cjk", "paced", r4_records,
         "cjk_emoji.bin lines, 16 ms each"),
        ("R5", "flood", "flood", r5_records,
         "agent_stream.bin repeated to >= 20 MB, full speed"),
        ("R6", "scrollback", "flood", r6_records,
         "10_000 synthetic mixed lines, then idle"),
        ("R7", "scroll+stream", "paced", r7_records,
         "R6 scrollback, then R1 pacing for 30 s"),
    ]


def serialize(rid, name, mode, records, description):
    assert all(0 < len(d) <= MAX_RECORD for _, d in records)
    if mode == "flood":
        assert all(d == 0 for d, _ in records)
    framing = bytearray()
    for delay, payload in records:
        framing += struct.pack(">II", delay, len(payload)) + payload
    header = {
        "schema": SCHEMA,
        "id": rid,
        "name": name,
        "description": description,
        "source": "fixtures/ghostty_vt (synthetic)",
        "columns": COLUMNS,
        "rows": ROWS,
        "mode": mode,
        "declared_duration_ms": sum(d for d, _ in records),
        "record_count": len(records),
        "total_bytes": sum(len(d) for _, d in records),
        "payload_sha256": hashlib.sha256(bytes(framing)).hexdigest(),
    }
    head = json.dumps(header, sort_keys=True,
                      separators=(",", ":")).encode() + b"\n"
    return head + bytes(framing)


def generate_all(fixtures, outdir):
    outdir = pathlib.Path(outdir)
    outdir.mkdir(parents=True, exist_ok=True)
    paths = []
    for rid, name, mode, records, description in build_sets(pathlib.Path(fixtures)):
        path = outdir / f"{rid}.term-replay"
        path.write_bytes(serialize(rid, name, mode, records, description))
        paths.append(path)
    return paths


def main(argv=None):
    here = pathlib.Path(__file__).resolve()
    repo = here.parents[2]
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument(
        "--fixtures",
        default=str(repo / "fixtures/ghostty_vt"))
    parser.add_argument(
        "--out",
        default=str(repo / "native-ios/Packages/Bench/Fixtures/Replays"))
    args = parser.parse_args(argv)
    for path in generate_all(args.fixtures, args.out):
        digest = hashlib.sha256(path.read_bytes()).hexdigest()
        print(f"{path.name} {path.stat().st_size} bytes sha256={digest}")
    return 0


if __name__ == "__main__":
    sys.exit(main())
