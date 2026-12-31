#!/usr/bin/env python3
"""Monorepo 6-layer scrub gate: nothing private reaches the public repository.

Usage:
  python3 tool/scrub_public.py [--deny FILE] [--exceptions FILE]
                               [--commits RANGE] [--commits-only]
                               [--scan-binaries] [DIR]

Layers enforced:
  1. Private denylist (`SHINPHONY_SCRUB_DENY` / `--deny`). ZERO exceptions
     allowed: denylist hits always fail and matched text is redacted in output.
  2. Secrets & forbidden files (`google-services.json`, `GoogleService-Info.plist`,
     `.env*`, `.p8/.p12/.jks/.keystore/.mobileprovision`, PEM/PuTTY private keys,
     AWS/GitHub/Slack/OpenAI/Google API keys, JWTs).
  3. Personal/volume paths (`/Users/<name>`, `/home/<name>`, `C:\\Users\\<name>`,
     `/Volumes/<name>` where `<name>` is not an approved placeholder).
  4. Non-noreply / non-RFC-2606 emails in source files and commit metadata/bodies.
  5. Private RFC 1918 (`10/8`, `172.16/12`, `192.168/16`), CGNAT/Tailscale
     (`100.64/10`), link-local (`169.254/16`), non-`127.0.0.1` loopback, and
     IPv6 ULA (`fc00::/7`) / link-local (`fe80::/10`) addresses. Allows
     `127.0.0.1`, `0.0.0.0`, `::1`, `::`, RFC 5737 / RFC 3849 doc ranges, and
     CIDR network prefixes ending in `.0/`.
  6. Optional `--scan-binaries`: scans tracked/walked `.a`, `.so`, `.dylib`,
     `.dll`, `.lib`, and `.xcframework/` binary slices for personal/volume paths,
     Google API keys, private IPs, and denylist tokens.

False positives (upstream copyright headers, synthetic test keys, LAN-classifier
tests) may be pinned in `tool/scrub_exceptions.json` keyed by
`(path, sha256, line, rule)`. Any file edit invalidates stale pins. Layer 1
(`denylist`) is strictly non-exemptible.
"""
from __future__ import annotations

import argparse
import base64
import hashlib
import ipaddress
import json
import os
import re
import subprocess
import sys
from pathlib import Path

SKIP_DIRS = {
    ".git",
    "build",
    ".build",
    ".gradle",
    ".kotlin",
    ".cxx",
    ".swiftpm",
    "node_modules",
    ".wrangler",
    "__pycache__",
}
SKIP_TEXT_SUFFIXES = {".cer"}
BINARY_SUFFIXES = {".a", ".so", ".dylib", ".dll", ".lib"}

FORBIDDEN_FILENAMES = {
    "google-services.json",
    "googleservice-info.plist",
}
FORBIDDEN_SUFFIXES = {
    ".p8",
    ".p12",
    ".jks",
    ".keystore",
    ".mobileprovision",
}
ALLOWED_ENV_NAMES = {
    ".env.example",
    ".env.template",
    ".env.sample",
}

DOC_IPV4_RANGES = tuple(
    ipaddress.ip_network(net)
    for net in ("192.0.2.0/24", "198.51.100.0/24", "203.0.113.0/24")
)
PRIVATE_EXTRA_IPV4 = (ipaddress.ip_network("100.64.0.0/10"),)
DOC_IPV6_RANGES = (ipaddress.ip_network("2001:db8::/32"),)
PRIVATE_IPV6_RANGES = (
    ipaddress.ip_network("fc00::/7"),
    ipaddress.ip_network("fe80::/10"),
)

IPV4 = re.compile(r"(?<![\d.])(?:\d{1,3}\.){3}\d{1,3}(?![\d.])")
# Match compressed or full IPv6 literals (e.g. ULA fc00::/7, link-local fe80::/10).
IPV6 = re.compile(
    r"(?<![0-9A-Fa-f:])(?:"
    r"(?:[0-9A-Fa-f]{1,4}:){1,7}:[0-9A-Fa-f:]*"
    r"|(?:[0-9A-Fa-f]{1,4}:){7}[0-9A-Fa-f]{1,4}"
    r"|::[0-9A-Fa-f:]+"
    r")(?![0-9A-Fa-f:])"
)

# Anchored so mid-path segments like `feature/home/HomeScreen.kt` or
# `/System/Volumes/VM` do not falsely match.
PERSONAL_PATH = re.compile(
    r"(?<![A-Za-z0-9._/-])(?:/Users/|/home/|[A-Za-z]:\\{1,2}Users\\{1,2}|/Volumes/)([A-Za-z][A-Za-z0-9_-]*)"
)
BINARY_PERSONAL_PATH = re.compile(
    r"(?<![A-Za-z0-9._/-])(?:/Users/|/Volumes/)([A-Za-z][A-Za-z0-9_-]*)"
)

PLACEHOLDERS = {
    "me",
    "you",
    "u",
    "a",
    "x",
    "alice",
    "bob",
    "carol",
    "alex",
    "deploy",
    "dev",
    "test",
    "tester",
    "user",
    "username",
    "someone",
    "other",
    "first",
    "pi",
    "runner",
    "example",
    "name",
    "shared",
    "public",
    "default",
    "admin",
    "administrator",
    "work",
    "data",
    "external",
    "backup",
}

RESERVED_EMAIL_DOMAIN = re.compile(
    r"(?:\.(?:invalid|test|example|localhost)$|^example\.(?:com|org|net)$)", re.I
)
NOREPLY_EMAIL = re.compile(r"^noreply@|@users\.noreply\.github\.com$", re.I)
IMAGE_SCALE_SUFFIX = re.compile(r"@[23]x\.(?:png|jpg|jpeg|webp|pdf|svg)$", re.I)
SSH_WIRE_PROTOCOL_TOKENS = {
    "posix-rename@openssh.com",
    "direct-streamlocal@openssh.com",
    "keepalive@libssh2.org",
    "keepalive@openssh.com",
    "fstatvfs@openssh.com",
    "statvfs@openssh.com",
    "hardlink@openssh.com",
    "fsync@openssh.com",
    "lsetstat@openssh.com",
    "limits@openssh.com",
    "expand-path@openssh.com",
    "hostkeys-00@openssh.com",
    "hostkeys-prove-00@openssh.com",
    "no-more-sessions@openssh.com",
    "eow@openssh.com",
    "tun@openssh.com",
    "hmac-sha2-256-etm@openssh.com",
    "hmac-sha2-512-etm@openssh.com",
    "umac-128@openssh.com",
    "umac-128-etm@openssh.com",
    "chacha20-poly1305@openssh.com",
    "curve25519-sha256@libssh.org",
}
EMAIL = re.compile(r"\b[A-Za-z0-9._%+-]+@[A-Za-z0-9.-]+\.[A-Za-z]{2,}\b")

PRIVATE_KEY = re.compile(
    r"-----BEGIN [A-Z ]*PRIVATE KEY-----|PuTTY-User-Key-Fil[e]-"
)
PEM_KEY_BLOCK = re.compile(
    r"-----BEGIN ([A-Z0-9 ]*(?:PRIVATE|PUBLIC) KEY)-----(.*?)-----END \1-----",
    re.S,
)
SSH_INLINE_KEY_BLOB = re.compile(
    r"\b(?:ssh-ed25519|ssh-rsa|ecdsa-sha2-nistp(?:256|384|521))[ \t]+([A-Za-z0-9+/]{24,}={0,2})"
)
PRINTABLE_ASCII = re.compile(r"[\x20-\x7e]{4,}")
GOOGLE_API_KEY = re.compile(r"\bAIza[0-9A-Za-z_-]{35}\b")
SECRETS = (
    ("aws-access-key", re.compile(r"\b(?:AKIA|ASIA)[0-9A-Z]{16}\b")),
    ("github-token", re.compile(r"\bgh[pousr]_[A-Za-z0-9]{20,}\b")),
    ("github-pat", re.compile(r"\bgithub_pat_[A-Za-z0-9_]{20,}\b")),
    ("slack-token", re.compile(r"\bxox[abprs]-[A-Za-z0-9-]{10,}\b")),
    ("openai-key", re.compile(r"\bsk-[A-Za-z0-9]{20,}\b")),
    ("google-api-key", GOOGLE_API_KEY),
    ("jwt", re.compile(r"\beyJ[A-Za-z0-9_-]{10,}\.[A-Za-z0-9_-]{10,}\.[A-Za-z0-9_-]{10,}")),
)


class Denylist:
    """Private literals, matched case-insensitively with word/edge boundaries."""

    def __init__(self, entries):
        patterns = []
        for entry in entries:
            entry = entry.strip()
            if not entry or entry.startswith("#"):
                continue
            head = (
                r"(?<![\w.])"
                if entry[0].isdigit()
                else (r"(?<!\w)" if entry[0].isalnum() else "")
            )
            tail = r"(?!\w)" if entry[-1].isalnum() else ""
            patterns.append(head + re.escape(entry) + tail)
        self.count = len(patterns)
        self.regex = re.compile("|".join(patterns), re.I) if patterns else None

    @classmethod
    def load(cls, path):
        """path None: use SHINPHONY_SCRUB_DENY; empty: no denylist."""
        if path is None:
            path = os.environ.get("SHINPHONY_SCRUB_DENY", "")
        if not path:
            return cls([])
        return cls(Path(path).expanduser().read_text(encoding="utf-8").splitlines())

    def __len__(self):
        return self.count

    def hit(self, text):
        return bool(self.regex and self.regex.search(text))


class ExceptionStore:
    """SHA-256-pinned false-positive exceptions. NEVER exempts Layer 1 denylist."""

    def __init__(self, entries: list[dict], errors: list[str] | None = None):
        self.by_path: dict[str, list[dict]] = {}
        self.keys: set[tuple[str, str, int, str]] = set()
        self.errors: list[str] = list(errors or [])
        for idx, item in enumerate(entries):
            if not isinstance(item, dict):
                self.errors.append(f"exceptions[{idx}]: entry must be a JSON object")
                continue
            path = item.get("path")
            sha = item.get("sha256")
            line = item.get("line")
            rule = item.get("rule")
            if rule == "denylist":
                self.errors.append(
                    f"exceptions[{idx}] ({path}): rule 'denylist' is strictly non-exemptible"
                )
                continue
            if (
                not isinstance(path, str)
                or not path
                or not isinstance(sha, str)
                or not re.fullmatch(r"[0-9a-f]{64}", sha)
                or not isinstance(line, int)
                or line < 0
                or not isinstance(rule, str)
                or not rule
            ):
                self.errors.append(f"exceptions[{idx}]: malformed exception entry")
                continue
            self.by_path.setdefault(path, []).append(item)
            self.keys.add((path, sha, line, rule))

    @classmethod
    def load(cls, path: Path | None) -> "ExceptionStore":
        if path is None:
            return cls([])
        if not path.is_file():
            return cls([], [f"exceptions file not found: {path}"])
        try:
            data = json.loads(path.read_text(encoding="utf-8"))
        except (OSError, json.JSONDecodeError) as exc:
            return cls([], [f"invalid exceptions JSON ({path}): {exc}"])
        if not isinstance(data, dict) or data.get("version") != 1 or not isinstance(data.get("exceptions"), list):
            return cls([], [f"invalid exceptions schema in {path}"])
        return cls(data["exceptions"])

    def is_allowed(self, rel_path: str, file_sha256: str, line: int, rule: str) -> bool:
        if rule == "denylist":
            return False
        return (rel_path, file_sha256, line, rule) in self.keys

    def stale_findings(self, root: Path) -> list[tuple[str, int, str, str]]:
        """Fail closed when a pinned file exists under root with a changed SHA-256."""
        stale = []
        for rel_path, items in sorted(self.by_path.items()):
            full = root / rel_path
            if not full.is_file():
                continue
            actual = sha256_bytes(full.read_bytes())
            for item in items:
                if item["sha256"] != actual:
                    stale.append((
                        rel_path,
                        item["line"],
                        "stale-exception",
                        f"pinned sha256 {item['sha256'][:12]} != actual {actual[:12]} for rule '{item['rule']}'",
                    ))
                    break
        return stale


def sha256_bytes(data: bytes) -> str:
    return hashlib.sha256(data).hexdigest()


def is_forbidden_file(path: Path) -> bool:
    lower = path.name.lower()
    if lower in FORBIDDEN_FILENAMES:
        return True
    if lower in ALLOWED_ENV_NAMES:
        return False
    if lower == ".env" or lower.startswith(".env."):
        return True
    if path.suffix.lower() in FORBIDDEN_SUFFIXES:
        return True
    return False


def is_binary_target(rel_path: str, path: Path) -> bool:
    if path.suffix.lower() in BINARY_SUFFIXES:
        return True
    if ".xcframework/" in rel_path and path.suffix == "" and path.name != "Info.plist":
        try:
            head = path.read_bytes()[:8]
        except OSError:
            return False
        # Mach-O, fat binary, or ar archive magic bytes.
        return (
            head.startswith(b"!<arch>\n")
            or head[:4] in (b"\xca\xfe\xba\xbe", b"\xbe\xba\xfe\xca", b"\xcf\xfa\xed\xfe", b"\xfe\xed\xfa\xcf")
        )
    return False


def private_ipv4(text: str, allow_private: bool = False) -> tuple[str, str] | None:
    for match in IPV4.finditer(text):
        value = match.group(0)
        if value in ("127.0.0.1", "0.0.0.0"):
            continue
        try:
            address = ipaddress.ip_address(value)
        except ValueError:
            continue
        if value.endswith(".0") and text[match.end() : match.end() + 1] == "/":
            continue
        if any(address in network for network in DOC_IPV4_RANGES) or allow_private:
            continue
        if (
            address.is_private
            or address.is_loopback
            or address.is_link_local
            or any(address in network for network in PRIVATE_EXTRA_IPV4)
        ):
            return "private-ip", value
    return None


def private_ipv6(text: str, allow_private: bool = False) -> tuple[str, str] | None:
    if allow_private or ":" not in text:
        return None
    for match in IPV6.finditer(text):
        value = match.group(0)
        if value in ("::", "::1"):
            continue
        if value.endswith("::") and text[match.end() : match.end() + 1] == "/":
            continue
        try:
            address = ipaddress.IPv6Address(value)
        except ValueError:
            continue
        if any(address in network for network in DOC_IPV6_RANGES):
            continue
        if any(address in network for network in PRIVATE_IPV6_RANGES):
            return "private-ipv6", value
    return None


def personal_path(line: str, regex=PERSONAL_PATH) -> bool:
    for match in regex.finditer(line):
        if match.group(1).lower() not in PLACEHOLDERS:
            return True
    return False


def is_flagged_email(addr: str) -> bool:
    if IMAGE_SCALE_SUFFIX.search(addr):
        return False
    if addr.lower() in SSH_WIRE_PROTOCOL_TOKENS:
        return False
    if NOREPLY_EMAIL.search(addr):
        return False
    _, _, domain = addr.partition("@")
    if RESERVED_EMAIL_DOMAIN.search(domain):
        return False
    return True


def line_findings(line: str, deny: Denylist, allow_private: bool = False):
    for rule, regex in SECRETS:
        if regex.search(line):
            yield rule
    if PRIVATE_KEY.search(line):
        yield "private-key"
    if deny.hit(line):
        yield "denylist"
    if personal_path(line):
        yield "personal-path"
    if any(is_flagged_email(m.group(0)) for m in EMAIL.finditer(line)):
        yield "email"
    hit4 = private_ipv4(line, allow_private)
    if hit4:
        yield hit4[0]
    hit6 = private_ipv6(line, allow_private)
    if hit6:
        yield hit6[0]


def _decode_b64_payload(raw_body: str) -> bytes:
    cleaned_lines = []
    # Handle escaped \n inside string literals as well as real newlines.
    expanded = raw_body.replace("\\u{2F}", "/").replace("\\u{2f}", "/").replace("\\n", "\n").replace("\\r", "\n")
    for line in expanded.splitlines():
        stripped = line.strip().strip('"\'+,')
        if not stripped or ":" in stripped:
            continue
        cleaned_lines.append(stripped)
    b64 = re.sub(r"[^A-Za-z0-9+/=]", "", "".join(cleaned_lines))
    if len(b64) < 16:
        return b""
    pad = (-len(b64)) % 4
    if pad:
        b64 += "=" * pad
    try:
        return base64.b64decode(b64, validate=False)
    except Exception:
        return b""


def _scan_decoded_key_bytes(
    label: str,
    line_number: int,
    decoded: bytes,
    deny: Denylist,
    exceptions: ExceptionStore | None = None,
    file_sha256: str = "",
) -> list[tuple[str, int, str, str]]:
    if not decoded:
        return []
    findings: list[tuple[str, int, str, str]] = []
    text = decoded.decode("latin-1")
    spans = PRINTABLE_ASCII.findall(text)
    seen_rules: set[str] = set()
    for span in spans:
        if "denylist" not in seen_rules and deny.hit(span):
            seen_rules.add("denylist")
            findings.append((label, line_number, "denylist", "<redacted: denylist match in base64 key body>"))
        if "key-body-personal-path" not in seen_rules and personal_path(span):
            if not (exceptions is not None and file_sha256 and exceptions.is_allowed(label, file_sha256, line_number, "key-body-personal-path")):
                seen_rules.add("key-body-personal-path")
                findings.append((label, line_number, "key-body-personal-path", span))
        if "key-body-email" not in seen_rules and any(is_flagged_email(m.group(0)) for m in EMAIL.finditer(span)):
            if not (exceptions is not None and file_sha256 and exceptions.is_allowed(label, file_sha256, line_number, "key-body-email")):
                seen_rules.add("key-body-email")
                findings.append((label, line_number, "key-body-email", span))
    return findings


def scan_encoded_keys(
    label: str,
    text: str,
    deny: Denylist,
    exceptions: ExceptionStore | None = None,
    file_sha256: str = "",
) -> list[tuple[str, int, str, str]]:
    findings: list[tuple[str, int, str, str]] = []
    for match in PEM_KEY_BLOCK.finditer(text):
        line_number = text.count("\n", 0, match.start()) + 1
        decoded = _decode_b64_payload(match.group(2))
        findings.extend(_scan_decoded_key_bytes(label, line_number, decoded, deny, exceptions, file_sha256))
    for match in SSH_INLINE_KEY_BLOB.finditer(text):
        line_number = text.count("\n", 0, match.start()) + 1
        decoded = _decode_b64_payload(match.group(1))
        findings.extend(_scan_decoded_key_bytes(label, line_number, decoded, deny, exceptions, file_sha256))
    return findings


def scan_text(
    label: str,
    text: str,
    deny: Denylist,
    allow_private: bool = False,
    exceptions: ExceptionStore | None = None,
    file_sha256: str = "",
) -> list[tuple[str, int, str, str]]:
    findings = []
    for number, line in enumerate(text.splitlines(), 1):
        for rule in line_findings(line, deny, allow_private):
            if exceptions is not None and file_sha256 and exceptions.is_allowed(label, file_sha256, number, rule):
                continue
            display = "<redacted: denylist match>" if rule == "denylist" else line.strip()
            findings.append((label, number, rule, display))
    findings.extend(scan_encoded_keys(label, text, deny, exceptions, file_sha256))
    return findings


def scan_binary(rel_path: str, data: bytes, deny: Denylist) -> list[tuple[str, int, str, str]]:
    findings = []
    text = data.decode("latin-1")
    if deny.hit(text):
        findings.append((rel_path, 0, "denylist", "<redacted: denylist match in binary>"))
    for match in BINARY_PERSONAL_PATH.finditer(text):
        if match.group(1).lower() not in PLACEHOLDERS:
            findings.append((rel_path, 0, "binary-personal-path", match.group(0)))
            break
    key_match = GOOGLE_API_KEY.search(text)
    if key_match:
        findings.append((rel_path, 0, "binary-google-api-key", "<redacted: google-api-key in binary>"))
    ip_hit = private_ipv4(text, allow_private=False)
    if ip_hit:
        findings.append((rel_path, 0, "binary-private-ip", ip_hit[1]))
    return findings


def git_files(root: Path) -> list[Path] | None:
    """Files git would commit under root, or None outside a git work tree."""
    try:
        inside = subprocess.run(
            ["git", "-C", str(root), "rev-parse", "--is-inside-work-tree"],
            capture_output=True,
            text=True,
        )
        if inside.returncode != 0 or inside.stdout.strip() != "true":
            return None
        out = subprocess.run(
            ["git", "-C", str(root), "ls-files", "-z", "--cached", "--others", "--exclude-standard"],
            capture_output=True,
            check=True,
        ).stdout
    except (OSError, subprocess.CalledProcessError):
        return None
    names = {os.fsdecode(n) for n in out.split(b"\0") if n}
    return [root / n for n in sorted(names)]


def walked_files(root: Path):
    for dirpath, dirnames, filenames in os.walk(root):
        dirnames[:] = sorted(d for d in dirnames if d not in SKIP_DIRS)
        for name in sorted(filenames):
            yield Path(dirpath) / name


def iter_candidate_files(root: Path):
    listed = git_files(root)
    for path in listed if listed is not None else walked_files(root):
        try:
            rel = path.relative_to(root)
        except ValueError:
            continue
        if set(rel.parts) & SKIP_DIRS or path.is_symlink() or not path.is_file():
            continue
        yield rel.as_posix(), path


def scan(
    root: Path,
    deny: Denylist | None = None,
    exceptions: ExceptionStore | None = None,
    scan_binaries: bool = False,
) -> tuple[list[tuple[str, int, str, str]], int, int]:
    root = Path(root)
    deny = deny if deny is not None else Denylist([])
    exceptions = exceptions if exceptions is not None else ExceptionStore([])
    findings: list[tuple[str, int, str, str]] = []
    for err in exceptions.errors:
        findings.append(("scrub_exceptions.json", 0, "invalid-exception", err))
    findings.extend(exceptions.stale_findings(root))

    text_scanned = 0
    binaries_scanned = 0

    for rel_path, path in iter_candidate_files(root):
        if is_forbidden_file(path):
            findings.append((rel_path, 0, "forbidden-file", path.name))
            continue
        if scan_binaries and is_binary_target(rel_path, path):
            try:
                data = path.read_bytes()
            except OSError:
                continue
            binaries_scanned += 1
            findings.extend(scan_binary(rel_path, data, deny))
            continue
        if path.suffix in SKIP_TEXT_SUFFIXES:
            continue
        try:
            raw = path.read_bytes()
        except OSError:
            continue
        if b"\0" in raw[:8192]:
            continue
        try:
            text = raw.decode("utf-8")
        except UnicodeDecodeError:
            continue
        text_scanned += 1
        file_sha = sha256_bytes(raw)
        allow_private = path.name.endswith("_test.go")
        findings.extend(scan_text(rel_path, text, deny, allow_private, exceptions, file_sha))

    return findings, text_scanned, binaries_scanned


def scan_commits(repo: Path, revrange: str, deny: Denylist) -> tuple[list[tuple[str, int, str, str]], int]:
    out = subprocess.run(
        ["git", "-C", str(repo), "log", "--format=%H%n%an%n%cn%n<%ae>%n<%ce>%n%B%x00", revrange],
        check=True,
        capture_output=True,
        text=True,
    ).stdout
    findings: list[tuple[str, int, str, str]] = []
    count = 0
    for record in out.split("\0"):
        record = record.strip("\n")
        if not record:
            continue
        count += 1
        sha, _, body = record.partition("\n")
        label = f"commit {sha[:12]}"
        commit_findings = scan_text(label, body, deny)
        findings.extend(commit_findings)
        raw_commit = subprocess.run(
            ["git", "-C", str(repo), "cat-file", "commit", sha],
            check=True,
            capture_output=True,
            text=True,
        ).stdout
        seen = {(rule, text) for _, _, rule, text in commit_findings}
        for item in scan_text(f"{label} (raw)", raw_commit, deny):
            _, _, rule, text = item
            if (rule, text) not in seen:
                seen.add((rule, text))
                findings.append(item)
    return findings, count


def main(argv: list[str] | None = None) -> int:
    parser = argparse.ArgumentParser(
        description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter
    )
    parser.add_argument(
        "dir",
        nargs="?",
        default=str(Path(__file__).resolve().parent.parent),
        help="directory/repo to scan (default: repo root)",
    )
    parser.add_argument("--deny", help="private denylist file (default: $SHINPHONY_SCRUB_DENY)")
    parser.add_argument(
        "--exceptions",
        help="SHA-256-pinned exceptions JSON (default: <dir>/tool/scrub_exceptions.json if present; pass '' to disable)",
    )
    parser.add_argument(
        "--commits",
        metavar="RANGE",
        help="also scan commit author/committer emails and messages in RANGE (e.g. HEAD or A..B)",
    )
    parser.add_argument(
        "--commits-only",
        action="store_true",
        help="scan only --commits without scanning the working tree",
    )
    parser.add_argument(
        "--scan-binaries",
        action="store_true",
        help="Layer 6: scan tracked/walked .a, .so, .dylib, .xcframework binary slices",
    )
    args = parser.parse_args(argv)
    if args.commits_only and not args.commits:
        parser.error("--commits-only requires --commits RANGE")

    root = Path(args.dir)
    if not root.is_dir():
        print(f"not a directory: {root}", file=sys.stderr)
        return 2

    deny = Denylist.load(args.deny)
    note = (
        f"{len(deny)} private denylist entries"
        if len(deny)
        else "no private denylist (general rules only)"
    )

    if args.exceptions is None:
        default_exc = root / "tool" / "scrub_exceptions.json"
        exc_store = ExceptionStore.load(default_exc) if default_exc.is_file() else ExceptionStore([])
    elif args.exceptions == "":
        exc_store = ExceptionStore([])
    else:
        exc_store = ExceptionStore.load(Path(args.exceptions))

    findings: list[tuple[str, int, str, str]] = []
    parts: list[str] = []

    if not args.commits_only:
        tree_findings, text_count, bin_count = scan(
            root, deny=deny, exceptions=exc_store, scan_binaries=args.scan_binaries
        )
        findings.extend(tree_findings)
        parts.append(f"{text_count} text files")
        if args.scan_binaries:
            parts.append(f"{bin_count} binaries")

    if args.commits:
        commit_findings, commit_count = scan_commits(root, args.commits, deny)
        findings.extend(commit_findings)
        parts.append(f"{commit_count} commit(s) [{args.commits}]")

    summary = ", ".join(parts)
    if findings:
        for label, number, rule, line in findings:
            print(f"{label}:{number}: {rule}: {line}")
        print(f"scrub failed: {len(findings)} finding(s) in {summary}; {note}", file=sys.stderr)
        return 1
    print(f"scrub passed: {summary}; {note}")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
