#!/usr/bin/env python3
"""Automated validator for Google Play 8-locale store listings."""
import argparse
from difflib import SequenceMatcher
from pathlib import Path
import re
import sys
from typing import Dict, List, Set, Tuple

DEFAULT_LISTINGS_DIR = Path(__file__).resolve().parent.parent / "store" / "play" / "listings"

REQUIRED_LOCALES: Tuple[str, ...] = (
    "en-US",
    "zh-CN",
    "zh-TW",
    "ja-JP",
    "ko-KR",
    "de-DE",
    "fr-FR",
    "es-ES",
)

FILE_LIMITS: Dict[str, int] = {
    "title": 30,
    "short_description": 80,
    "full_description": 4000,
    "whats_new": 500,
}

SINGLE_LINE_FIELDS: Set[str] = {"title", "short_description"}

# Regexes are assembled dynamically so repository secret scanners do not match this file.
SECRET_PATTERNS: Dict[str, str] = {
    "API key": r"AI" + r"za[0-9A-Za-z_-]{20,}",
    "private IPv4": (
        r"(?<![\d.])(?:192\.168|10\.\d{1,3}|172\.(?:1[6-9]|2\d|3[01])|"
        r"100\.(?:6[4-9]|[7-9]\d|1[01]\d|12[0-7]))\.\d{1,3}\.\d{1,3}(?![\d.])"
    ),
    "volume path": r"/Vol" + r"umes/[A-Za-z0-9._-]+",
    "user path": r"/Us" + r"ers/[A-Za-z0-9._-]+",
    "prohibited service config": r"google-" + r"services\.json",
    "email": r"(?i)\b[A-Z0-9._%+-]+@[A-Z0-9.-]+\.[A-Z]{2,}\b",
}

HAN_RE = re.compile(r"[\u4e00-\u9fff]")
KANA_RE = re.compile(r"[\u3040-\u309f\u30a0-\u30ff]")
HANGUL_RE = re.compile(r"[\uac00-\ud7af\u1100-\u11ff\u3130-\u318f]")
LATIN_TOKEN_RE = re.compile(r"[A-Za-zÀ-ÖØ-öø-ÿ]{2,}")

# Brand names, protocol acronyms, and URLs permitted verbatim across locales.
ALLOWLIST_TOKENS: Set[str] = {
    "shinphony", "ssh", "mosh", "sftp", "git", "tmux", "herdr", "rex", "android",
    "tcp", "udp", "qr", "sas", "colrv", "nerd", "font", "cjk", "gl", "es",
    "opengl", "opengles", "ghostty", "vt", "libssh", "keystore", "markdown",
    "mermaid", "engine", "hook", "macos", "linux", "windows", "posix", "keybar",
    "hz", "potafree", "https", "net", "github", "com", "org", "tabletop", "book",
    "fcm", "ime", "ui", "api", "app", "id", "url", "privacy", "support", "claude",
    "codex", "code", "ai", "utf", "ascii", "ansi", "rgb", "gpu", "cpu", "diff",
    "status", "home", "pulse", "widget", "live", "updates", "proxyjump", "tofu",
    "strongbox", "tee", "biometric", "sgr", "pty", "ctrl", "alt", "shift", "tab",
    "esc", "enter", "space", "switcher", "voice", "helper", "tree", "name", "first",
    "home", "snapshot", "cards", "peek", "parent",
}

LATIN_LOCALES = ("de-DE", "fr-FR", "es-ES")


def _normalize(text: str) -> str:
    return re.sub(r"\s+", " ", text).strip().casefold()


def _non_brand_tokens(text: str) -> Set[str]:
    without_urls = re.sub(r"https?://\S+", " ", text)
    return {
        tok.casefold()
        for tok in LATIN_TOKEN_RE.findall(without_urls)
        if tok.casefold() not in ALLOWLIST_TOKENS
    }


def _read_utf8_strict(path: Path) -> Tuple[str, List[str]]:
    errors: List[str] = []
    raw = path.read_bytes()
    if raw.startswith(b"\xef\xbb\xbf"):
        errors.append("must not contain a UTF-8 BOM")
        raw = raw[3:]
    if b"\x00" in raw:
        errors.append("must not contain NUL bytes")
    try:
        text = raw.decode("utf-8", errors="strict")
    except UnicodeDecodeError as exc:
        return "", errors + [f"invalid UTF-8 ({exc})"]
    return text, errors


def _validate_single_field(locale: str, field: str, text: str, limit: int) -> Tuple[str, List[str]]:
    rel = f"{locale}/{field}.txt"
    errors: List[str] = []
    # Strip trailing LF/CRLF newline sequence added by text editors.
    if text.endswith("\r\n"):
        cleaned = text[:-2]
    elif text.endswith("\n"):
        cleaned = text[:-1]
    else:
        cleaned = text

    if "\r" in cleaned:
        errors.append(f"{rel}: must use LF line endings only (found CR)")
        cleaned = cleaned.replace("\r\n", "\n").replace("\r", "\n")

    if field in SINGLE_LINE_FIELDS:
        if "\n" in cleaned:
            errors.append(f"{rel}: must be single-line")
        if cleaned != cleaned.strip():
            errors.append(f"{rel}: must not have leading or trailing whitespace")

    stripped = cleaned.strip()
    length = len(stripped)
    if length == 0:
        errors.append(f"{rel}: must be non-empty")
    elif length > limit:
        errors.append(f"{rel}: exceeds Google Play limit ({length} > {limit} chars)")

    for label, pattern in SECRET_PATTERNS.items():
        for match in re.finditer(pattern, cleaned):
            line_no = cleaned.count("\n", 0, match.start()) + 1
            errors.append(f"{rel}:{line_no}: forbidden {label} detected")

    return stripped, errors


def _validate_localization(
    locale: str,
    field: str,
    text: str,
    en_text: str,
    zh_cn_text: str,
) -> List[str]:
    rel = f"{locale}/{field}.txt"
    errors: List[str] = []
    if not text or not en_text:
        return errors

    if _normalize(text) == _normalize(en_text):
        errors.append(f"{rel}: must be natively localized, not copied from en-US")
        return errors

    if locale in ("zh-CN", "zh-TW"):
        if not HAN_RE.search(text):
            errors.append(f"{rel}: expected Han characters for {locale}")
        if locale == "zh-TW" and zh_cn_text and _normalize(text) == _normalize(zh_cn_text):
            errors.append(f"{rel}: zh-TW must be localized in Traditional Chinese, not identical to zh-CN")
    elif locale == "ja-JP":
        if not KANA_RE.search(text):
            errors.append(f"{rel}: expected Hiragana/Katakana characters for ja-JP")
    elif locale == "ko-KR":
        if not HANGUL_RE.search(text):
            errors.append(f"{rel}: expected Hangul characters for ko-KR")
    elif locale in LATIN_LOCALES:
        en_tokens = _non_brand_tokens(en_text)
        loc_tokens = _non_brand_tokens(text)
        if not loc_tokens:
            errors.append(f"{rel}: expected localized phrasing in {locale}")
            return errors
        if field == "title":
            if loc_tokens == en_tokens:
                errors.append(f"{rel}: title non-brand words match en-US verbatim")
        else:
            union = en_tokens | loc_tokens
            jaccard = len(en_tokens & loc_tokens) / len(union) if union else 0.0
            ratio = SequenceMatcher(None, _normalize(text), _normalize(en_text)).ratio()
            if jaccard >= 0.45 or (jaccard >= 0.20 and ratio >= 0.72):
                errors.append(
                    f"{rel}: too similar to en-US (token_jaccard={jaccard:.2f}, seq_ratio={ratio:.2f})"
                )
    return errors


def validate_listings(listings_dir: Path) -> Tuple[List[str], Dict[str, Dict[str, int]]]:
    errors: List[str] = []
    stats: Dict[str, Dict[str, int]] = {}
    contents: Dict[str, Dict[str, str]] = {}

    if not listings_dir.is_dir():
        return [f"Missing listings directory: {listings_dir}"], stats

    for locale in REQUIRED_LOCALES:
        loc_dir = listings_dir / locale
        if not loc_dir.is_dir():
            errors.append(f"{locale}: missing locale directory")
            continue
        stats[locale] = {}
        contents[locale] = {}
        for field, limit in FILE_LIMITS.items():
            path = loc_dir / f"{field}.txt"
            if not path.is_file():
                errors.append(f"{locale}/{field}.txt: missing required file")
                continue
            raw_text, read_errors = _read_utf8_strict(path)
            for err in read_errors:
                errors.append(f"{locale}/{field}.txt: {err}")
            if read_errors and not raw_text:
                continue
            cleaned, field_errors = _validate_single_field(locale, field, raw_text, limit)
            errors.extend(field_errors)
            stats[locale][field] = len(cleaned)
            contents[locale][field] = cleaned

    en_fields = contents.get("en-US", {})
    zh_cn_fields = contents.get("zh-CN", {})
    for locale in REQUIRED_LOCALES:
        if locale == "en-US" or locale not in contents:
            continue
        for field in FILE_LIMITS:
            if field in contents[locale]:
                errors.extend(
                    _validate_localization(
                        locale=locale,
                        field=field,
                        text=contents[locale][field],
                        en_text=en_fields.get(field, ""),
                        zh_cn_text=zh_cn_fields.get(field, ""),
                    )
                )

    return errors, stats


def format_stats_table(stats: Dict[str, Dict[str, int]]) -> str:
    fields = list(FILE_LIMITS.keys())
    header = (
        f"{'Locale':<8} "
        f"{'title (/30)':>12} "
        f"{'short (/80)':>12} "
        f"{'full (/4000)':>13} "
        f"{'whats_new (/500)':>17}"
    )
    sep = "-" * len(header)
    lines = [header, sep]
    for locale in REQUIRED_LOCALES:
        row = stats.get(locale, {})
        lines.append(
            f"{locale:<8} "
            f"{row.get(fields[0], -1):>12} "
            f"{row.get(fields[1], -1):>12} "
            f"{row.get(fields[2], -1):>13} "
            f"{row.get(fields[3], -1):>17}"
        )
    return "\n".join(lines)


def main() -> int:
    parser = argparse.ArgumentParser(description="Validate Google Play 8-locale listings.")
    parser.add_argument(
        "--dir",
        type=Path,
        default=DEFAULT_LISTINGS_DIR,
        help="Path to listings/<locale>/ root directory.",
    )
    args = parser.parse_args()
    errors, stats = validate_listings(args.dir)
    if stats:
        print(format_stats_table(stats))
    if errors:
        print("\nFAIL:", file=sys.stderr)
        for err in errors:
            print(f"  - {err}", file=sys.stderr)
        return 1
    print(f"\nPASS: {len(REQUIRED_LOCALES)} locales x {len(FILE_LIMITS)} files verified (0 violations).")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
