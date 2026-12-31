#!/usr/bin/env python3
"""Unit tests for tool/sync_cmermaid.py."""
from __future__ import annotations

import hashlib
import json
import pathlib
import subprocess
import sys
import tempfile
import unittest

REPO_ROOT = pathlib.Path(__file__).resolve().parent.parent
SYNC_SCRIPT = REPO_ROOT / "tool" / "sync_cmermaid.py"

FILE_MAP = {
    "include/cmermaid.h": "include/cmermaid.h",
    "mermaid_internal.h": "src/mermaid_internal.h",
    "mermaid_arena.h": "src/mermaid_arena.h",
    "mermaid_api.c": "src/mermaid_api.c",
    "mermaid_parser.c": "src/mermaid_parser.c",
    "mermaid_layout.c": "src/mermaid_layout.c",
    "mermaid_emit.c": "src/mermaid_emit.c",
}


def sha256_bytes(data: bytes) -> str:
    return hashlib.sha256(data).hexdigest()


def init_git_repo(path: pathlib.Path, files: dict[str, bytes], msg: str = "init") -> str:
    if not (path / ".git").exists():
        subprocess.run(["git", "init", "-b", "main", str(path)], check=True, capture_output=True)
        subprocess.run(["git", "-C", str(path), "config", "user.name", "Test User"], check=True)
        subprocess.run(["git", "-C", str(path), "config", "user.email", "test@example.invalid"], check=True)
    for rel, content in files.items():
        dst = path / rel
        dst.parent.mkdir(parents=True, exist_ok=True)
        dst.write_bytes(content)
    subprocess.run(["git", "-C", str(path), "add", "."], check=True, capture_output=True)
    subprocess.run(["git", "-C", str(path), "commit", "-m", msg], check=True, capture_output=True)
    return subprocess.run(
        ["git", "-C", str(path), "rev-parse", "HEAD"], check=True, capture_output=True, text=True
    ).stdout.strip()


def run_sync(*args: str) -> subprocess.CompletedProcess[str]:
    return subprocess.run(
        [sys.executable, str(SYNC_SCRIPT), *args],
        capture_output=True,
        text=True,
    )


class SyncCMermaidTests(unittest.TestCase):
    def setUp(self) -> None:
        self.tmp = tempfile.TemporaryDirectory(prefix="cmermaid-sync-test-")
        self.root = pathlib.Path(self.tmp.name)
        self.upstream = self.root / "upstream"
        self.vendor = self.root / "vendor"
        self.manifest = self.vendor / "UPSTREAM.json"
        self.payload = {
            rel_up: f"// fixture for {rel_vendor}\n".encode("utf-8")
            for rel_vendor, rel_up in FILE_MAP.items()
        }
        self.commit = init_git_repo(self.upstream, self.payload, "initial upstream")
        for rel_vendor, rel_up in FILE_MAP.items():
            dst = self.vendor / rel_vendor
            dst.parent.mkdir(parents=True, exist_ok=True)
            dst.write_bytes(self.payload[rel_up])
        manifest_data = {
            "repo": "https://github.com/potafree/cmermaid",
            "license": "MPL-2.0",
            "commit": self.commit,
            "files": {
                rel_vendor: {
                    "upstream": rel_up,
                    "sha256": sha256_bytes(self.payload[rel_up]),
                }
                for rel_vendor, rel_up in FILE_MAP.items()
            },
        }
        self.manifest.write_text(json.dumps(manifest_data, indent=2) + "\n", encoding="utf-8")

    def tearDown(self) -> None:
        self.tmp.cleanup()

    def test_check_passes_when_matching(self) -> None:
        res = run_sync("--check", "--vendor-dir", str(self.vendor), "--manifest", str(self.manifest))
        self.assertEqual(res.returncode, 0, res.stderr + res.stdout)

    def test_check_with_upstream_passes_when_matching(self) -> None:
        res = run_sync(
            "--check",
            "--vendor-dir", str(self.vendor),
            "--manifest", str(self.manifest),
            "--upstream", str(self.upstream),
        )
        self.assertEqual(res.returncode, 0, res.stderr + res.stdout)

    def test_check_detects_tampered_vendor_file(self) -> None:
        (self.vendor / "mermaid_api.c").write_bytes(b"// tampered\n")
        res = run_sync("--check", "--vendor-dir", str(self.vendor), "--manifest", str(self.manifest))
        self.assertNotEqual(res.returncode, 0)
        self.assertIn("mermaid_api.c", res.stderr + res.stdout)

    def test_check_detects_missing_vendor_file(self) -> None:
        (self.vendor / "mermaid_emit.c").unlink()
        res = run_sync("--check", "--vendor-dir", str(self.vendor), "--manifest", str(self.manifest))
        self.assertNotEqual(res.returncode, 0)
        self.assertIn("mermaid_emit.c", res.stderr + res.stdout)

    def test_check_detects_upstream_content_drift(self) -> None:
        (self.upstream / "src/mermaid_layout.c").write_bytes(b"// upstream drift\n")
        res = run_sync(
            "--check",
            "--vendor-dir", str(self.vendor),
            "--manifest", str(self.manifest),
            "--upstream", str(self.upstream),
        )
        self.assertNotEqual(res.returncode, 0)
        self.assertIn("mermaid_layout.c", res.stderr + res.stdout)

    def test_check_detects_upstream_commit_drift(self) -> None:
        new_commit = init_git_repo(self.upstream, {"README.md": b"bump\n"}, "advance head")
        self.assertNotEqual(new_commit, self.commit)
        res = run_sync(
            "--check",
            "--vendor-dir", str(self.vendor),
            "--manifest", str(self.manifest),
            "--upstream", str(self.upstream),
        )
        self.assertNotEqual(res.returncode, 0)
        self.assertIn("commit", (res.stderr + res.stdout).lower())

    def test_pull_round_trip_updates_files_and_manifest(self) -> None:
        updated = dict(self.payload)
        updated["src/mermaid_parser.c"] = b"// updated parser v2\n"
        new_commit = init_git_repo(self.upstream, updated, "update parser")
        res = run_sync(
            "--pull",
            "--vendor-dir", str(self.vendor),
            "--manifest", str(self.manifest),
            "--upstream", str(self.upstream),
        )
        self.assertEqual(res.returncode, 0, res.stderr + res.stdout)
        self.assertEqual((self.vendor / "mermaid_parser.c").read_bytes(), b"// updated parser v2\n")
        data = json.loads(self.manifest.read_text(encoding="utf-8"))
        self.assertEqual(data["commit"], new_commit)
        self.assertEqual(
            data["files"]["mermaid_parser.c"]["sha256"],
            sha256_bytes(b"// updated parser v2\n"),
        )
        check = run_sync(
            "--check",
            "--vendor-dir", str(self.vendor),
            "--manifest", str(self.manifest),
            "--upstream", str(self.upstream),
        )
        self.assertEqual(check.returncode, 0, check.stderr + check.stdout)

    def test_pull_requires_upstream(self) -> None:
        res = run_sync("--pull", "--vendor-dir", str(self.vendor), "--manifest", str(self.manifest))
        self.assertNotEqual(res.returncode, 0)


if __name__ == "__main__":
    unittest.main(verbosity=2)
