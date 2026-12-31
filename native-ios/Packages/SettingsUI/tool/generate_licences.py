#!/usr/bin/env python3
"""Generate SettingsUI's licence catalog (Sources/SettingsUI/General/Licences/licences.json).

Third-party & dual-licensed components shipped in the iOS app:
- vendored C libraries: libssh2 and OpenSSL (sections of
  ``ShinSSH/Vendor/LICENSE.txt``) and libghostty-vt plus the libraries it links
  (sections of ``native/ghostty_vt/LICENSE.txt``), keeping the longest text when
  a library appears more than once;
- MD4C (MIT) from ``ShinMarkdown/Sources/CMarkdown/{README.md,LICENSE.md}``;
- CMermaid (MPL-2.0) from ``ShinMarkdown/Sources/CMermaid/{UPSTREAM.json,LICENSE}``;
- all 4 bundled Nerd Fonts from ``assets/fonts/LICENSES/*.txt``;
- remote SwiftPM packages from a committed ``Package.resolved`` (pins whose
  location is not a local path).
"""
import json
import re
import sys
from pathlib import Path

TOOL_DIR = Path(__file__).resolve()
REPO = TOOL_DIR.parents[4]
NATIVE_IOS = REPO / "native-ios"
OUT = NATIVE_IOS / "Packages" / "SettingsUI" / "Sources" / "SettingsUI" / "General" / "Licences" / "licences.json"
RESOLVED_CANDIDATES = [
    NATIVE_IOS / "Package.resolved",
    NATIVE_IOS / "Shinphony.xcodeproj" / "project.xcworkspace" / "xcshareddata" / "swiftpm" / "Package.resolved",
    NATIVE_IOS / "App" / "Shinphony.xcodeproj" / "project.xcworkspace" / "xcshareddata" / "swiftpm" / "Package.resolved",
]

BUNDLED_FONTS = [
    ("FiraCode Nerd Font", "OFL-1.1", "FiraCode-OFL-1.1.txt"),
    ("Hack Nerd Font", "MIT / Bitstream Vera", "Hack-MIT-BitstreamVera.txt"),
    ("JetBrains Mono Nerd Font", "OFL-1.1", "JetBrainsMono-OFL-1.1.txt"),
    ("MesloLGS Nerd Font", "Apache-2.0 / DejaVu / MIT", "MesloLGS-BitstreamVera-DejaVu-MIT.txt"),
]


def vendored_sections(path, header_pattern):
    text = path.read_text(encoding="utf-8", errors="replace")
    sections = []
    matches = list(re.finditer(header_pattern, text, re.MULTILINE))
    for i, match in enumerate(matches):
        header = match.group(1).strip()
        start = match.end()
        end = matches[i + 1].start() if i + 1 < len(matches) else len(text)
        body = text[start:end].strip()
        body = re.sub(r"^=+\s*$", "", body, flags=re.MULTILINE).strip()
        version_match = re.search(r"\s(\d[^\s)]*)", header)
        sections.append({
            "name": header.split()[0],
            "version": version_match.group(1) if version_match else None,
            "text": body,
        })
    return sections


def ssh_sections():
    vendor = NATIVE_IOS / "Packages" / "ShinSSH" / "Vendor" / "LICENSE.txt"
    text = vendor.read_text(encoding="utf-8", errors="replace")
    sections = []
    chunks = re.split(r"^=+\s*$", text, flags=re.MULTILINE)
    for index, chunk in enumerate(chunks[:-1]):
        lines = [line for line in chunk.splitlines() if line.strip()]
        if not lines or "(" not in lines[0] or len(lines) > 2:
            continue
        if len(lines) == 2 and not lines[1].strip().startswith("http"):
            continue
        header = lines[0].strip()
        version_match = re.search(r"\s(\d[^\s)]*)", header)
        sections.append({
            "name": header.split()[0],
            "version": version_match.group(1) if version_match else None,
            "text": chunks[index + 1].strip(),
        })
    return sections


def markdown_and_mermaid_sections():
    entries = []
    cmarkdown = NATIVE_IOS / "Packages" / "ShinMarkdown" / "Sources" / "CMarkdown"
    md_readme = (cmarkdown / "README.md").read_text(encoding="utf-8", errors="replace")
    md_commit = re.search(r"\b([0-9a-f]{7,40})\b", md_readme)
    md_license = (cmarkdown / "LICENSE.md").read_text(encoding="utf-8", errors="replace").strip()
    entries.append({
        "name": "md4c",
        "version": md_commit.group(1)[:7] if md_commit else None,
        "text": md_license,
    })

    cmermaid = NATIVE_IOS / "Packages" / "ShinMarkdown" / "Sources" / "CMermaid"
    upstream = json.loads((cmermaid / "UPSTREAM.json").read_text(encoding="utf-8"))
    cm_commit = str(upstream.get("commit", ""))[:7] or None
    cm_license = (cmermaid / "LICENSE").read_text(encoding="utf-8", errors="replace").strip()
    cm_header = (
        "CMermaid (https://github.com/potafree/cmermaid)\n"
        "Copyright (c) 2026 Potafree LLC\n"
        "SPDX-License-Identifier: MPL-2.0\n\n"
    )
    entries.append({
        "name": "CMermaid",
        "version": cm_commit,
        "text": cm_header + cm_license,
    })
    return entries


def font_sections():
    lic_dir = REPO / "assets" / "fonts" / "LICENSES"
    entries = []
    for name, version, filename in BUNDLED_FONTS:
        path = lic_dir / filename
        entries.append({
            "name": name,
            "version": version,
            "text": path.read_text(encoding="utf-8", errors="replace").strip(),
        })
    return entries


def remote_pins():
    entries = {}
    for path in RESOLVED_CANDIDATES:
        if not path.exists():
            continue
        resolved = json.loads(path.read_text(encoding="utf-8"))
        for pin in resolved.get("pins", []):
            location = pin.get("location", "")
            if "://" not in location:
                continue
            identity = pin.get("identity", "")
            state = pin.get("state", {})
            version = state.get("version")
            entries[identity.lower()] = {
                "name": identity,
                "version": version,
                "text": (
                    f"{identity}\n{location}\n\n"
                    "Licence text for this remote SwiftPM dependency is not bundled "
                    "in the repository; add its full licence text to this catalog "
                    "before shipping.\n"
                ),
            }
    return entries


def main():
    entries = {}

    def add(entry):
        existing = entries.get(entry["name"].lower())
        if existing is None or len(entry["text"]) > len(existing["text"]):
            entries[entry["name"].lower()] = entry

    for entry in ssh_sections():
        add(entry)
    for entry in vendored_sections(REPO / "native" / "ghostty_vt" / "LICENSE.txt", r"^===== (.+?) =====$"):
        add(entry)
    for entry in markdown_and_mermaid_sections():
        add(entry)
    for entry in font_sections():
        add(entry)
    for key, entry in remote_pins().items():
        if key not in entries:
            entries[key] = entry

    ordered = sorted(entries.values(), key=lambda e: e["name"].lower())
    OUT.parent.mkdir(parents=True, exist_ok=True)
    OUT.write_text(json.dumps(ordered, ensure_ascii=False, indent=1) + "\n", encoding="utf-8")
    print(f"wrote {len(ordered)} licence entries to {OUT.relative_to(REPO)}")
    return 0


if __name__ == "__main__":
    sys.exit(main())
