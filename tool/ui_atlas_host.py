#!/usr/bin/env python3
"""Unified Tier A host UI catalog CLI and contact-sheet builder.

Validates docs/ui-atlas/extensions-map.json, invokes the zero-simulator macOS
SwiftUI ImageRenderer catalog, verifies every expected PNG exists and is a
non-empty PNG, and combines any HostRender / extension PNG directories into a
single self-contained UTF-8 HTML contact sheet.
"""

from __future__ import annotations

import argparse
import datetime
import html as html_lib
import json
import os
import pathlib
import struct
import subprocess
import sys

REPO_ROOT = pathlib.Path(__file__).resolve().parent.parent
DEFAULT_MAP_PATH = REPO_ROOT / "docs" / "ui-atlas" / "extensions-map.json"
DEFAULT_RENDERER = REPO_ROOT / "native-ios" / "tool" / "render_extensions_catalog.sh"
PNG_SIGNATURE = b"\x89PNG\r\n\x1a\n"


def load_manifest(path: pathlib.Path) -> dict:
    return json.loads(path.read_text(encoding="utf-8"))


def png_dimensions(path: pathlib.Path) -> tuple[int, int] | None:
    try:
        with path.open("rb") as fh:
            header = fh.read(24)
    except OSError:
        return None
    if len(header) < 24 or header[:8] != PNG_SIGNATURE or header[12:16] != b"IHDR":
        return None
    width, height = struct.unpack(">II", header[16:24])
    return (int(width), int(height))


def discover_shipping_extension_files(repo_root: pathlib.Path) -> list[str]:
    files: list[str] = []
    task_dir = repo_root / "native-ios" / "Extensions" / "TaskActivity"
    if task_dir.is_dir():
        for swift_file in sorted(task_dir.glob("*.swift")):
            files.append(swift_file.relative_to(repo_root).as_posix())
    nse_file = repo_root / "native-ios" / "Extensions" / "NotificationService" / "NotificationService.swift"
    if nse_file.is_file():
        files.append(nse_file.relative_to(repo_root).as_posix())
    return files


def check_coverage(manifest_path: pathlib.Path, repo_root: pathlib.Path) -> dict:
    errors: list[str] = []
    if not manifest_path.is_file():
        return {"ok": False, "errors": [f"Manifest not found: {manifest_path}"], "surfaceCount": 0, "stateCount": 0}

    try:
        data = load_manifest(manifest_path)
    except (OSError, json.JSONDecodeError) as exc:
        return {"ok": False, "errors": [f"Invalid JSON manifest: {exc}"], "surfaceCount": 0, "stateCount": 0}

    if data.get("version") != 1:
        errors.append(f"Unsupported manifest version: {data.get('version')!r} (expected 1)")

    renderer = data.get("renderer")
    if renderer is not None:
        if not isinstance(renderer, str) or not renderer.strip():
            errors.append("Manifest 'renderer' must be a non-empty relative path string")
        elif not (repo_root / renderer).is_file():
            errors.append(f"Declared renderer not found: {renderer}")

    surfaces = data.get("surfaces")
    if not isinstance(surfaces, list) or not surfaces:
        errors.append("Manifest 'surfaces' must be a non-empty list")
        return {"ok": False, "errors": errors, "surfaceCount": 0, "stateCount": 0}

    seen_surface_ids: set[str] = set()
    referenced_sources: set[str] = set()
    total_states = 0

    for idx, surface in enumerate(surfaces):
        if not isinstance(surface, dict):
            errors.append(f"Surface at index {idx} must be an object")
            continue
        sid = surface.get("id")
        if not isinstance(sid, str) or not sid.strip():
            errors.append(f"Surface at index {idx} missing non-empty 'id'")
            continue
        if sid in seen_surface_ids:
            errors.append(f"Duplicate surface id: {sid}")
        seen_surface_ids.add(sid)

        sources = surface.get("sources")
        if not isinstance(sources, list) or not sources:
            errors.append(f"Surface '{sid}' must declare a non-empty 'sources' list")
        else:
            for src in sources:
                if not isinstance(src, str) or not src.strip():
                    errors.append(f"Surface '{sid}' has invalid source entry: {src!r}")
                    continue
                referenced_sources.add(src)
                if not (repo_root / src).is_file():
                    errors.append(f"Surface '{sid}' source file does not exist: {src}")

        linked_tests = surface.get("linkedTests", [])
        if linked_tests is not None:
            if not isinstance(linked_tests, list):
                errors.append(f"Surface '{sid}' linkedTests must be a list")
            else:
                for test_path in linked_tests:
                    if not isinstance(test_path, str) or not test_path.strip():
                        errors.append(f"Surface '{sid}' has invalid linkedTest entry: {test_path!r}")
                        continue
                    if not (repo_root / test_path).is_file():
                        errors.append(f"Surface '{sid}' linked test does not exist: {test_path}")

        states = surface.get("states")
        if not isinstance(states, list) or not states:
            errors.append(f"Surface '{sid}' must declare a non-empty 'states' list")
            continue

        seen_state_ids: set[str] = set()
        for state in states:
            if not isinstance(state, dict):
                errors.append(f"Surface '{sid}' has non-object state entry")
                continue
            state_id = state.get("id")
            if not isinstance(state_id, str) or not state_id.strip():
                errors.append(f"Surface '{sid}' has state missing non-empty 'id'")
            elif state_id in seen_state_ids:
                errors.append(f"Surface '{sid}' has duplicate state id: {state_id}")
            else:
                seen_state_ids.add(state_id)

            rel_png = state.get("png")
            if not isinstance(rel_png, str) or not rel_png.strip() or not rel_png.endswith(".png"):
                errors.append(f"Surface '{sid}' state '{state_id}' has invalid png path: {rel_png!r}")
            else:
                pure = pathlib.PurePosixPath(rel_png)
                if pure.is_absolute() or ".." in pure.parts:
                    errors.append(f"Surface '{sid}' state '{state_id}' png path must stay relative: {rel_png}")
            total_states += 1

    shipping = discover_shipping_extension_files(repo_root)
    missing_refs = [f for f in shipping if f not in referenced_sources]
    for path in missing_refs:
        errors.append(f"Shipping extension file not referenced in manifest: {path}")

    return {
        "ok": not errors,
        "errors": errors,
        "surfaceCount": len(seen_surface_ids),
        "stateCount": total_states,
        "shippingCount": len(shipping),
        "referencedSources": sorted(referenced_sources),
    }


def verify_rendered_pngs(manifest_path: pathlib.Path, extensions_dir: pathlib.Path) -> list[str]:
    data = load_manifest(manifest_path)
    errors: list[str] = []
    for surface in data.get("surfaces", []):
        sid = surface.get("id", "?")
        for state in surface.get("states", []):
            rel_png = state.get("png", "")
            path = extensions_dir / rel_png
            if not path.is_file():
                errors.append(f"Missing PNG for {sid}/{state.get('id', '?')}: {path}")
                continue
            if path.stat().st_size == 0:
                errors.append(f"Empty PNG for {sid}/{state.get('id', '?')}: {path}")
                continue
            dims = png_dimensions(path)
            if dims is None or dims[0] <= 0 or dims[1] <= 0:
                errors.append(f"Corrupt/invalid PNG header for {sid}/{state.get('id', '?')}: {path}")
    return errors


def _rel_src(target: pathlib.Path, html_path: pathlib.Path) -> str:
    try:
        return pathlib.Path(os.path.relpath(target.resolve(), html_path.resolve().parent)).as_posix()
    except ValueError:
        return target.resolve().as_uri()


def _surface_lookup(manifest_path: pathlib.Path | None) -> tuple[dict[str, dict], dict[str, dict]]:
    surfaces: dict[str, dict] = {}
    states: dict[str, dict] = {}
    if manifest_path and manifest_path.is_file():
        data = load_manifest(manifest_path)
        for surface in data.get("surfaces", []):
            sid = surface.get("id", "")
            surfaces[sid] = surface
            for state in surface.get("states", []):
                png_key = pathlib.PurePosixPath(state.get("png", "")).as_posix()
                states[png_key] = {"surface": surface, "state": state}
    return surfaces, states


def build_contact_sheet(
    dirs: list[pathlib.Path],
    out_html: pathlib.Path,
    manifest_path: pathlib.Path | None = DEFAULT_MAP_PATH,
    title: str = "Shinphony Tier A Host UI Contact Sheet",
) -> dict:
    surfaces_meta, states_meta = _surface_lookup(manifest_path)
    groups: dict[str, dict] = {}
    total_images = 0

    for root_dir in dirs:
        if not root_dir.is_dir():
            continue
        root_label = root_dir.name
        for png_path in sorted(root_dir.rglob("*.png")):
            rel = png_path.relative_to(root_dir).as_posix()
            dims = png_dimensions(png_path)
            dim_text = f"{dims[0]}×{dims[1]} px" if dims else "unknown"
            meta = states_meta.get(rel)
            if meta:
                surface = meta["surface"]
                state = meta["state"]
                group_key = surface["id"]
                group_title = surface.get("title", group_key)
                group_meta = f"{surface.get('kind', 'surface')} · {surface.get('symbol', '')}"
                linked_tests = surface.get("linkedTests", [])
                card_label = state.get("label", state.get("id", png_path.stem))
                badges = []
                if state.get("theme"):
                    badges.append(str(state["theme"]))
                if state.get("dynamicType") and state["dynamicType"] != "large":
                    badges.append(str(state["dynamicType"]))
                if state.get("aod"):
                    badges.append("AOD")
                if state.get("stale"):
                    badges.append("stale")
            else:
                parent_rel = png_path.parent.relative_to(root_dir).as_posix()
                group_key = root_label if parent_rel == "." else f"{root_label}/{parent_rel}"
                group_title = group_key
                group_meta = str(root_dir)
                linked_tests = []
                card_label = png_path.stem
                badges = []

            group = groups.setdefault(
                group_key,
                {
                    "id": group_key,
                    "title": group_title,
                    "meta": group_meta,
                    "linkedTests": linked_tests,
                    "items": [],
                },
            )
            group["items"].append(
                {
                    "src": _rel_src(png_path, out_html),
                    "filename": rel,
                    "label": card_label,
                    "dims": dim_text,
                    "badges": badges,
                }
            )
            total_images += 1

    # Preserve manifest order first, then any extra groups alphabetically.
    ordered_keys = [sid for sid in surfaces_meta if sid in groups] + sorted(
        k for k in groups if k not in surfaces_meta
    )

    nav_links = "\n".join(
        f'<a href="#{html_lib.escape(groups[k]["id"])}">'
        f'{html_lib.escape(groups[k]["title"])} '
        f'<span class="count">{len(groups[k]["items"])}</span></a>'
        for k in ordered_keys
    )

    sections_html: list[str] = []
    for key in ordered_keys:
        group = groups[key]
        tests_html = ""
        if group["linkedTests"]:
            items = ", ".join(f"<code>{html_lib.escape(t)}</code>" for t in group["linkedTests"])
            tests_html = f'<p class="tests">Linked tests: {items}</p>'
        cards_html: list[str] = []
        for item in group["items"]:
            badge_spans = "".join(
                f'<span class="badge">{html_lib.escape(b)}</span>' for b in item["badges"]
            )
            cards_html.append(
                f'<figure class="card">'
                f'<div class="stage"><img src="{html_lib.escape(item["src"])}" '
                f'alt="{html_lib.escape(item["label"])}" loading="lazy"></div>'
                f'<figcaption>'
                f'<div class="card-title">{html_lib.escape(item["label"])} {badge_spans}</div>'
                f'<div class="card-meta"><code>{html_lib.escape(item["filename"])}</code>'
                f'<span>{html_lib.escape(item["dims"])}</span></div>'
                f'</figcaption>'
                f'</figure>'
            )
        sections_html.append(
            f'<section id="{html_lib.escape(group["id"])}">'
            f'<div class="section-head">'
            f'<h2>{html_lib.escape(group["title"])} '
            f'<span class="count">{len(group["items"])}</span></h2>'
            f'<div class="section-meta">{html_lib.escape(group["meta"])}</div>'
            f'</div>'
            f'{tests_html}'
            f'<div class="grid">{"".join(cards_html)}</div>'
            f'</section>'
        )

    generated_at = datetime.datetime.now(datetime.timezone.utc).strftime("%Y-%m-%d %H:%M UTC")
    page = f"""<!DOCTYPE html>
<html lang="en" data-theme="dark">
<head>
<meta charset="utf-8">
<meta name="viewport" content="width=device-width, initial-scale=1">
<title>{html_lib.escape(title)}</title>
<style>
  :root {{
    --bg: #111214;
    --panel: #1a1c20;
    --stage: #0a0b0c;
    --border: rgba(255, 255, 255, 0.12);
    --text: #ececef;
    --muted: #a1a4ad;
    --badge-bg: rgba(255, 255, 255, 0.08);
    --accent: #30d158;
  }}
  [data-theme="light"] {{
    --bg: #f4f5f7;
    --panel: #ffffff;
    --stage: #e9ecf0;
    --border: rgba(0, 0, 0, 0.12);
    --text: #111214;
    --muted: #525760;
    --badge-bg: rgba(0, 0, 0, 0.07);
    --accent: #1f7a35;
  }}
  * {{ box-sizing: border-box; }}
  body {{
    margin: 0;
    padding: 24px 28px 60px;
    background: var(--bg);
    color: var(--text);
    font: 14px/1.45 -apple-system, BlinkMacSystemFont, "SF Pro Text", sans-serif;
  }}
  header {{
    display: flex;
    flex-wrap: wrap;
    align-items: center;
    justify-content: space-between;
    gap: 12px;
    padding-bottom: 16px;
    border-bottom: 1px solid var(--border);
  }}
  h1 {{ margin: 0; font-size: 20px; font-weight: 650; }}
  .summary {{ color: var(--muted); font-size: 13px; margin-top: 4px; }}
  button#theme-toggle {{
    background: var(--panel);
    color: var(--text);
    border: 1px solid var(--border);
    border-radius: 999px;
    padding: 6px 14px;
    font: 600 12px/1 -apple-system, BlinkMacSystemFont, sans-serif;
    cursor: pointer;
  }}
  nav {{
    display: flex;
    flex-wrap: wrap;
    gap: 8px;
    margin: 16px 0 24px;
  }}
  nav a {{
    text-decoration: none;
    color: var(--text);
    background: var(--panel);
    border: 1px solid var(--border);
    border-radius: 999px;
    padding: 5px 12px;
    font-size: 12px;
  }}
  .count {{
    color: var(--muted);
    font-variant-numeric: tabular-nums;
    margin-left: 4px;
  }}
  section {{ margin-top: 28px; }}
  .section-head {{
    display: flex;
    flex-wrap: wrap;
    align-items: baseline;
    justify-content: space-between;
    gap: 8px;
    margin-bottom: 10px;
  }}
  h2 {{ margin: 0; font-size: 16px; font-weight: 650; }}
  .section-meta {{ color: var(--muted); font-size: 12px; font-family: ui-monospace, SFMono-Regular, monospace; }}
  .tests {{ color: var(--muted); font-size: 12px; margin: 0 0 12px; }}
  .grid {{
    display: grid;
    grid-template-columns: repeat(auto-fill, minmax(300px, 1fr));
    gap: 14px;
  }}
  .card {{
    margin: 0;
    background: var(--panel);
    border: 1px solid var(--border);
    border-radius: 12px;
    overflow: hidden;
    display: flex;
    flex-direction: column;
  }}
  .stage {{
    background: var(--stage);
    padding: 16px;
    min-height: 84px;
    display: flex;
    align-items: center;
    justify-content: center;
    flex: 1;
  }}
  .stage img {{
    max-width: 100%;
    height: auto;
    display: block;
    border-radius: 4px;
  }}
  figcaption {{
    padding: 10px 12px;
    border-top: 1px solid var(--border);
  }}
  .card-title {{ font-weight: 600; font-size: 13px; margin-bottom: 4px; }}
  .card-meta {{
    display: flex;
    justify-content: space-between;
    gap: 8px;
    font-size: 11px;
    color: var(--muted);
    font-variant-numeric: tabular-nums;
  }}
  .card-meta code {{
    font-family: ui-monospace, SFMono-Regular, monospace;
    overflow: hidden;
    text-overflow: ellipsis;
    white-space: nowrap;
  }}
  .badge {{
    display: inline-block;
    margin-left: 6px;
    padding: 1px 6px;
    border-radius: 999px;
    font-size: 10px;
    font-weight: 600;
    background: var(--badge-bg);
    color: var(--muted);
    text-transform: uppercase;
  }}
</style>
</head>
<body>
<header>
  <div>
    <h1>{html_lib.escape(title)}</h1>
    <div class="summary">{len(ordered_keys)} surface(s) · {total_images} PNG(s) · 0 simulators · {generated_at}</div>
  </div>
  <button id="theme-toggle" type="button">Switch to Light</button>
</header>
<nav>{nav_links}</nav>
{"".join(sections_html)}
<script>
  const btn = document.getElementById("theme-toggle");
  btn.addEventListener("click", () => {{
    const root = document.documentElement;
    const next = root.getAttribute("data-theme") === "dark" ? "light" : "dark";
    root.setAttribute("data-theme", next);
    btn.textContent = next === "dark" ? "Switch to Light" : "Switch to Dark";
  }});
</script>
</body>
</html>
"""
    out_html.parent.mkdir(parents=True, exist_ok=True)
    out_html.write_text(page, encoding="utf-8")
    return {"html": str(out_html), "surfaceCount": len(ordered_keys), "imageCount": total_images}


def parse_args(argv: list[str] | None = None) -> argparse.Namespace:
    parser = argparse.ArgumentParser(description="Tier A host UI catalog & contact-sheet builder")
    parser.add_argument("--map", dest="manifest", type=pathlib.Path, default=DEFAULT_MAP_PATH)
    parser.add_argument("--repo-root", type=pathlib.Path, default=REPO_ROOT)
    parser.add_argument("--check-coverage", action="store_true")
    parser.add_argument("--render-extensions", action="store_true")
    parser.add_argument("--contact-sheet", action="store_true")
    parser.add_argument("--dirs", nargs="+", type=pathlib.Path, default=[])
    parser.add_argument("--out", type=pathlib.Path)
    return parser.parse_args(argv)


def main(argv: list[str] | None = None) -> int:
    args = parse_args(argv)
    if not (args.check_coverage or args.render_extensions or args.contact_sheet):
        print("ui_atlas_host: specify --check-coverage, --render-extensions, or --contact-sheet", file=sys.stderr)
        return 2

    if args.check_coverage:
        report = check_coverage(args.manifest, args.repo_root)
        if not report["ok"]:
            for err in report["errors"]:
                print(f"FAIL: {err}", file=sys.stderr)
            print(f"extensions-map coverage: FAIL ({len(report['errors'])} error(s))", file=sys.stderr)
            return 1
        print(
            f"extensions-map coverage: ok ({report['surfaceCount']} surfaces, "
            f"{report['stateCount']} states, {report['shippingCount']} shipping files referenced)"
        )

    if args.render_extensions:
        if not args.out:
            print("ui_atlas_host: --render-extensions requires --out <dir>", file=sys.stderr)
            return 2
        ext_dir = args.out / "extensions"
        ext_dir.mkdir(parents=True, exist_ok=True)
        renderer = DEFAULT_RENDERER
        proc = subprocess.run(["bash", str(renderer), "--out", str(ext_dir)], check=False)
        if proc.returncode != 0:
            return proc.returncode
        errors = verify_rendered_pngs(args.manifest, ext_dir)
        if errors:
            for err in errors:
                print(f"FAIL: {err}", file=sys.stderr)
            return 1
        sheet_dirs = [ext_dir] + list(args.dirs)
        html_out = args.out / "contact-sheet.html"
        result = build_contact_sheet(sheet_dirs, html_out, manifest_path=args.manifest)
        print(
            f"render-extensions: ok ({result['surfaceCount']} surfaces, "
            f"{result['imageCount']} PNGs, sheet={result['html']})"
        )

    if args.contact_sheet:
        if not args.dirs or not args.out:
            print("ui_atlas_host: --contact-sheet requires --dirs <d1> [d2 ...] and --out <html-path>", file=sys.stderr)
            return 2
        result = build_contact_sheet(args.dirs, args.out, manifest_path=args.manifest)
        print(
            f"contact-sheet: ok ({result['surfaceCount']} surfaces, "
            f"{result['imageCount']} PNGs, sheet={result['html']})"
        )

    return 0


if __name__ == "__main__":
    raise SystemExit(main())
