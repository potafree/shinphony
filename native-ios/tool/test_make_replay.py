import hashlib
import pathlib
import struct
import tempfile
import unittest

import make_replay

REPO = pathlib.Path(__file__).resolve().parents[2]
FIXTURES = REPO / "fixtures/ghostty_vt"


def parse(path):
    raw = path.read_bytes()
    head, _, rest = raw.partition(b"\n")
    import json

    header = json.loads(head)
    records = []
    off = 0
    framing = hashlib.sha256()
    while off < len(rest):
        delay, length = struct.unpack_from(">II", rest, off)
        framing.update(rest[off:off + 8 + length])
        records.append((delay, rest[off + 8:off + 8 + length]))
        off += 8 + length
    return header, records, framing.hexdigest()


class MakeReplayTests(unittest.TestCase):
    def generate(self, outdir):
        return make_replay.generate_all(FIXTURES, pathlib.Path(outdir))

    def test_generates_all_seven_replays(self):
        with tempfile.TemporaryDirectory() as td:
            paths = self.generate(td)
            self.assertEqual([p.name for p in paths],
                             [f"R{n}.term-replay" for n in range(1, 8)])
            for p in paths:
                self.assertTrue(p.exists() and p.stat().st_size > 0)

    def test_regeneration_is_byte_identical(self):
        with tempfile.TemporaryDirectory() as a, tempfile.TemporaryDirectory() as b:
            hashes_a = {p.name: hashlib.sha256(p.read_bytes()).hexdigest()
                        for p in self.generate(a)}
            hashes_b = {p.name: hashlib.sha256(p.read_bytes()).hexdigest()
                        for p in self.generate(b)}
            self.assertEqual(hashes_a, hashes_b)

    def test_headers_match_records(self):
        with tempfile.TemporaryDirectory() as td:
            for path in self.generate(td):
                header, records, sha = parse(path)
                self.assertEqual(header["schema"], "shinphony.term-replay.v1")
                self.assertEqual(header["record_count"], len(records))
                self.assertEqual(header["total_bytes"],
                                 sum(len(d) for _, d in records))
                self.assertEqual(header["declared_duration_ms"],
                                 sum(d for d, _ in records))
                self.assertEqual(header["payload_sha256"], sha)
                self.assertGreater(header["columns"], 0)
                self.assertGreater(header["rows"], 0)

    def test_r2_paced_duration_matches_declared(self):
        with tempfile.TemporaryDirectory() as td:
            header, records, _ = parse(self.generate(td)[1])
            self.assertEqual(header["id"], "R2")
            self.assertEqual(header["mode"], "paced")
            total = sum(d for d, _ in records)
            self.assertLessEqual(abs(total - header["declared_duration_ms"]),
                                 0.02 * header["declared_duration_ms"])
            self.assertEqual(total, 10_000)  # 625 chunks x 16 ms

    def test_r5_flood_reaches_20mb_with_zero_delays(self):
        with tempfile.TemporaryDirectory() as td:
            header, records, _ = parse(self.generate(td)[4])
            self.assertEqual(header["mode"], "flood")
            self.assertGreaterEqual(header["total_bytes"], 20_000_000)
            self.assertTrue(all(d == 0 for d, _ in records))
            self.assertEqual(header["declared_duration_ms"], 0)

    def test_r6_has_10000_lines(self):
        with tempfile.TemporaryDirectory() as td:
            _, records, _ = parse(self.generate(td)[5])
            payload = b"".join(d for _, d in records)
            self.assertEqual(payload.count(b"\n"), 10_000)

    def test_r1_is_sixty_seconds_at_30_lines_per_second(self):
        with tempfile.TemporaryDirectory() as td:
            header, records, _ = parse(self.generate(td)[0])
            self.assertEqual(header["declared_duration_ms"], 60_000)
            self.assertEqual(len(records), 1800)


if __name__ == "__main__":
    unittest.main()
