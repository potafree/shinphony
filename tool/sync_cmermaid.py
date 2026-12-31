#!/usr/bin/env python3
"""Verify or pull vendored CMermaid sources against UPSTREAM.json.

Usage:
  python3 tool/sync_cmermaid.py --check [--upstream DIR]
  python3 tool/sync_cmermaid.py --pull --upstream DIR

Optional test/override flags:
  --vendor-dir DIR   Override vendor directory (default: native-ios/Packages/ShinMarkdown/Sources/CMermaid)
  --manifest PATH    Override manifest path (default: <vendor-dir>/UPSTREAM.json)
"""
from __future__ import annotations

import argparse
import hashlib
import json
import pathlib
import re
import shutil
import subprocess
import sys

REPO_ROOT = pathlib.Path(__file__).resolve().parent.parent
DEFAULT_VENDOR_DIR = REPO_ROOT / "native-ios" / "Packages" / "ShinMarkdown" / "Sources" / "CMermaid"
EXPECTED_VENDOR_FILES = (
    "include/cmermaid.h",
    "mermaid_internal.h",
    "mermaid_arena.h",
    "mermaid_api.c",
    "mermaid_parser.c",
    "mermaid_layout.c",
    "mermaid_emit.c",
)
COMMIT_RE = re.compile(r"^[0-9a-f]{40}$")
SHA256_RE = re.compile(r"^[0-9a-f]{64}$")


def sha256_file(path: pathlib.Path) -> str:
    h = hashlib.sha256()
    with path.open("rb") as f:
        for chunk in iter(lambda: f.read(65536), b""):
            h.update(chunk)
    return h.hexdigest()


def git_head(repo_dir: pathlib.Path) -> str | None:
    proc = subprocess.run(
        ["git", "-C", str(repo_dir), "rev-parse", "HEAD"],
        capture_output=True,
        text=True,
    )
    if proc.returncode != 0:
        return None
    sha = proc.stdout.strip()
    return sha if COMMIT_RE.match(sha) else None


def load_manifest(manifest_path: pathlib.Path) -> tuple[dict | None, list[str]]:
    errors: list[str] = []
    if not manifest_path.is_file():
        return None, [f"Missing manifest: {manifest_path}"]
    try:
        data = json.loads(manifest_path.read_text(encoding="utf-8"))
    except (OSError, json.JSONDecodeError) as exc:
        return None, [f"Invalid manifest JSON ({manifest_path}): {exc}"]
    if not isinstance(data, dict):
        return None, ["Manifest root must be a JSON object"]
    for key in ("repo", "license", "commit"):
        if not isinstance(data.get(key), str) or not data[key].strip():
            errors.append(f"Manifest missing non-empty string field '{key}'")
    commit = data.get("commit", "")
    if isinstance(commit, str) and commit and not COMMIT_RE.match(commit):
        errors.append(f"Manifest commit is not a 40-char lowercase hex SHA: {commit!r}")
    files = data.get("files")
    if not isinstance(files, dict) or not files:
        errors.append("Manifest missing non-empty 'files' object")
        return data, errors
    missing_entries = [k for k in EXPECTED_VENDOR_FILES if k not in files]
    if missing_entries:
        errors.append(f"Manifest missing canonical file entries: {missing_entries}")
    for vendor_rel, entry in files.items():
        if not isinstance(entry, dict):
            errors.append(f"Manifest entry for '{vendor_rel}' must be an object")
            continue
        up_rel = entry.get("upstream")
        digest = entry.get("sha256")
        if not isinstance(up_rel, str) or not up_rel.strip():
            errors.append(f"Manifest entry '{vendor_rel}' missing 'upstream' path")
        if not isinstance(digest, str) or not SHA256_RE.match(digest):
            errors.append(f"Manifest entry '{vendor_rel}' has invalid 'sha256': {digest!r}")
    return data, errors


def check(vendor_dir: pathlib.Path, manifest_path: pathlib.Path, upstream_dir: pathlib.Path | None) -> int:
    data, errors = load_manifest(manifest_path)
    if data is None or errors:
        for err in errors:
            print(f"FAIL: {err}", file=sys.stderr)
        return 1

    files = data["files"]
    checked = 0
    for vendor_rel, entry in sorted(files.items()):
        vendor_file = vendor_dir / vendor_rel
        expected_sha = entry["sha256"]
        if not vendor_file.is_file():
            errors.append(f"Missing vendored file: {vendor_rel}")
            continue
        actual_sha = sha256_file(vendor_file)
        if actual_sha != expected_sha:
            errors.append(
                f"SHA-256 mismatch for vendored '{vendor_rel}': expected {expected_sha}, got {actual_sha}"
            )
        checked += 1

    if upstream_dir is not None:
        if not upstream_dir.is_dir():
            errors.append(f"Upstream directory does not exist: {upstream_dir}")
        else:
            up_commit = git_head(upstream_dir)
            if up_commit is None:
                errors.append(f"Unable to resolve git HEAD commit in upstream: {upstream_dir}")
            elif up_commit != data["commit"]:
                errors.append(
                    f"Upstream commit drift: manifest pins {data['commit']}, upstream HEAD is {up_commit}"
                )
            for vendor_rel, entry in sorted(files.items()):
                vendor_file = vendor_dir / vendor_rel
                up_rel = entry["upstream"]
                up_file = upstream_dir / up_rel
                if not up_file.is_file():
                    errors.append(f"Missing upstream file: {up_rel} (mapped to {vendor_rel})")
                    continue
                up_sha = sha256_file(up_file)
                if up_sha != entry["sha256"]:
                    errors.append(
                        f"Upstream SHA-256 drift for '{vendor_rel}' ({up_rel}): "
                        f"manifest {entry['sha256']}, upstream {up_sha}"
                    )
                if vendor_file.is_file() and vendor_file.read_bytes() != up_file.read_bytes():
                    errors.append(
                        f"Byte parity mismatch between vendored '{vendor_rel}' and upstream '{up_rel}'"
                    )

    if errors:
        for err in errors:
            print(f"FAIL: {err}", file=sys.stderr)
        return 1

    suffix = f" and upstream {upstream_dir} ({data['commit'][:12]})" if upstream_dir else ""
    print(f"PASS: {checked} CMermaid file(s) match UPSTREAM.json ({data['commit'][:12]}){suffix}.")
    return 0


def pull(vendor_dir: pathlib.Path, manifest_path: pathlib.Path, upstream_dir: pathlib.Path) -> int:
    data, errors = load_manifest(manifest_path)
    if data is None or errors:
        for err in errors:
            print(f"FAIL: {err}", file=sys.stderr)
        return 1
    if not upstream_dir.is_dir():
        print(f"FAIL: Upstream directory does not exist: {upstream_dir}", file=sys.stderr)
        return 1
    up_commit = git_head(upstream_dir)
    if up_commit is None:
        print(f"FAIL: Unable to resolve git HEAD commit in upstream: {upstream_dir}", file=sys.stderr)
        return 1

    files = data["files"]
    for vendor_rel, entry in sorted(files.items()):
        up_file = upstream_dir / entry["upstream"]
        if not up_file.is_file():
            print(f"FAIL: Missing upstream file: {entry['upstream']}", file=sys.stderr)
            return 1

    new_files: dict[str, dict[str, str]] = {}
    for vendor_rel in sorted(files.keys()):
        up_rel = files[vendor_rel]["upstream"]
        up_file = upstream_dir / up_rel
        dst_file = vendor_dir / vendor_rel
        dst_file.parent.mkdir(parents=True, exist_ok=True)
        shutil.copyfile(up_file, dst_file)
        new_files[vendor_rel] = {
            "upstream": up_rel,
            "sha256": sha256_file(dst_file),
        }

    updated = {
        "repo": data["repo"],
        "license": data["license"],
        "commit": up_commit,
        "files": new_files,
    }
    manifest_path.write_text(json.dumps(updated, indent=2) + "\n", encoding="utf-8")
    print(f"PULLED: {len(new_files)} CMermaid file(s) from {upstream_dir} at {up_commit[:12]}.")
    return 0


def main(argv: list[str] | None = None) -> int:
    parser = argparse.ArgumentParser(description="Verify or sync vendored CMermaid sources.")
    mode = parser.add_mutually_exclusive_group()
    mode.add_argument("--check", action="store_true", help="Verify vendored files against UPSTREAM.json (default).")
    mode.add_argument("--pull", action="store_true", help="Pull mapped files from --upstream and update UPSTREAM.json.")
    parser.add_argument("--upstream", type=pathlib.Path, help="Path to local cmermaid upstream checkout.")
    parser.add_argument("--vendor-dir", type=pathlib.Path, default=DEFAULT_VENDOR_DIR)
    parser.add_argument("--manifest", type=pathlib.Path, default=None)
    args = parser.parse_args(argv)

    vendor_dir = args.vendor_dir.resolve()
    manifest_path = (args.manifest if args.manifest is not None else vendor_dir / "UPSTREAM.json").resolve()
    upstream_dir = args.upstream.resolve() if args.upstream is not None else None

    if args.pull:
        if upstream_dir is None:
            print("FAIL: --pull requires --upstream <dir>", file=sys.stderr)
            return 2
        return pull(vendor_dir, manifest_path, upstream_dir)
    return check(vendor_dir, manifest_path, upstream_dir)


if __name__ == "__main__":
    raise SystemExit(main())
