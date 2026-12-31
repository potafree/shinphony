#!/usr/bin/env python3
"""Page Map UI Visual Atlas runner, coverage gate, assembler, and retention cleaner (#891).

Usage examples:
  python3 tool/ui_atlas.py --check-coverage
  python3 tool/ui_atlas.py --mode sim --print-command --devices iphone,ipad,duo
  SIM_TEST_ASTRA=1 python3 tool/ui_atlas.py --mode sim --devices iphone,ipad,duo --keep 3
  python3 tool/ui_atlas.py --mode assemble --input-dir build/ui-atlas/20261221-1800-abcdef1 --keep 3
  python3 tool/ui_atlas.py --prune-only --keep 3
"""

from __future__ import annotations

import argparse
import datetime
import hashlib
import html as html_lib
import json
import os
import pathlib
import re
import shlex
import shutil
import struct
import subprocess
import sys
import tempfile

REPO_ROOT = pathlib.Path(__file__).resolve().parent.parent
DEFAULT_PAGE_MAP = REPO_ROOT / "docs" / "ui-atlas" / "page-map.json"
DEFAULT_OUT_ROOT = REPO_ROOT / "build" / "ui-atlas"
UUID_RE = re.compile(r"^[0-9A-Fa-f]{8}-[0-9A-Fa-f]{4}-[0-9A-Fa-f]{4}-[0-9A-Fa-f]{4}-[0-9A-Fa-f]{12}$")
RUN_DIR_RE = re.compile(r"^\d{8}-\d{4}-[0-9a-fA-F]{6,}$")
VC_DECL_RE = re.compile(
    r"^\s*(?:@\w+(?:\([^)]*\))?\s+)*"
    r"(?:(?P<access>public|open|internal|private|fileprivate)\s+)?"
    r"(?:final\s+)?class\s+(?P<name>\w+)\s*:\s*(?P<bases>[^{]+)",
    re.MULTILINE,
)
VC_NAME_SUFFIXES = ("ViewController", "Sheet", "PopoverController", "OverlayController")
VC_BASE_TYPES = (
    "UIViewController",
    "UITableViewController",
    "UICollectionViewController",
    "UINavigationController",
    "UISplitViewController",
)
VC_BASE_RE = re.compile(r"\b(?:" + "|".join(VC_BASE_TYPES) + r")\b")
PUBLIC_VC_RE = VC_DECL_RE

# Minimal 5x7 ASCII bitmap font for deterministic zero-dependency contact sheet headers.
FONT_5X7: dict[str, list[str]] = {
    " ": ["00000", "00000", "00000", "00000", "00000", "00000", "00000"],
    "-": ["00000", "00000", "00000", "11111", "00000", "00000", "00000"],
    "_": ["00000", "00000", "00000", "00000", "00000", "00000", "11111"],
    ".": ["00000", "00000", "00000", "00000", "00000", "01100", "01100"],
    ":": ["00000", "01100", "01100", "00000", "01100", "01100", "00000"],
    "/": ["00001", "00010", "00100", "00100", "01000", "10000", "00000"],
    "(": ["00010", "00100", "01000", "01000", "01000", "00100", "00010"],
    ")": ["01000", "00100", "00010", "00010", "00010", "00100", "01000"],
    "+": ["00000", "00100", "00100", "11111", "00100", "00100", "00000"],
    "&": ["01100", "10010", "10100", "01000", "10101", "10010", "01101"],
    "|": ["00100", "00100", "00100", "00100", "00100", "00100", "00100"],
    "0": ["01110", "10001", "10011", "10101", "11001", "10001", "01110"],
    "1": ["00100", "01100", "00100", "00100", "00100", "00100", "01110"],
    "2": ["01110", "10001", "00001", "00110", "01000", "10000", "11111"],
    "3": ["11110", "00001", "00001", "01110", "00001", "00001", "11110"],
    "4": ["00010", "00110", "01010", "10010", "11111", "00010", "00010"],
    "5": ["11111", "10000", "11110", "00001", "00001", "10001", "01110"],
    "6": ["01110", "10000", "11110", "10001", "10001", "10001", "01110"],
    "7": ["11111", "00001", "00010", "00100", "01000", "01000", "01000"],
    "8": ["01110", "10001", "10001", "01110", "10001", "10001", "01110"],
    "9": ["01110", "10001", "10001", "01111", "00001", "00010", "01100"],
    "A": ["01110", "10001", "10001", "11111", "10001", "10001", "10001"],
    "B": ["11110", "10001", "10001", "11110", "10001", "10001", "11110"],
    "C": ["01110", "10001", "10000", "10000", "10000", "10001", "01110"],
    "D": ["11100", "10010", "10001", "10001", "10001", "10010", "11100"],
    "E": ["11111", "10000", "10000", "11110", "10000", "10000", "11111"],
    "F": ["11111", "10000", "10000", "11110", "10000", "10000", "10000"],
    "G": ["01110", "10001", "10000", "10111", "10001", "10001", "01111"],
    "H": ["10001", "10001", "10001", "11111", "10001", "10001", "10001"],
    "I": ["01110", "00100", "00100", "00100", "00100", "00100", "01110"],
    "J": ["00111", "00010", "00010", "00010", "10010", "10010", "01100"],
    "K": ["10001", "10010", "10100", "11000", "10100", "10010", "10001"],
    "L": ["10000", "10000", "10000", "10000", "10000", "10000", "11111"],
    "M": ["10001", "11011", "10101", "10101", "10001", "10001", "10001"],
    "N": ["10001", "11001", "10101", "10011", "10001", "10001", "10001"],
    "O": ["01110", "10001", "10001", "10001", "10001", "10001", "01110"],
    "P": ["11110", "10001", "10001", "11110", "10000", "10000", "10000"],
    "Q": ["01110", "10001", "10001", "10001", "10101", "10010", "01101"],
    "R": ["11110", "10001", "10001", "11110", "10100", "10010", "10001"],
    "S": ["01111", "10000", "10000", "01110", "00001", "00001", "11110"],
    "T": ["11111", "00100", "00100", "00100", "00100", "00100", "00100"],
    "U": ["10001", "10001", "10001", "10001", "10001", "10001", "01110"],
    "V": ["10001", "10001", "10001", "10001", "10001", "01010", "00100"],
    "W": ["10001", "10001", "10001", "10101", "10101", "11011", "10001"],
    "X": ["10001", "10001", "01010", "00100", "01010", "10001", "10001"],
    "Y": ["10001", "10001", "01010", "00100", "00100", "00100", "00100"],
    "Z": ["11111", "00001", "00010", "00100", "01000", "10000", "11111"],
}


def _scan_swift_file_for_vcs(
    swift_file: pathlib.Path,
    pkg: str,
    repo_root: pathlib.Path,
    exclude_debug_prefix: bool = False,
) -> dict[str, str]:
    found: dict[str, str] = {}
    text = swift_file.read_text(encoding="utf-8", errors="replace")
    rel = swift_file.relative_to(repo_root).as_posix()
    for match in VC_DECL_RE.finditer(text):
        access = match.group("access") or "internal"
        if access in ("private", "fileprivate"):
            continue
        name = match.group("name")
        if exclude_debug_prefix and name.startswith("Debug"):
            continue
        bases = match.group("bases")
        if name.endswith(VC_NAME_SUFFIXES) or VC_BASE_RE.search(bases):
            found[f"{pkg}.{name}"] = rel
    return found


def discover_vcs(repo_root: pathlib.Path) -> dict[str, str]:
    """Scan native-ios/Packages/*/Sources/**/*.swift and native-ios/App/*.swift for UIViewController subclasses.

    Detects public, open, and internal *ViewController, *Sheet, *PopoverController, *OverlayController,
    and direct UIViewController/UITableViewController/UICollectionViewController/UINavigationController/
    UISplitViewController subclasses, excluding Debug* app harnesses and private/fileprivate helpers.
    """
    found: dict[str, str] = {}
    packages_dir = repo_root / "native-ios" / "Packages"
    if packages_dir.is_dir():
        for pkg_dir in sorted(packages_dir.iterdir()):
            sources_dir = pkg_dir / "Sources"
            if not sources_dir.is_dir():
                continue
            pkg = pkg_dir.name
            for swift_file in sorted(sources_dir.rglob("*.swift")):
                found.update(_scan_swift_file_for_vcs(swift_file, pkg, repo_root))

    app_dir = repo_root / "native-ios" / "App"
    if app_dir.is_dir():
        for swift_file in sorted(app_dir.glob("*.swift")):
            if swift_file.name.startswith("Debug"):
                continue
            found.update(
                _scan_swift_file_for_vcs(swift_file, "App", repo_root, exclude_debug_prefix=True)
            )
    return found


def discover_public_vcs(repo_root: pathlib.Path) -> dict[str, str]:
    """Backwards-compatible alias for discover_vcs()."""
    return discover_vcs(repo_root)


def load_page_map(path: pathlib.Path) -> dict:
    return json.loads(path.read_text(encoding="utf-8"))


def check_coverage(
    page_map_path: pathlib.Path,
    repo_root: pathlib.Path,
    check_swift: bool = True,
) -> dict:
    """Validate page-map.json schema and assert 100% coverage of discovered public VCs."""
    errors: list[str] = []
    if not page_map_path.is_file():
        return {"ok": False, "errors": [f"Missing page map: {page_map_path}"]}

    data = load_page_map(page_map_path)
    if data.get("version") != 1:
        errors.append(f"Expected page-map version 1, got {data.get('version')!r}")

    devices = data.get("devices")
    domains = data.get("domains")
    scenes = data.get("scenes")
    exemptions = data.get("exemptions")

    if not isinstance(devices, dict) or not devices:
        errors.append("Missing or empty 'devices' object")
        devices = {}
    if not isinstance(domains, list) or not domains:
        errors.append("Missing or empty 'domains' list")
        domains = []
    if not isinstance(scenes, list) or not scenes:
        errors.append("Missing or empty 'scenes' list")
        scenes = []
    if not isinstance(exemptions, list):
        errors.append("Missing 'exemptions' list")
        exemptions = []

    for dev_key, dev in devices.items():
        udid = str(dev.get("udid", ""))
        if udid.lower() == "booted" or not UUID_RE.match(udid):
            errors.append(f"Device '{dev_key}' has invalid UDID: {udid!r}")
        orientations = dev.get("orientations")
        if not isinstance(orientations, list) or not orientations:
            errors.append(f"Device '{dev_key}' missing orientations")

    valid_domains = set(domains)
    valid_devices = set(devices.keys())
    seen_scene_ids: set[str] = set()
    mapped_vcs: set[str] = set()

    for scene in scenes:
        sid = scene.get("id", "")
        if not sid or sid in seen_scene_ids:
            errors.append(f"Invalid or duplicate scene id: {sid!r}")
        seen_scene_ids.add(sid)
        if scene.get("domain") not in valid_domains:
            errors.append(f"Scene '{sid}' has unknown domain {scene.get('domain')!r}")
        if not scene.get("title"):
            errors.append(f"Scene '{sid}' missing title")
        vcs = scene.get("viewControllers") or []
        if not vcs:
            errors.append(f"Scene '{sid}' has no viewControllers")
        for vc in vcs:
            mapped_vcs.add(vc)
        scene_devs = scene.get("devices") or []
        if not scene_devs:
            errors.append(f"Scene '{sid}' has no devices")
        for dev in scene_devs:
            if dev not in valid_devices:
                errors.append(f"Scene '{sid}' references unknown device {dev!r}")

    exempt_vcs: set[str] = set()
    for ex in exemptions:
        vc = ex.get("viewController", "")
        reason = str(ex.get("reason", "")).strip()
        if not vc or "." not in vc:
            errors.append(f"Invalid exemption viewController: {vc!r}")
        if not reason:
            errors.append(f"Exemption '{vc}' missing reason")
        if vc in exempt_vcs:
            errors.append(f"Duplicate exemption for '{vc}'")
        exempt_vcs.add(vc)

    overlap = sorted(mapped_vcs & exempt_vcs)
    if overlap:
        errors.append(f"VCs listed as both mapped and exempt: {', '.join(overlap)}")

    discovered = discover_vcs(repo_root)
    discovered_set = set(discovered.keys())
    unmapped = sorted(discovered_set - mapped_vcs - exempt_vcs)
    stale = sorted((mapped_vcs | exempt_vcs) - discovered_set)

    for vc in unmapped:
        errors.append(f"Unmapped ViewController: {vc} ({discovered[vc]})")
    for vc in stale:
        errors.append(f"Stale ViewController in page-map.json (not found in Sources/ or App/): {vc}")

    if check_swift:
        atlas_swift = repo_root / "native-ios" / "App" / "DebugAtlasScenes.swift"
        if not atlas_swift.is_file():
            errors.append(f"Missing {atlas_swift.relative_to(repo_root).as_posix()}")
        else:
            swift_src = atlas_swift.read_text(encoding="utf-8")
            for arg_name in ("-ShinAtlasScene", "-ShinAtlasTheme", "-ShinAtlasCategory"):
                if f'"{arg_name}"' not in swift_src:
                    errors.append(f"DebugAtlasScenes.swift missing pass-through argument '{arg_name}'")
            for sid in sorted(seen_scene_ids):
                if f'"{sid}"' not in swift_src:
                    errors.append(f"Scene '{sid}' not handled in DebugAtlasScenes.swift")

    return {
        "ok": len(errors) == 0,
        "total": len(discovered_set),
        "mapped": len(mapped_vcs & discovered_set),
        "exempt": len(exempt_vcs & discovered_set),
        "unmapped": len(unmapped),
        "scenes": len(scenes),
        "errors": errors,
    }


def prune_atlas_runs(out_root: pathlib.Path, keep: int = 3) -> tuple[list[str], list[str]]:
    """Keep only the newest `keep` <YYYYMMDD-HHMM>-<sha> run directories under out_root."""
    if keep <= 0 or not out_root.is_dir():
        return [], []
    run_dirs = sorted(
        (p for p in out_root.iterdir() if p.is_dir() and RUN_DIR_RE.match(p.name)),
        key=lambda p: p.name,
    )
    if len(run_dirs) <= keep:
        return [p.name for p in run_dirs], []
    to_delete = run_dirs[:-keep]
    to_keep = run_dirs[-keep:]
    for d in to_delete:
        shutil.rmtree(d)
    return [p.name for p in to_keep], [p.name for p in to_delete]


def git_short_sha(repo_root: pathlib.Path) -> str:
    try:
        out = subprocess.run(
            ["git", "rev-parse", "--short", "HEAD"],
            cwd=repo_root,
            capture_output=True,
            text=True,
            check=True,
        ).stdout.strip()
        if out:
            return out
    except (OSError, subprocess.CalledProcessError):
        pass
    return "0000000"


def derived_data_path(repo_root: pathlib.Path) -> pathlib.Path:
    env_tmp = os.environ.get("TMPDIR", "")
    if env_tmp and not env_tmp.startswith("/var/folders/"):
        tmpdir = pathlib.Path(env_tmp)
    else:
        tmpdir = pathlib.Path(env_tmp or tempfile.gettempdir())
    digest = hashlib.sha1(str(repo_root / "native-ios").encode("utf-8")).hexdigest()[:8]
    return tmpdir / f"shinphony-sim-build-{digest}"


def image_dimensions(path: pathlib.Path) -> tuple[int, int]:
    """Read pixel width/height from PNG or WebP headers without external deps."""
    data = path.read_bytes()
    if len(data) >= 24 and data[:8] == b"\x89PNG\r\n\x1a\n" and data[12:16] == b"IHDR":
        w, h = struct.unpack(">II", data[16:24])
        return int(w), int(h)
    if len(data) >= 30 and data[:4] == b"RIFF" and data[8:12] == b"WEBP":
        chunk = data[12:16]
        if chunk == b"VP8X" and len(data) >= 30:
            w = 1 + int.from_bytes(data[24:27], "little")
            h = 1 + int.from_bytes(data[27:30], "little")
            return w, h
        if chunk == b"VP8 " and len(data) >= 30:
            w = struct.unpack("<H", data[26:28])[0] & 0x3FFF
            h = struct.unpack("<H", data[28:30])[0] & 0x3FFF
            return int(w), int(h)
        if chunk == b"VP8L" and len(data) >= 25:
            bits = struct.unpack("<I", data[21:25])[0]
            w = (bits & 0x3FFF) + 1
            h = ((bits >> 14) & 0x3FFF) + 1
            return int(w), int(h)
    return 0, 0


def _rotate_image_ccw_90(src: pathlib.Path, dst_png: pathlib.Path) -> None:
    ffmpeg = shutil.which("ffmpeg")
    if ffmpeg:
        subprocess.run(
            [ffmpeg, "-loglevel", "error", "-y", "-i", str(src), "-vf", "transpose=2", str(dst_png)],
            check=True,
        )
        return
    sips = shutil.which("sips")
    if sips:
        subprocess.run(
            [sips, "-r", "270", "-s", "format", "png", str(src), "--out", str(dst_png)],
            check=True,
            stdout=subprocess.DEVNULL,
            stderr=subprocess.DEVNULL,
        )
        return
    raise RuntimeError("Neither ffmpeg nor sips is installed; cannot rotate landscape capture")


def convert_to_webp(
    src: pathlib.Path,
    dst: pathlib.Path,
    quality: int = 85,
    rotate_ccw_90: bool = False,
) -> None:
    dst.parent.mkdir(parents=True, exist_ok=True)
    if rotate_ccw_90:
        with tempfile.TemporaryDirectory() as tmp:
            rotated = pathlib.Path(tmp) / "rotated.png"
            _rotate_image_ccw_90(src, rotated)
            convert_to_webp(rotated, dst, quality=quality, rotate_ccw_90=False)
        return
    if src.suffix.lower() == ".webp":
        if src.resolve() != dst.resolve():
            shutil.copy2(src, dst)
        return
    cwebp = shutil.which("cwebp")
    if cwebp:
        subprocess.run(
            [cwebp, "-quiet", "-q", str(quality), str(src), "-o", str(dst)],
            check=True,
        )
        return
    ffmpeg = shutil.which("ffmpeg")
    if ffmpeg:
        subprocess.run(
            [ffmpeg, "-loglevel", "error", "-y", "-i", str(src), "-quality", str(quality), str(dst)],
            check=True,
        )
        return
    raise RuntimeError("Neither cwebp nor ffmpeg is installed; cannot convert PNG to WebP")


def _fill_rect(buf: bytearray, cw: int, ch: int, x: int, y: int, w: int, h: int, rgb: tuple[int, int, int]) -> None:
    x0 = max(0, x)
    y0 = max(0, y)
    x1 = min(cw, x + w)
    y1 = min(ch, y + h)
    if x0 >= x1 or y0 >= y1:
        return
    row_bytes = bytes(rgb) * (x1 - x0)
    for py in range(y0, y1):
        offset = (py * cw + x0) * 3
        buf[offset : offset + len(row_bytes)] = row_bytes


def _draw_text(
    buf: bytearray,
    cw: int,
    ch: int,
    x: int,
    y: int,
    text: str,
    rgb: tuple[int, int, int],
    scale: int = 2,
    max_width: int | None = None,
) -> None:
    cursor_x = x
    advance = 6 * scale
    for ch_raw in text.upper():
        if max_width is not None and (cursor_x - x) + 5 * scale > max_width:
            break
        glyph = FONT_5X7.get(ch_raw, FONT_5X7[" "])
        for gy, row in enumerate(glyph):
            for gx, bit in enumerate(row):
                if bit == "1":
                    _fill_rect(buf, cw, ch, cursor_x + gx * scale, y + gy * scale, scale, scale, rgb)
        cursor_x += advance


def _decode_scaled_rgb(path: pathlib.Path, width: int, height: int) -> bytes:
    ffmpeg = shutil.which("ffmpeg")
    if ffmpeg:
        vf = (
            f"scale={width}:{height}:force_original_aspect_ratio=decrease,"
            f"pad={width}:{height}:(ow-iw)/2:(oh-ih)/2:color=#161B22"
        )
        proc = subprocess.run(
            [
                ffmpeg,
                "-loglevel",
                "error",
                "-i",
                str(path),
                "-vf",
                vf,
                "-frames:v",
                "1",
                "-f",
                "rawvideo",
                "-pix_fmt",
                "rgb24",
                "-",
            ],
            capture_output=True,
            check=True,
        )
        expected = width * height * 3
        if len(proc.stdout) == expected:
            return proc.stdout
    return bytes((22, 27, 34)) * (width * height)


def _encode_rgb_to_jpeg(buf: bytearray, width: int, height: int, dst: pathlib.Path) -> None:
    dst.parent.mkdir(parents=True, exist_ok=True)
    ffmpeg = shutil.which("ffmpeg")
    if ffmpeg:
        subprocess.run(
            [
                ffmpeg,
                "-loglevel",
                "error",
                "-y",
                "-f",
                "rawvideo",
                "-pix_fmt",
                "rgb24",
                "-s",
                f"{width}x{height}",
                "-i",
                "-",
                "-frames:v",
                "1",
                "-q:v",
                "3",
                str(dst),
            ],
            input=bytes(buf),
            check=True,
        )
        return
    sips = shutil.which("sips")
    if sips:
        with tempfile.NamedTemporaryFile(suffix=".ppm", delete=False) as tf:
            ppm_path = pathlib.Path(tf.name)
            tf.write(f"P6\n{width} {height}\n255\n".encode("ascii"))
            tf.write(buf)
        try:
            subprocess.run([sips, "-s", "format", "jpeg", str(ppm_path), "--out", str(dst)], check=True,
                           stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
        finally:
            ppm_path.unlink(missing_ok=True)
        return
    raise RuntimeError("Neither ffmpeg nor sips is installed; cannot encode JPEG contact sheet")


def build_contact_sheet(
    tiles: list[dict],
    out_jpg: pathlib.Path,
    domain: str,
    device_key: str,
) -> tuple[int, int]:
    """Render a labeled dark-mode contact sheet JPEG for one (domain, device) group."""
    is_landscape = "landscape" in device_key
    cols = min(3 if is_landscape else 4, max(1, len(tiles)))
    rows = (len(tiles) + cols - 1) // cols

    tile_w = 420 if is_landscape else 280
    tile_h = 315 if is_landscape else 560
    label_h = 46
    pad = 18
    banner_h = 56
    card_w = tile_w + 2
    card_h = tile_h + label_h + 2

    canvas_w = pad + cols * (card_w + pad)
    canvas_h = banner_h + pad + rows * (card_h + pad)

    bg = (13, 17, 23)
    card_bg = (22, 27, 34)
    border = (48, 54, 61)
    header_bg = (28, 35, 45)
    fg = (230, 237, 243)
    muted = (139, 148, 158)
    accent = (124, 199, 155)

    buf = bytearray(bytes(bg) * (canvas_w * canvas_h))
    _fill_rect(buf, canvas_w, canvas_h, 0, 0, canvas_w, banner_h, header_bg)
    _fill_rect(buf, canvas_w, canvas_h, 0, banner_h - 2, canvas_w, 2, border)
    _draw_text(
        buf,
        canvas_w,
        canvas_h,
        pad,
        18,
        f"UI ATLAS  |  {domain.upper()}  |  {device_key.upper()}  ({len(tiles)} SCENES)",
        accent,
        scale=2,
        max_width=canvas_w - 2 * pad,
    )

    for idx, tile in enumerate(tiles):
        r = idx // cols
        c = idx % cols
        cx = pad + c * (card_w + pad)
        cy = banner_h + pad + r * (card_h + pad)

        _fill_rect(buf, canvas_w, canvas_h, cx, cy, card_w, card_h, border)
        _fill_rect(buf, canvas_w, canvas_h, cx + 1, cy + 1, tile_w, label_h, header_bg)
        _fill_rect(buf, canvas_w, canvas_h, cx + 1, cy + 1 + label_h, tile_w, tile_h, card_bg)

        _draw_text(buf, canvas_w, canvas_h, cx + 8, cy + 8, tile["id"], fg, scale=2, max_width=tile_w - 16)
        meta = f"{tile['width']}x{tile['height']}  {tile['title']}"
        _draw_text(buf, canvas_w, canvas_h, cx + 8, cy + 28, meta, muted, scale=1, max_width=tile_w - 16)

        rgb = _decode_scaled_rgb(pathlib.Path(tile["abs_webp"]), tile_w, tile_h)
        row_stride = tile_w * 3
        img_x = cx + 1
        img_y = cy + 1 + label_h
        for py in range(tile_h):
            dst_off = ((img_y + py) * canvas_w + img_x) * 3
            src_off = py * row_stride
            buf[dst_off : dst_off + row_stride] = rgb[src_off : src_off + row_stride]

    _encode_rgb_to_jpeg(buf, canvas_w, canvas_h, out_jpg)
    return canvas_w, canvas_h


def render_index_html(manifest: dict) -> str:
    """Build a standalone zero-dependency dark-mode HTML review board with filters and lightbox."""
    manifest_json = json.dumps(manifest, ensure_ascii=False)
    run_id = html_lib.escape(manifest["runId"])
    sha = html_lib.escape(manifest["gitSha"])
    cov = manifest["coverage"]
    cov_line = f"{cov['mapped']} mapped · {cov['exempt']} exempt · {cov['total']} public VCs (0 unmapped)"

    return f"""<!DOCTYPE html>
<html lang="en">
<head>
<meta charset="utf-8" />
<meta name="viewport" content="width=device-width, initial-scale=1" />
<title>Shinphony UI Visual Atlas — {run_id}</title>
<style>
  :root {{
    --bg: #0d1117;
    --surface: #161b22;
    --surface-2: #1f2630;
    --border: #30363d;
    --text: #e6edf3;
    --muted: #8b949e;
    --accent: #7cc79b;
    --accent-dim: rgba(124, 199, 155, 0.16);
  }}
  * {{ box-sizing: border-box; }}
  body {{
    margin: 0;
    font-family: -apple-system, BlinkMacSystemFont, "SF Pro Text", "Segoe UI", sans-serif;
    background: var(--bg);
    color: var(--text);
    line-height: 1.45;
  }}
  header {{
    position: sticky;
    top: 0;
    z-index: 20;
    background: rgba(13, 17, 23, 0.94);
    backdrop-filter: blur(12px);
    border-bottom: 1px solid var(--border);
    padding: 14px 20px;
  }}
  .top-row {{
    display: flex;
    flex-wrap: wrap;
    justify-content: space-between;
    align-items: baseline;
    gap: 10px;
  }}
  h1 {{ margin: 0; font-size: 18px; font-weight: 600; }}
  .meta {{ font-size: 12px; color: var(--muted); font-family: ui-monospace, SFMono-Regular, Menlo, monospace; }}
  .controls {{
    display: flex;
    flex-wrap: wrap;
    gap: 10px;
    align-items: center;
    margin-top: 10px;
  }}
  .tabs {{ display: flex; flex-wrap: wrap; gap: 6px; }}
  button.tab {{
    appearance: none;
    border: 1px solid var(--border);
    background: var(--surface);
    color: var(--muted);
    padding: 5px 10px;
    border-radius: 999px;
    font-size: 12px;
    cursor: pointer;
  }}
  button.tab.active {{
    background: var(--accent-dim);
    color: var(--accent);
    border-color: var(--accent);
  }}
  input.search {{
    background: var(--surface);
    border: 1px solid var(--border);
    color: var(--text);
    padding: 6px 10px;
    border-radius: 8px;
    font-size: 13px;
    min-width: 220px;
    margin-left: auto;
  }}
  main {{ padding: 20px; max-width: 1680px; margin: 0 auto; }}
  h2 {{ font-size: 14px; text-transform: uppercase; letter-spacing: 0.06em; color: var(--accent); margin: 22px 0 10px; }}
  .sheets-grid {{
    display: grid;
    grid-template-columns: repeat(auto-fill, minmax(280px, 1fr));
    gap: 14px;
    margin-bottom: 24px;
  }}
  .cards-grid {{
    display: grid;
    grid-template-columns: repeat(auto-fill, minmax(240px, 1fr));
    gap: 16px;
  }}
  .card {{
    background: var(--surface);
    border: 1px solid var(--border);
    border-radius: 10px;
    overflow: hidden;
    cursor: pointer;
    display: flex;
    flex-direction: column;
    transition: border-color 0.15s ease;
  }}
  .card:hover {{ border-color: var(--accent); }}
  .card img {{
    width: 100%;
    height: 300px;
    object-fit: contain;
    background: #080b0f;
    display: block;
  }}
  .sheet-card img {{ height: 180px; object-fit: cover; }}
  .card-body {{ padding: 10px 12px; }}
  .card-id {{ font-family: ui-monospace, SFMono-Regular, Menlo, monospace; font-size: 12px; color: var(--accent); }}
  .card-title {{ font-size: 13px; font-weight: 500; margin-top: 2px; }}
  .card-sub {{ font-size: 11px; color: var(--muted); margin-top: 4px; word-break: break-word; }}
  .lightbox {{
    position: fixed;
    inset: 0;
    z-index: 100;
    background: rgba(5, 7, 10, 0.92);
    display: none;
    flex-direction: column;
    align-items: center;
    justify-content: center;
    padding: 20px;
  }}
  .lightbox.open {{ display: flex; }}
  .lightbox-bar {{
    width: 100%;
    max-width: 1400px;
    display: flex;
    justify-content: space-between;
    align-items: center;
    margin-bottom: 10px;
    gap: 12px;
  }}
  .lightbox img {{
    max-width: 94vw;
    max-height: 82vh;
    border: 1px solid var(--border);
    border-radius: 8px;
    background: #000;
  }}
  .lightbox.zoom img {{ max-width: none; max-height: none; }}
  .lightbox-scroll {{ overflow: auto; max-width: 96vw; max-height: 84vh; text-align: center; }}
</style>
</head>
<body>
<header>
  <div class="top-row">
    <h1>Shinphony UI Visual Atlas</h1>
    <div class="meta">run {run_id} · sha {sha} · {cov_line}</div>
  </div>
  <div class="controls">
    <div class="tabs" id="domainTabs"></div>
    <div class="tabs" id="deviceTabs"></div>
    <input class="search" id="searchBox" type="search" placeholder="Filter scene, title, or ViewController..." />
  </div>
</header>
<main>
  <section id="sheetsSection">
    <h2>Per-Domain Contact Sheets</h2>
    <div class="sheets-grid" id="sheetsGrid"></div>
  </section>
  <section>
    <h2>Captured Scenes (<span id="countLabel">0</span>)</h2>
    <div class="cards-grid" id="cardsGrid"></div>
  </section>
</main>
<div class="lightbox" id="lightbox" role="dialog" aria-modal="true">
  <div class="lightbox-bar">
    <div id="lbTitle" class="meta"></div>
    <div class="tabs">
      <button class="tab" id="lbPrev" type="button">Prev (←)</button>
      <button class="tab" id="lbNext" type="button">Next (→)</button>
      <button class="tab" id="lbZoom" type="button">1:1 Zoom</button>
      <button class="tab" id="lbClose" type="button">Close (Esc)</button>
    </div>
  </div>
  <div class="lightbox-scroll"><img id="lbImg" alt="" /></div>
</div>
<script>
const ATLAS = {manifest_json};
let activeDomain = 'all';
let activeDevice = 'all';
let activeQuery = '';
let lightboxItems = [];
let lightboxIndex = 0;

function makeTab(label, isActive, onClick) {{
  const b = document.createElement('button');
  b.type = 'button';
  b.className = 'tab' + (isActive ? ' active' : '');
  b.textContent = label;
  b.onclick = onClick;
  return b;
}}

function renderControls() {{
  const dWrap = document.getElementById('domainTabs');
  dWrap.innerHTML = '';
  ['all', ...ATLAS.domains].forEach(d => {{
    dWrap.appendChild(makeTab(d === 'all' ? 'All Domains' : d, activeDomain === d, () => {{
      activeDomain = d; renderAll();
    }}));
  }});
  const devWrap = document.getElementById('deviceTabs');
  devWrap.innerHTML = '';
  ['all', ...ATLAS.devices].forEach(dev => {{
    devWrap.appendChild(makeTab(dev === 'all' ? 'All Devices' : dev, activeDevice === dev, () => {{
      activeDevice = dev; renderAll();
    }}));
  }});
}}

function matches(item) {{
  if (activeDomain !== 'all' && item.domain !== activeDomain) return false;
  if (activeDevice !== 'all' && item.device !== activeDevice) return false;
  if (activeQuery) {{
    const hay = [item.id || '', item.title || '', item.domain || '', item.device || '', ...(item.viewControllers || [])].join(' ').toLowerCase();
    if (!hay.includes(activeQuery)) return false;
  }}
  return true;
}}

function openLightbox(items, idx) {{
  lightboxItems = items;
  lightboxIndex = idx;
  showLightboxItem();
  document.getElementById('lightbox').classList.add('open');
}}

function showLightboxItem() {{
  const item = lightboxItems[lightboxIndex];
  if (!item) return;
  document.getElementById('lbImg').src = item.src;
  document.getElementById('lbTitle').textContent = item.caption + ' (' + (lightboxIndex + 1) + '/' + lightboxItems.length + ')';
}}

function renderAll() {{
  renderControls();
  const sheets = ATLAS.sheets.filter(matches);
  const sGrid = document.getElementById('sheetsGrid');
  sGrid.innerHTML = '';
  const sheetLb = sheets.map(s => ({{ src: s.path, caption: s.domain + ' · ' + s.device + ' (' + s.count + ' scenes)' }}));
  sheets.forEach((s, i) => {{
    const card = document.createElement('div');
    card.className = 'card sheet-card';
    card.innerHTML = `<img loading="lazy" src="${{s.path}}" alt="${{s.path}}" /><div class="card-body"><div class="card-id">${{s.domain}} · ${{s.device}}</div><div class="card-sub">${{s.count}} scenes · ${{s.path}}</div></div>`;
    card.onclick = () => openLightbox(sheetLb, i);
    sGrid.appendChild(card);
  }});
  document.getElementById('sheetsSection').style.display = sheets.length ? 'block' : 'none';

  const items = ATLAS.captures.filter(matches);
  document.getElementById('countLabel').textContent = String(items.length);
  const grid = document.getElementById('cardsGrid');
  grid.innerHTML = '';
  const capLb = items.map(c => ({{ src: c.webp, caption: c.id + ' · ' + c.device + ' · ' + c.title + ' (' + c.width + 'x' + c.height + ')' }}));
  items.forEach((c, i) => {{
    const card = document.createElement('div');
    card.className = 'card';
    card.innerHTML = `<img loading="lazy" src="${{c.webp}}" alt="${{c.id}}" /><div class="card-body"><div class="card-id">${{c.id}} · ${{c.device}}</div><div class="card-title">${{c.title}}</div><div class="card-sub">${{c.width}}×${{c.height}} · ${{(c.viewControllers || []).join(', ')}}</div></div>`;
    card.onclick = () => openLightbox(capLb, i);
    grid.appendChild(card);
  }});
}}

document.getElementById('searchBox').addEventListener('input', e => {{
  activeQuery = e.target.value.trim().toLowerCase();
  renderAll();
}});
document.getElementById('lbClose').onclick = () => document.getElementById('lightbox').classList.remove('open');
document.getElementById('lbZoom').onclick = () => document.getElementById('lightbox').classList.toggle('zoom');
document.getElementById('lbPrev').onclick = () => {{ lightboxIndex = (lightboxIndex - 1 + lightboxItems.length) % lightboxItems.length; showLightboxItem(); }};
document.getElementById('lbNext').onclick = () => {{ lightboxIndex = (lightboxIndex + 1) % lightboxItems.length; showLightboxItem(); }};
document.addEventListener('keydown', e => {{
  const lb = document.getElementById('lightbox');
  if (!lb.classList.contains('open')) return;
  if (e.key === 'Escape') lb.classList.remove('open');
  if (e.key === 'ArrowLeft') document.getElementById('lbPrev').click();
  if (e.key === 'ArrowRight') document.getElementById('lbNext').click();
}});
renderAll();
</script>
</body>
</html>
"""


def render_review_brief(manifest: dict) -> str:
    cov = manifest["coverage"]
    lines = [
        f"# UI Visual Atlas Review Brief — `{manifest['runId']}`",
        "",
        "Hand this directory to an independent reviewer (Carbon) before cutting a release TF.",
        "",
        "## Run Metadata",
        "",
        f"- **Run ID:** `{manifest['runId']}`",
        f"- **Git SHA:** `{manifest['gitSha']}`",
        f"- **Generated (UTC):** `{manifest['generatedAt']}`",
        f"- **VC Coverage:** `{cov['mapped']}` mapped + `{cov['exempt']}` exempt = `{cov['total']}` / `{cov['total']}` public ViewControllers (`{cov['unmapped']}` unmapped)",
        f"- **Captured Scenes:** `{len(manifest['captures'])}` across `{len(manifest['devices'])}` device target(s)",
        f"- **Interactive Board:** open [`index.html`](index.html) locally in any browser (zero network required)",
        "",
        "## Per-Domain Contact Sheets",
        "",
        "| Domain | Device | Scenes | Contact Sheet |",
        "|---|---|---:|---|",
    ]
    for s in manifest["sheets"]:
        lines.append(f"| `{s['domain']}` | `{s['device']}` | {s['count']} | [`{s['path']}`]({s['path']}) |")

    lines.extend([
        "",
        "## Review Checklist (DESIGN.md + Impeccable iOS)",
        "",
        "- [ ] Safe areas & bezel clearance on iPhone, iPad (portrait + landscape), and Duo (no clipped nav titles or capsules)",
        "- [ ] Sheet & popover detent sizing on iPad (no cramped full-width sheets or off-center popovers)",
        "- [ ] Typography hierarchy, Dynamic Type wrapping, and contrast on dark surfaces",
        "- [ ] Liquid Glass pills/toolbars and native switch/accent tint tokens (zero raw system blue/green)",
        "- [ ] No placeholder/blank cards, truncated labels, overlapping badges, or clipped bottom bars",
        "- [ ] Zero personal/real-host strings, localhost leaks, or WebKit/Lab chrome",
        "",
    ])
    return "\n".join(lines)


def assemble_run(
    input_dir: pathlib.Path,
    output_dir: pathlib.Path,
    page_map_path: pathlib.Path,
    repo_root: pathlib.Path,
    quality: int = 85,
    out_root: pathlib.Path | None = None,
    keep: int = 3,
) -> dict:
    """Convert raw captures -> WebP q=85, build contact sheets, index.html, REVIEW_BRIEF.md, and prune."""
    page_map = load_page_map(page_map_path)
    scene_by_id = {s["id"]: s for s in page_map.get("scenes", [])}
    domain_order = list(page_map.get("domains", []))

    # Accept captures either under <input_dir>/raw/<device>/* or directly under <input_dir>/<device>/*
    search_base = input_dir / "raw" if (input_dir / "raw").is_dir() else input_dir
    captures: list[dict] = []
    seen_devices: set[str] = set()

    if search_base.is_dir():
        for dev_dir in sorted(p for p in search_base.iterdir() if p.is_dir()):
            if dev_dir.name in ("captures", "sheets"):
                continue
            device_key = dev_dir.name
            for img in sorted(dev_dir.iterdir()):
                if not img.is_file() or img.suffix.lower() not in (".png", ".webp"):
                    continue
                sid = img.stem
                meta = scene_by_id.get(
                    sid,
                    {
                        "id": sid,
                        "domain": "uncategorized",
                        "title": sid,
                        "presentation": "page",
                        "viewControllers": [],
                    },
                )
                rel_webp = pathlib.PurePosixPath("captures") / device_key / f"{sid}.webp"
                abs_webp = output_dir / rel_webp
                src_w, src_h = image_dimensions(img)
                rotate_ccw = ("landscape" in device_key) and 0 < src_w < src_h
                convert_to_webp(img, abs_webp, quality=quality, rotate_ccw_90=rotate_ccw)
                w, h = image_dimensions(abs_webp)
                if w == 0 or h == 0:
                    w, h = image_dimensions(img)
                seen_devices.add(device_key)
                captures.append(
                    {
                        "id": sid,
                        "domain": meta["domain"],
                        "title": meta["title"],
                        "presentation": meta.get("presentation", "page"),
                        "viewControllers": meta.get("viewControllers", []),
                        "device": device_key,
                        "webp": str(rel_webp),
                        "abs_webp": str(abs_webp),
                        "width": w,
                        "height": h,
                    }
                )

    # Group captures by (domain, device) to generate labeled contact sheets.
    grouped: dict[tuple[str, str], list[dict]] = {}
    for cap in captures:
        grouped.setdefault((cap["domain"], cap["device"]), []).append(cap)

    sheets: list[dict] = []
    ordered_domains = [d for d in domain_order if any(k[0] == d for k in grouped)]
    for extra in sorted({k[0] for k in grouped} - set(ordered_domains)):
        ordered_domains.append(extra)

    for domain in ordered_domains:
        for device_key in sorted(seen_devices):
            tiles = grouped.get((domain, device_key))
            if not tiles:
                continue
            rel_sheet = pathlib.PurePosixPath("sheets") / f"{domain}-{device_key}.jpg"
            abs_sheet = output_dir / rel_sheet
            sw, sh = build_contact_sheet(tiles, abs_sheet, domain, device_key)
            sheets.append(
                {
                    "domain": domain,
                    "device": device_key,
                    "count": len(tiles),
                    "path": str(rel_sheet),
                    "width": sw,
                    "height": sh,
                }
            )

    cov = check_coverage(page_map_path, repo_root, check_swift=False)
    manifest = {
        "runId": output_dir.name,
        "gitSha": git_short_sha(repo_root),
        "generatedAt": datetime.datetime.now(datetime.timezone.utc).strftime("%Y-%m-%dT%H:%M:%SZ"),
        "coverage": {
            "total": cov.get("total", 0),
            "mapped": cov.get("mapped", 0),
            "exempt": cov.get("exempt", 0),
            "unmapped": cov.get("unmapped", 0),
        },
        "domains": ordered_domains,
        "devices": sorted(seen_devices),
        "sheets": sheets,
        "captures": [{k: v for k, v in c.items() if k != "abs_webp"} for c in captures],
    }

    output_dir.mkdir(parents=True, exist_ok=True)
    (output_dir / "manifest.json").write_text(json.dumps(manifest, indent=2) + "\n", encoding="utf-8")
    (output_dir / "index.html").write_text(render_index_html(manifest), encoding="utf-8")
    (output_dir / "REVIEW_BRIEF.md").write_text(render_review_brief(manifest), encoding="utf-8")

    prune_base = out_root if out_root is not None else output_dir.parent
    kept, deleted = prune_atlas_runs(prune_base, keep=keep)
    return {"manifest": manifest, "kept": kept, "deleted": deleted}


def build_sim_plan(
    page_map: dict,
    repo_root: pathlib.Path,
    run_dir: pathlib.Path,
    devices_filter: list[str] | None,
    domains_filter: list[str] | None,
    scenes_filter: list[str] | None,
    settle: float,
    timeout_sec: int,
    theme: str = "dark",
    dynamic_type: str = "default",
) -> list[dict]:
    """Produce the ordered per-(device, orientation) simulator capture steps."""
    devices_cfg = page_map["devices"]
    chosen_devices = devices_filter or list(devices_cfg.keys())
    derived = derived_data_path(repo_root)
    steps: list[dict] = []

    for dev_key in chosen_devices:
        if dev_key not in devices_cfg:
            raise ValueError(f"Unknown device '{dev_key}' (valid: {', '.join(devices_cfg.keys())})")
        dev = devices_cfg[dev_key]
        udid = dev["udid"]
        if udid.lower() == "booted" or not UUID_RE.match(udid):
            raise ValueError(f"Refusing invalid or 'booted' UDID for {dev_key}: {udid!r}")

        matched_scenes = []
        for scene in page_map["scenes"]:
            if dev_key not in scene.get("devices", []):
                continue
            if domains_filter and scene["domain"] not in domains_filter:
                continue
            if scenes_filter and scene["id"] not in scenes_filter:
                continue
            matched_scenes.append(scene["id"])
        if not matched_scenes:
            continue

        orientations = dev.get("orientations") or ["portrait"]
        for orientation in orientations:
            bucket = f"{dev_key}-{orientation}" if len(orientations) > 1 else dev_key
            out_dir = run_dir / "raw" / bucket
            env_vars = {
                "TEST_RUNNER_SHIN_ATLAS_SCENES": ",".join(matched_scenes),
                "TEST_RUNNER_SHIN_ATLAS_OUT": str(out_dir),
                "TEST_RUNNER_SHIN_ATLAS_ORIENTATION": orientation,
                "TEST_RUNNER_SHIN_ATLAS_SETTLE": f"{settle:.2f}",
                "TEST_RUNNER_SHIN_ATLAS_THEME": theme,
                "TEST_RUNNER_SHIN_ATLAS_CATEGORY": dynamic_type,
            }
            cmd = [
                "xcodebuild",
                "test",
                "-project",
                str(repo_root / "native-ios" / "Shinphony.xcodeproj"),
                "-scheme",
                "Shinphony",
                "-destination",
                f"id={udid}",
                "-derivedDataPath",
                str(derived),
                "-only-testing:ShinphonyUITests/UIAtlasCaptureTests",
                "CODE_SIGN_IDENTITY=-",
                "CODE_SIGN_STYLE=Manual",
                "DEVELOPMENT_TEAM=",
                "PROVISIONING_PROFILE_SPECIFIER=",
            ]
            steps.append(
                {
                    "device": dev_key,
                    "orientation": orientation,
                    "bucket": bucket,
                    "udid": udid,
                    "scenes": matched_scenes,
                    "out_dir": out_dir,
                    "env": env_vars,
                    "cmd": cmd,
                    "timeout": timeout_sec,
                    "theme": theme,
                    "dynamic_type": dynamic_type,
                    "launch_args": ["-ShinAtlasTheme", theme, "-ShinAtlasCategory", dynamic_type],
                }
            )
    return steps


def format_step_command(step: dict) -> str:
    env_parts = [f"{k}={shlex.quote(v)}" for k, v in step["env"].items()]
    cmd_parts = [shlex.quote(c) for c in step["cmd"]]
    return f"env {' '.join(env_parts)} timeout {step['timeout']} nice -n 10 {' '.join(cmd_parts)}"


def run_sim_step(step: dict) -> None:
    udid = step["udid"]
    step["out_dir"].mkdir(parents=True, exist_ok=True)
    # Set en-US locale BEFORE boot so iPad dates stay English (matching store_capture_130.sh).
    prefs = (
        pathlib.Path.home()
        / "Library/Developer/CoreSimulator/Devices"
        / udid
        / "data/Library/Preferences/.GlobalPreferences.plist"
    )
    prefs.parent.mkdir(parents=True, exist_ok=True)
    if not prefs.exists():
        subprocess.run(["plutil", "-create", "xml1", str(prefs)], check=False)
    for plist_cmd in (
        "Delete :AppleLanguages",
        "Add :AppleLanguages array",
        "Add :AppleLanguages:0 string en-US",
        "Delete :AppleLocale",
        "Add :AppleLocale string en_US",
    ):
        subprocess.run(["/usr/libexec/PlistBuddy", "-c", plist_cmd, str(prefs)], check=False,
                       stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)

    try:
        subprocess.run(["xcrun", "simctl", "boot", udid], check=False,
                       stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
        subprocess.run(["xcrun", "simctl", "bootstatus", udid, "-b"], check=False,
                       stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
        subprocess.run(
            [
                "xcrun", "simctl", "status_bar", udid, "override",
                "--time", "9:41", "--dataNetwork", "wifi", "--wifiMode", "active", "--wifiBars", "3",
                "--cellularMode", "notSupported", "--batteryState", "charged", "--batteryLevel", "100",
            ],
            check=True,
        )
        subprocess.run(["xcrun", "simctl", "ui", udid, "appearance", step.get("theme", "dark")], check=False)

        env = os.environ.copy()
        env.setdefault("TMPDIR", tempfile.gettempdir())
        env.update(step["env"])
        runner = ["nice", "-n", "10", *step["cmd"]]
        if shutil.which("timeout"):
            runner = ["timeout", str(step["timeout"]), *runner]
        subprocess.run(runner, env=env, check=True)
    finally:
        subprocess.run(["xcrun", "simctl", "status_bar", udid, "clear"], check=False,
                       stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
        subprocess.run(["xcrun", "simctl", "shutdown", udid], check=False,
                       stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)


def finalize_sim_run(
    run_dir: pathlib.Path,
    page_map_path: pathlib.Path,
    repo_root: pathlib.Path,
    quality: int = 85,
    out_root: pathlib.Path | None = None,
    keep: int = 3,
    keep_raw: bool = False,
) -> dict:
    """Assemble a completed --mode sim run and prune uncompressed raw/ PNGs unless keep_raw=True."""
    res = assemble_run(
        input_dir=run_dir,
        output_dir=run_dir,
        page_map_path=page_map_path,
        repo_root=repo_root,
        quality=quality,
        out_root=out_root,
        keep=keep,
    )
    raw_dir = run_dir / "raw"
    removed_raw = False
    if not keep_raw and raw_dir.is_dir():
        shutil.rmtree(raw_dir)
        removed_raw = True
    res["removedRaw"] = removed_raw
    return res


def parse_csv(raw: str | None) -> list[str] | None:
    if not raw:
        return None
    return [part.strip() for part in raw.split(",") if part.strip()]


def main(argv: list[str] | None = None) -> int:
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    parser.add_argument("--check-coverage", action="store_true", help="Validate page-map.json and 100%% VC coverage")
    parser.add_argument("--no-swift-check", action="store_true", help="Skip DebugAtlasScenes.swift cross-check")
    parser.add_argument("--mode", choices=("sim", "assemble"), help="Run simulator capture or assemble an existing run")
    parser.add_argument("--prune-only", action="store_true", help="Only prune old runs under --out-root")
    parser.add_argument("--print-command", action="store_true", help="Dry-run: print sim capture commands and exit 0")
    parser.add_argument("--devices", help="Comma-separated devices (default: all from page-map.json)")
    parser.add_argument("--domains", help="Comma-separated domains to capture")
    parser.add_argument("--scenes", help="Comma-separated scene IDs to capture")
    parser.add_argument("--input-dir", help="Input run directory for --mode assemble")
    parser.add_argument("--output-dir", help="Output run directory for --mode assemble (defaults to --input-dir)")
    parser.add_argument("--out-root", default=str(DEFAULT_OUT_ROOT), help="Atlas root directory for runs & pruning")
    parser.add_argument("--page-map", default=str(DEFAULT_PAGE_MAP), help="Path to page-map.json")
    parser.add_argument("--repo-root", default=str(REPO_ROOT), help="Repository root path")
    parser.add_argument("--keep", type=int, default=3, help="Rolling retention count (default: 3)")
    parser.add_argument(
        "--keep-raw",
        action="store_true",
        help="In --mode sim, retain uncompressed raw/ PNGs after WebP assembly (default: delete raw/)",
    )
    parser.add_argument("--quality", type=int, default=85, help="WebP quality (default: 85)")
    parser.add_argument("--settle", type=float, default=0.8, help="Per-scene settle seconds (default: 0.8)")
    parser.add_argument("--timeout", type=int, default=2400, help="Per-device xcodebuild timeout seconds")
    parser.add_argument("--theme", choices=("dark", "light"), default="dark", help="Atlas theme pass-through (-ShinAtlasTheme)")
    parser.add_argument("--dynamic-type", choices=("default", "ax3"), default="default", help="Dynamic Type pass-through (-ShinAtlasCategory)")
    args = parser.parse_args(argv)

    repo_root = pathlib.Path(args.repo_root).resolve()
    page_map_path = pathlib.Path(args.page_map).resolve()
    out_root = pathlib.Path(args.out_root).resolve()

    if args.check_coverage:
        report = check_coverage(page_map_path, repo_root, check_swift=not args.no_swift_check)
        if not report["ok"]:
            for err in report["errors"]:
                print(f"ERROR: {err}", file=sys.stderr)
            return 1
        print(
            f"UI Atlas coverage OK: {report['total']}/{report['total']} ViewControllers "
            f"({report['mapped']} mapped across {report['scenes']} scenes, "
            f"{report['exempt']} exempt, {report['unmapped']} unmapped)"
        )
        return 0

    if args.prune_only:
        kept, deleted = prune_atlas_runs(out_root, keep=args.keep)
        print(f"Pruned {len(deleted)} run(s), kept {len(kept)}: {', '.join(kept) or '(none)'}")
        return 0

    if args.mode == "assemble":
        if not args.input_dir:
            print("ERROR: --mode assemble requires --input-dir", file=sys.stderr)
            return 2
        in_dir = pathlib.Path(args.input_dir).resolve()
        out_dir = pathlib.Path(args.output_dir).resolve() if args.output_dir else in_dir
        res = assemble_run(
            input_dir=in_dir,
            output_dir=out_dir,
            page_map_path=page_map_path,
            repo_root=repo_root,
            quality=args.quality,
            out_root=out_root if args.out_root != str(DEFAULT_OUT_ROOT) else out_dir.parent,
            keep=args.keep,
        )
        m = res["manifest"]
        print(
            f"Assembled {len(m['captures'])} capture(s) and {len(m['sheets'])} contact sheet(s) in {out_dir} "
            f"(kept {len(res['kept'])}, pruned {len(res['deleted'])})"
        )
        return 0

    if args.mode == "sim":
        page_map = load_page_map(page_map_path)
        stamp = datetime.datetime.now().strftime("%Y%m%d-%H%M")
        run_id = f"{stamp}-{git_short_sha(repo_root)}"
        run_dir = out_root / run_id
        steps = build_sim_plan(
            page_map=page_map,
            repo_root=repo_root,
            run_dir=run_dir,
            devices_filter=parse_csv(args.devices),
            domains_filter=parse_csv(args.domains),
            scenes_filter=parse_csv(args.scenes),
            settle=args.settle,
            timeout_sec=args.timeout,
            theme=args.theme,
            dynamic_type=args.dynamic_type,
        )
        if args.print_command:
            for step in steps:
                print(f"# {step['bucket']} ({len(step['scenes'])} scenes, UDID {step['udid']})")
                print(format_step_command(step))
            return 0

        if os.environ.get("SIM_TEST_ASTRA") != "1":
            print(
                "ui_atlas: simulator runs are Astra-only; set SIM_TEST_ASTRA=1 (or use --print-command)",
                file=sys.stderr,
            )
            return 5

        for step in steps:
            print(f"== Capturing {step['bucket']} ({len(step['scenes'])} scenes) on {step['udid']}")
            run_sim_step(step)

        res = finalize_sim_run(
            run_dir=run_dir,
            page_map_path=page_map_path,
            repo_root=repo_root,
            quality=args.quality,
            out_root=out_root,
            keep=args.keep,
            keep_raw=args.keep_raw,
        )
        m = res["manifest"]
        raw_note = "raw retained" if not res["removedRaw"] else "raw cleaned"
        print(
            f"UI Atlas complete: {run_dir} ({len(m['captures'])} captures, {len(m['sheets'])} sheets, "
            f"{raw_note}; kept {len(res['kept'])}, pruned {len(res['deleted'])})"
        )
        return 0

    parser.print_help()
    return 2


if __name__ == "__main__":
    sys.exit(main())
