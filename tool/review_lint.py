#!/usr/bin/env python3
"""Review lint: pitfalls we have hit before, one rule each.

Rules and their background are in docs/review_rules.md. Every rule can run on
its own:

    python3 tool/review_lint.py            # all rules
    python3 tool/review_lint.py R33 NR01   # selected rules
    python3 tool/review_lint.py --list     # rule ids and titles

A finding can be accepted on its line (or the line above) with
`// review-lint: allow NR01 <reason>`. Exit status 1 when anything is found.
"""

from __future__ import annotations

import hashlib
import json
import pathlib
import re
import subprocess
import sys

ROOT = pathlib.Path(__file__).resolve().parent.parent
RULES: dict[str, tuple[str, object]] = {}
WARN_ONLY: set[str] = set()

RELEASE_ARCHIVE_RECORD = "docs/release_archive_checks.md"


def rule(rule_id: str, title: str):
    def register(fn):
        RULES[rule_id] = (title, fn)
        return fn

    return register


def second_ghostty_findings(defined: dict[str, list[str]]) -> list[str]:
    out = []
    for archive, symbols in sorted(defined.items()):
        if archive.startswith("native/ghostty_vt/"):
            continue
        ghostty = sorted(s for s in symbols if s.removeprefix("_").startswith("ghostty_"))
        if ghostty:
            out.append(
                f"{archive}: defines {len(ghostty)} ghostty_* symbols ({ghostty[0]}, ...); "
                "link libghostty-vt from native/ghostty_vt instead"
            )
    return out


@rule(
    "R33",
    "One Ghostty copy: only native/ghostty_vt archives define ghostty_* symbols",
)
def r33():
    defined: dict[str, list[str]] = {}
    for path in sorted((ROOT / "native").rglob("*.a")):
        try:
            result = subprocess.run(["nm", "-gU", str(path)], capture_output=True, text=True, check=True)
        except (OSError, subprocess.CalledProcessError):
            continue
        defined[str(path.relative_to(ROOT))] = [
            line.split()[-1] for line in result.stdout.splitlines() if len(line.split()) == 3
        ]
    return second_ghostty_findings(defined)


def native_dependency_findings(diff: str) -> list[str]:
    """Native dependencies a diff adds (SwiftPM packages, project package
    references, CocoaPods pods and podspec dependencies), unless the same diff
    records a release archive build in RELEASE_ARCHIVE_RECORD (M103)."""
    found = []
    recorded = False
    path = ""
    for line in diff.splitlines():
        if line.startswith("+++ "):
            path = line[4:].removeprefix("b/")
            continue
        if not line.startswith("+") or line.startswith("+++"):
            continue
        added = line[1:]
        if path == RELEASE_ARCHIVE_RECORD and added.strip():
            recorded = True
            continue
        name = pathlib.PurePosixPath(path).name
        dependency = (
            (
                name == "Package.swift"
                and (".package(" in added or ".binaryTarget(" in added)
                and not (
                    path.startswith("native-ios/Packages/")
                    and re.search(r'\.package\(\s*path:\s*"\.\./[A-Za-z0-9_]+"\s*\)', added)
                )
            )
            or (name == "Package.resolved" and '"identity"' in added)
            or (name == "project.pbxproj" and "XCRemoteSwiftPackageReference" in added)
            or (name == "Podfile" and re.match(r"\s*pod\s+['\"]", added))
            or (name == "Podfile.lock" and re.match(r"  - [A-Za-z0-9_+./-]+ \(", added))
            or (name.endswith(".podspec") and re.search(r"\.dependency\s+['\"]", added))
        )
        if dependency:
            found.append(f"{path}: adds a native dependency: {added.strip()}")
    if recorded or not found:
        return []
    return found + [
        f"no release archive build recorded: add a line to {RELEASE_ARCHIVE_RECORD} "
        "(date, branch, dependencies, archive command, result) after a signed release archive succeeds"
    ]


def _swift_binary_target_blocks(text: str) -> list[str]:
    blocks = []
    for match in re.finditer(r"\.binaryTarget\s*\(", text):
        depth = 0
        in_string = False
        escaped = False
        for index in range(match.end() - 1, len(text)):
            char = text[index]
            if in_string:
                if escaped:
                    escaped = False
                elif char == "\\":
                    escaped = True
                elif char == '"':
                    in_string = False
                continue
            if char == '"':
                in_string = True
            elif char == "(":
                depth += 1
            elif char == ")":
                depth -= 1
                if depth == 0:
                    blocks.append(text[match.end():index])
                    break
    return blocks


def native_ios_binary_target_findings(root: pathlib.Path):
    """Every binaryTarget under native-ios/Packages/*/Package.swift, pinned.

    A path target is pinned when a binary-sha256.json in the xcframework's
    directory or an ancestor (up to the repo root) carries sha256 entries for
    files inside it -- Vendor/binary-sha256.json keys are relative to Vendor/,
    native/ghostty_vt and native/rex_snapshot keys to the repo root -- and
    every such entry matches the file on disk. A url target is pinned by a
    64-hex checksum. Returns (findings, checked) with one checked line per
    binaryTarget examined.
    """
    root = pathlib.Path(root)
    packages = root / "native-ios" / "Packages"
    findings: list[str] = []
    checked: list[str] = []
    if not packages.is_dir():
        return findings, checked
    try:
        resolved_root = root.resolve()
    except OSError:
        resolved_root = root
    for manifest in sorted(packages.glob("*/Package.swift")):
        try:
            manifest_rel = str(manifest.relative_to(root))
        except ValueError:
            manifest_rel = str(manifest)
        text = manifest.read_text(encoding="utf-8", errors="replace")
        for block in _swift_binary_target_blocks(text):
            args = dict(re.findall(r'\b(name|path|url|checksum)\s*:\s*"([^"]*)"', block))
            name = args.get("name") or "?"
            label = f"{manifest_rel}: binaryTarget {name}"
            if args.get("url") is not None:
                checksum = args.get("checksum", "")
                if re.fullmatch(r"[0-9a-f]{64}", checksum):
                    checked.append(f"{label} -> {args['url']} (checksum pinned)")
                else:
                    checked.append(f"{label} -> {args['url']} (unpinned)")
                    findings.append(
                        f"{label} -> {args['url']}: unpinned URL binary target: "
                        "needs a 64-hex checksum: for the signed release archive (M103)"
                    )
                continue
            path = args.get("path")
            if not path:
                checked.append(f"{label} (no path or url)")
                findings.append(f"{label}: binaryTarget has neither a path nor a url (M103)")
                continue
            target = manifest.parent / path
            try:
                resolved = target.resolve()
            except OSError:
                resolved = target
            if not resolved.exists():
                checked.append(f"{label} -> {path} (missing)")
                findings.append(f"{label} -> {path}: binary target path does not exist (M103)")
                continue
            entries = []
            ancestor = resolved.parent
            while True:
                pin = ancestor / "binary-sha256.json"
                if pin.is_file():
                    try:
                        pinned = json.loads(pin.read_text(encoding="utf-8"))
                    except (OSError, ValueError):
                        pinned = None
                    if not isinstance(pinned, dict):
                        findings.append(f"{label} -> {path}: pin {pin} is not a JSON object (M103)")
                    else:
                        for key, digest in sorted(pinned.items()):
                            for base in (ancestor, resolved_root):
                                candidate = base / key
                                try:
                                    candidate_resolved = candidate.resolve()
                                except OSError:
                                    candidate_resolved = candidate
                                if candidate_resolved == resolved or resolved in candidate_resolved.parents:
                                    entry = (key, digest, candidate_resolved, pin)
                                    if entry not in entries:
                                        entries.append(entry)
                if ancestor == resolved_root or resolved_root not in ancestor.parents and ancestor != resolved_root:
                    break
                ancestor = ancestor.parent
            if not entries:
                checked.append(f"{label} -> {path} (unpinned)")
                findings.append(
                    f"{label} -> {path}: unpinned binary target: no binary-sha256.json entry covers it; "
                    "pin its SHA-256 in a binary-sha256.json next to the xcframework (or above it, keyed from that directory) (M103)"
                )
                continue
            mismatches = []
            for key, digest, candidate, pin in entries:
                if not isinstance(digest, str) or not re.fullmatch(r"[0-9a-f]{64}", digest):
                    mismatches.append(f"{label} -> {path}: sha256 mismatch for {key}: pin in {pin} is not a 64-hex sha256")
                elif not candidate.is_file():
                    mismatches.append(f"{label} -> {path}: sha256 mismatch for {key}: pinned file is missing ({candidate})")
                else:
                    actual = hashlib.sha256(candidate.read_bytes()).hexdigest()
                    if actual != digest:
                        mismatches.append(
                            f"{label} -> {path}: sha256 mismatch for {key}: pinned {digest} in {pin} but actual {actual}"
                        )
            checked.append(
                f"{label} -> {path} (pinned in {', '.join(sorted({str(e[3]) for e in entries}))}, {len(entries)} sha256 entries checked)"
            )
            findings.extend(mismatches)
    return findings, checked


@rule("R37", "A new native (SwiftPM) dependency needs a recorded release archive build (M103)")
def r37():
    paths = ["apple", "native", "native-ios", RELEASE_ARCHIVE_RECORD]
    try:
        diff = subprocess.run(
            ["git", "diff", "-U0", "origin/main...HEAD", "--", *paths],
            cwd=ROOT,
            capture_output=True,
            text=True,
            check=True,
        ).stdout
        diff += subprocess.run(
            ["git", "diff", "-U0", "HEAD", "--", *paths],
            cwd=ROOT,
            capture_output=True,
            text=True,
            check=True,
        ).stdout
    except (OSError, subprocess.CalledProcessError):
        diff = ""
    findings = native_dependency_findings(diff)
    pinned_findings, checked = native_ios_binary_target_findings(ROOT)
    for item in checked:
        print(f"  R37 native-ios binaryTarget checked: {item}")
    return findings + pinned_findings


@rule("R39", "No tracked file named like an import URI (`dart:ui`, `package:x`) (M110)")
def r39():
    try:
        files = subprocess.run(
            ["git", "ls-files"],
            cwd=ROOT,
            capture_output=True,
            text=True,
            check=True,
        ).stdout.splitlines()
    except (OSError, subprocess.CalledProcessError):
        return []
    stray = [f for f in files if re.match(r"^(dart|package):", f.rsplit("/", 1)[-1])]
    return [f"{f}: stray file named like an import URI (a shell redirect gone wrong); remove it" for f in stray]


def unittest_main_position_findings(files: dict[str, str]) -> list[str]:
    out = []
    for name, text in sorted(files.items()):
        lines = text.splitlines()
        mains = [i for i, line in enumerate(lines) if re.match(r"if __name__ == ['\"]__main__['\"]:", line)]
        if not mains:
            continue
        later = [i for i, line in enumerate(lines) if i > mains[0] and re.match(r"(class|def) ", line)]
        if later:
            out.append(
                f"{name}:{mains[0] + 1}: the __main__ block runs before "
                f"{lines[later[0]].split('(')[0].split(':')[0]} (line {later[0] + 1}) is defined, "
                "so those tests never run as a script"
            )
    return out


@rule("R41", "A Python test file's __main__ block is the last thing in the file (M113)")
def r41():
    files = {}
    for path in sorted(ROOT.glob("tool/**/test_*.py")) + sorted(ROOT.glob("native-ios/**/test_*.py")):
        if "node_modules" in path.parts or ".build" in path.parts:
            continue
        files[str(path.relative_to(ROOT))] = path.read_text(encoding="utf-8", errors="replace")
    return unittest_main_position_findings(files)


import review_lint_native as _review_lint_native  # noqa: E402

_review_lint_native.register(RULES, WARN_ONLY)


def main(argv: list[str]) -> int:
    if "--list" in argv:
        for rule_id, (title, _) in RULES.items():
            print(f"{rule_id}  {title}")
        return 0
    selected = [a.upper() for a in argv if not a.startswith("-")] or list(RULES)
    unknown = [r for r in selected if r not in RULES]
    if unknown:
        print(f"unknown rule(s): {', '.join(unknown)}", file=sys.stderr)
        return 2
    total = 0
    for rule_id in selected:
        title, fn = RULES[rule_id]
        found = fn()
        warn = rule_id in WARN_ONLY
        label = "warning(s)" if warn else "finding(s)"
        status = "ok" if not found else f"{len(found)} {label}"
        print(f"{rule_id} {title}: {status}")
        for item in found:
            print(f"  {item}")
        if not warn:
            total += len(found)
    return 1 if total else 0


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
