#!/usr/bin/env python3
"""Unit tests for the Page Map UI Visual Atlas pipeline (issue #891)."""

from __future__ import annotations

import json
import os
import pathlib
import struct
import subprocess
import sys
import tempfile
import unittest
import zlib

ROOT = pathlib.Path(__file__).resolve().parent.parent
TOOL = ROOT / "tool" / "ui_atlas.py"
PAGE_MAP = ROOT / "docs" / "ui-atlas" / "page-map.json"
DEBUG_ATLAS_SWIFT = ROOT / "native-ios" / "App" / "DebugAtlasScenes.swift"
RELEASE_GUARD = ROOT / "native-ios" / "tool" / "checks.d" / "71-release-no-spike.sh"
SIMULATOR_PLACEHOLDER = "00000000-0000-0000-0000-000000000000"

sys.path.insert(0, str(ROOT / "tool"))


def make_solid_png(width: int, height: int, rgb: tuple[int, int, int]) -> bytes:
    """Create a valid minimal RGB PNG in pure Python stdlib (no PIL required)."""
    r, g, b = rgb
    row = bytes([0]) + bytes([r, g, b]) * width
    raw = row * height

    def chunk(tag: bytes, data: bytes) -> bytes:
        crc = zlib.crc32(tag + data) & 0xFFFFFFFF
        return struct.pack(">I", len(data)) + tag + data + struct.pack(">I", crc)

    ihdr = struct.pack(">IIBBBBB", width, height, 8, 2, 0, 0, 0)
    return (
        b"\x89PNG\r\n\x1a\n"
        + chunk(b"IHDR", ihdr)
        + chunk(b"IDAT", zlib.compress(raw, level=1))
        + chunk(b"IEND", b"")
    )


def make_split_png(
    width: int,
    height: int,
    left_rgb: tuple[int, int, int],
    right_rgb: tuple[int, int, int],
) -> bytes:
    """Create a valid RGB PNG whose left half is left_rgb and right half is right_rgb."""
    mid = width // 2
    row = (
        bytes([0])
        + bytes(left_rgb) * mid
        + bytes(right_rgb) * (width - mid)
    )
    raw = row * height

    def chunk(tag: bytes, data: bytes) -> bytes:
        crc = zlib.crc32(tag + data) & 0xFFFFFFFF
        return struct.pack(">I", len(data)) + tag + data + struct.pack(">I", crc)

    ihdr = struct.pack(">IIBBBBB", width, height, 8, 2, 0, 0, 0)
    return (
        b"\x89PNG\r\n\x1a\n"
        + chunk(b"IHDR", ihdr)
        + chunk(b"IDAT", zlib.compress(raw, level=1))
        + chunk(b"IEND", b"")
    )


def run_cli(*args: str, env: dict[str, str] | None = None) -> subprocess.CompletedProcess[str]:
    merged_env = os.environ.copy()
    if env is not None:
        merged_env.update(env)
    return subprocess.run(
        [sys.executable, str(TOOL), *args],
        cwd=ROOT,
        capture_output=True,
        text=True,
        env=merged_env,
    )


class PageMapSchemaAndCoverageTests(unittest.TestCase):
    def test_page_map_exists_and_valid_schema(self):
        self.assertTrue(PAGE_MAP.is_file(), f"Missing {PAGE_MAP}")
        data = json.loads(PAGE_MAP.read_text(encoding="utf-8"))
        self.assertEqual(data.get("version"), 1)
        self.assertIn("devices", data)
        self.assertIn("domains", data)
        self.assertIn("scenes", data)
        self.assertIn("exemptions", data)

        # Public map uses placeholders for dedicated local simulators (never 'booted').
        devices = data["devices"]
        self.assertEqual(devices["iphone"]["udid"], SIMULATOR_PLACEHOLDER)
        self.assertEqual(devices["ipad"]["udid"], SIMULATOR_PLACEHOLDER)
        self.assertEqual(devices["duo"]["udid"], SIMULATOR_PLACEHOLDER)
        self.assertIn("portrait", devices["ipad"]["orientations"])
        self.assertIn("landscape", devices["ipad"]["orientations"])

        # Unique scene IDs, valid domains & devices, non-empty VCs
        seen_ids: set[str] = set()
        valid_domains = set(data["domains"])
        valid_devices = set(devices.keys())
        self.assertGreaterEqual(len(data["scenes"]), 40, "Expected comprehensive scene coverage")
        for scene in data["scenes"]:
            sid = scene["id"]
            self.assertNotIn(sid, seen_ids, f"Duplicate scene id: {sid}")
            seen_ids.add(sid)
            self.assertIn(scene["domain"], valid_domains, f"Invalid domain in {sid}")
            self.assertTrue(scene.get("title"), f"Missing title in {sid}")
            self.assertTrue(scene.get("viewControllers"), f"Missing viewControllers in {sid}")
            self.assertTrue(scene.get("devices"), f"Missing devices in {sid}")
            for dev in scene["devices"]:
                self.assertIn(dev, valid_devices, f"Invalid device {dev} in {sid}")

        for exempt in data["exemptions"]:
            self.assertIn(".", exempt["viewController"], "Exemption must be Package.ClassName")
            self.assertTrue(exempt.get("reason", "").strip(), f"Missing reason for {exempt}")

    def test_check_coverage_cli_passes_on_repo(self):
        proc = run_cli("--check-coverage")
        self.assertEqual(proc.returncode, 0, f"stderr:\n{proc.stderr}\nstdout:\n{proc.stdout}")
        self.assertIn("0 unmapped", proc.stdout)
        self.assertIn("mapped", proc.stdout)
        self.assertIn("exempt", proc.stdout)

    def test_check_coverage_fails_on_unmapped_vc(self):
        with tempfile.TemporaryDirectory() as tmp:
            tmp_path = pathlib.Path(tmp)
            pkg_src = tmp_path / "native-ios" / "Packages" / "DemoUI" / "Sources" / "DemoUI"
            pkg_src.mkdir(parents=True)
            (pkg_src / "MappedViewController.swift").write_text(
                "public final class MappedViewController: UIViewController {}\n"
                "public final class UnmappedGhostViewController: UIViewController {}\n",
                encoding="utf-8",
            )
            page_map = tmp_path / "page-map.json"
            page_map.write_text(
                json.dumps(
                    {
                        "version": 1,
                        "devices": {
                            "iphone": {
                                "label": "iPhone",
                                "udid": SIMULATOR_PLACEHOLDER,
                                "orientations": ["portrait"],
                            }
                        },
                        "domains": ["demo"],
                        "scenes": [
                            {
                                "id": "demo-mapped",
                                "domain": "demo",
                                "title": "Mapped",
                                "presentation": "page",
                                "viewControllers": ["DemoUI.MappedViewController"],
                                "devices": ["iphone"],
                            }
                        ],
                        "exemptions": [],
                    }
                ),
                encoding="utf-8",
            )
            proc = run_cli(
                "--check-coverage",
                "--repo-root",
                str(tmp_path),
                "--page-map",
                str(page_map),
                "--no-swift-check",
            )
            self.assertNotEqual(proc.returncode, 0)
            combined = proc.stdout + proc.stderr
            self.assertIn("DemoUI.UnmappedGhostViewController", combined)

    def test_check_coverage_catches_internal_sheet_overlay_popover_and_app_vcs(self):
        with tempfile.TemporaryDirectory() as tmp:
            tmp_path = pathlib.Path(tmp)
            pkg_src = tmp_path / "native-ios" / "Packages" / "DemoUI" / "Sources" / "DemoUI"
            app_dir = tmp_path / "native-ios" / "App"
            pkg_src.mkdir(parents=True)
            app_dir.mkdir(parents=True)
            (pkg_src / "InternalVCs.swift").write_text(
                "final class InternalModalViewController: UIViewController {}\n"
                "public final class CustomInspectSheet: UIViewController {}\n"
                "public final class CustomOverlayController: UIViewController {}\n"
                "public final class CustomPopoverController: UIViewController {}\n"
                "private final class HelperHostViewController: UIViewController {}\n",
                encoding="utf-8",
            )
            (app_dir / "AppScreens.swift").write_text(
                "final class AppHistoryViewController: UIViewController {}\n",
                encoding="utf-8",
            )
            (app_dir / "DebugOnlyHarnesses.swift").write_text(
                "final class DebugHarnessViewController: UIViewController {}\n",
                encoding="utf-8",
            )
            page_map = tmp_path / "page-map.json"
            page_map.write_text(
                json.dumps(
                    {
                        "version": 1,
                        "devices": {
                            "iphone": {
                                "label": "iPhone",
                                "udid": SIMULATOR_PLACEHOLDER,
                                "orientations": ["portrait"],
                            }
                        },
                        "domains": ["demo"],
                        "scenes": [
                            {
                                "id": "demo-one",
                                "domain": "demo",
                                "title": "One",
                                "presentation": "page",
                                "viewControllers": ["DemoUI.InternalModalViewController"],
                                "devices": ["iphone"],
                            }
                        ],
                        "exemptions": [],
                    }
                ),
                encoding="utf-8",
            )
            proc = run_cli(
                "--check-coverage",
                "--repo-root",
                str(tmp_path),
                "--page-map",
                str(page_map),
                "--no-swift-check",
            )
            self.assertNotEqual(proc.returncode, 0)
            combined = proc.stdout + proc.stderr
            self.assertIn("DemoUI.CustomInspectSheet", combined)
            self.assertIn("DemoUI.CustomOverlayController", combined)
            self.assertIn("DemoUI.CustomPopoverController", combined)
            self.assertIn("App.AppHistoryViewController", combined)
            self.assertNotIn("HelperHostViewController", combined)
            self.assertNotIn("DebugHarnessViewController", combined)

    def test_debug_atlas_scenes_covers_every_page_map_scene(self):
        self.assertTrue(DEBUG_ATLAS_SWIFT.is_file(), f"Missing {DEBUG_ATLAS_SWIFT}")
        swift_src = DEBUG_ATLAS_SWIFT.read_text(encoding="utf-8")
        self.assertIn("#if DEBUG", swift_src)
        self.assertIn("-ShinAtlasScene", swift_src)
        self.assertIn("-ShinAtlasTheme", swift_src)
        self.assertIn("-ShinAtlasCategory", swift_src)
        data = json.loads(PAGE_MAP.read_text(encoding="utf-8"))
        for scene in data["scenes"]:
            sid = scene["id"]
            self.assertIn(f'"{sid}"', swift_src, f"DebugAtlasScenes.swift does not handle scene '{sid}'")

    def test_release_guard_forbids_debug_atlas(self):
        guard_text = RELEASE_GUARD.read_text(encoding="utf-8")
        self.assertIn("DebugAtlas", guard_text)
        proc = subprocess.run(
            ["bash", str(RELEASE_GUARD), "--self-test"],
            cwd=ROOT,
            capture_output=True,
            text=True,
        )
        self.assertEqual(proc.returncode, 0, proc.stdout + proc.stderr)


class SimDryRunAndGuardTests(unittest.TestCase):
    def test_mode_sim_print_command_dry_run(self):
        proc = run_cli(
            "--mode", "sim", "--print-command", "--devices", "iphone,ipad,duo",
            "--theme", "light", "--dynamic-type", "ax3",
        )
        self.assertEqual(proc.returncode, 0, f"stderr:\n{proc.stderr}\nstdout:\n{proc.stdout}")
        out = proc.stdout
        for device in ("iphone", "ipad-portrait", "ipad-landscape", "duo"):
            self.assertIn(f"# {device} (", out)
        self.assertEqual(out.count(f"-destination id={SIMULATOR_PLACEHOLDER}"), 4)
        self.assertIn("UIAtlasCaptureTests", out)
        self.assertIn("TEST_RUNNER_SHIN_ATLAS_SCENES=", out)
        self.assertIn("TEST_RUNNER_SHIN_ATLAS_OUT=", out)
        self.assertIn("TEST_RUNNER_SHIN_ATLAS_THEME=light", out)
        self.assertIn("TEST_RUNNER_SHIN_ATLAS_CATEGORY=ax3", out)
        self.assertIn("landscape", out)
        self.assertNotIn("booted", out.lower())

    def test_mode_sim_refuses_without_sim_test_astra(self):
        env = {k: v for k, v in os.environ.items() if k != "SIM_TEST_ASTRA"}
        proc = subprocess.run(
            [sys.executable, str(TOOL), "--mode", "sim", "--devices", "iphone"],
            cwd=ROOT,
            capture_output=True,
            text=True,
            env=env,
        )
        self.assertEqual(proc.returncode, 5, f"Expected exit 5 without SIM_TEST_ASTRA=1, got {proc.returncode}: {proc.stderr}")
        self.assertIn("SIM_TEST_ASTRA=1", proc.stderr)


class RetentionAndAssembleTests(unittest.TestCase):
    def test_prune_only_keeps_exact_three_newest_of_five(self):
        with tempfile.TemporaryDirectory() as tmp:
            root = pathlib.Path(tmp)
            runs = [
                "20261218-0900-aaaa111",
                "20261219-1030-bbbb222",
                "20261220-1415-cccc333",
                "20261221-0800-dddd444",
                "20261221-1745-eeee555",
            ]
            for name in runs:
                d = root / name
                d.mkdir()
                (d / "index.html").write_text("<html></html>", encoding="utf-8")
            # Non-run scratch file/dir should NOT be deleted by pruning
            (root / "README.txt").write_text("keep", encoding="utf-8")

            proc = run_cli("--prune-only", "--out-root", str(root), "--keep", "3")
            self.assertEqual(proc.returncode, 0, proc.stdout + proc.stderr)

            remaining_runs = sorted(p.name for p in root.iterdir() if p.is_dir())
            self.assertEqual(
                remaining_runs,
                [
                    "20261220-1415-cccc333",
                    "20261221-0800-dddd444",
                    "20261221-1745-eeee555",
                ],
            )
            self.assertTrue((root / "README.txt").is_file())

    def test_assemble_generates_webp_contact_sheets_index_and_brief_with_pruning(self):
        with tempfile.TemporaryDirectory() as tmp:
            atlas_root = pathlib.Path(tmp) / "ui-atlas"
            atlas_root.mkdir()
            # Pre-seed 4 older runs so assembling the 5th triggers --keep 3 pruning!
            for old in [
                "20261217-1000-1111111",
                "20261218-1000-2222222",
                "20261219-1000-3333333",
                "20261220-1000-4444444",
            ]:
                (atlas_root / old).mkdir()

            run_dir = atlas_root / "20261221-1800-abcdef1"
            raw_iphone = run_dir / "raw" / "iphone"
            raw_ipad = run_dir / "raw" / "ipad-landscape"
            raw_iphone.mkdir(parents=True)
            raw_ipad.mkdir(parents=True)

            # Write valid mock PNGs for two domains
            (raw_iphone / "home-dashboard.png").write_bytes(make_solid_png(220, 440, (24, 48, 36)))
            (raw_iphone / "home-session-switcher.png").write_bytes(make_solid_png(220, 440, (30, 60, 46)))
            (raw_iphone / "settings-root.png").write_bytes(make_solid_png(220, 440, (28, 32, 48)))
            (raw_ipad / "home-dashboard.png").write_bytes(make_solid_png(480, 360, (20, 42, 34)))

            proc = run_cli(
                "--mode",
                "assemble",
                "--input-dir",
                str(run_dir),
                "--out-root",
                str(atlas_root),
                "--keep",
                "3",
            )
            self.assertEqual(proc.returncode, 0, f"stderr:\n{proc.stderr}\nstdout:\n{proc.stdout}")

            # 1. WebP captures created
            webp_home = run_dir / "captures" / "iphone" / "home-dashboard.webp"
            self.assertTrue(webp_home.is_file(), f"Missing {webp_home}")
            webp_bytes = webp_home.read_bytes()
            self.assertEqual(webp_bytes[:4], b"RIFF")
            self.assertEqual(webp_bytes[8:12], b"WEBP")

            # 2. Labeled per-domain contact sheets created (valid JPEG)
            sheet_home_iphone = run_dir / "sheets" / "home-iphone.jpg"
            sheet_home_ipad = run_dir / "sheets" / "home-ipad-landscape.jpg"
            sheet_settings = run_dir / "sheets" / "settings-iphone.jpg"
            for sheet in (sheet_home_iphone, sheet_home_ipad, sheet_settings):
                self.assertTrue(sheet.is_file(), f"Missing contact sheet {sheet}")
                jpg_bytes = sheet.read_bytes()
                self.assertEqual(jpg_bytes[:2], b"\xff\xd8", f"{sheet} is not a JPEG")
                self.assertGreater(len(jpg_bytes), 500)

            # 3. Standalone dark-mode index.html review board
            index_html = run_dir / "index.html"
            self.assertTrue(index_html.is_file())
            html = index_html.read_text(encoding="utf-8")
            self.assertIn("home-dashboard", html)
            self.assertIn("settings-root", html)
            self.assertIn("lightbox", html.lower())
            self.assertIn("sheets/home-iphone.jpg", html)

            # 4. REVIEW_BRIEF.md for Carbon / independent reviewer
            brief_md = run_dir / "REVIEW_BRIEF.md"
            self.assertTrue(brief_md.is_file())
            brief = brief_md.read_text(encoding="utf-8")
            self.assertIn("UI Visual Atlas", brief)
            self.assertIn("sheets/home-iphone.jpg", brief)
            self.assertIn("index.html", brief)

            # 5. Rolling --keep 3 retention pruned the 2 oldest runs, and --mode assemble stays non-destructive on raw/
            self.assertTrue((run_dir / "raw" / "iphone" / "home-dashboard.png").is_file())
            remaining = sorted(p.name for p in atlas_root.iterdir() if p.is_dir())
            self.assertEqual(
                remaining,
                [
                    "20261219-1000-3333333",
                    "20261220-1000-4444444",
                    "20261221-1800-abcdef1",
                ],
            )

    def test_sim_finalize_deletes_raw_by_default_and_respects_keep_raw(self):
        import ui_atlas

        with tempfile.TemporaryDirectory() as tmp:
            atlas_root = pathlib.Path(tmp) / "ui-atlas"

            # Default (keep_raw=False): raw/ deleted after WebP assembly succeeds
            run_default = atlas_root / "20261221-1810-1111111"
            raw_default = run_default / "raw" / "iphone"
            raw_default.mkdir(parents=True)
            (raw_default / "home-dashboard.png").write_bytes(make_solid_png(160, 320, (24, 48, 36)))

            res_default = ui_atlas.finalize_sim_run(
                run_dir=run_default,
                page_map_path=PAGE_MAP,
                repo_root=ROOT,
                out_root=atlas_root,
                keep=3,
                keep_raw=False,
            )
            self.assertTrue(res_default["removedRaw"])
            self.assertFalse((run_default / "raw").exists())
            self.assertTrue((run_default / "captures" / "iphone" / "home-dashboard.webp").is_file())
            self.assertTrue((run_default / "sheets" / "home-iphone.jpg").is_file())

            # With keep_raw=True: raw/ retained alongside WebP captures
            run_kept = atlas_root / "20261221-1820-2222222"
            raw_kept = run_kept / "raw" / "iphone"
            raw_kept.mkdir(parents=True)
            (raw_kept / "home-dashboard.png").write_bytes(make_solid_png(160, 320, (24, 48, 36)))

            res_kept = ui_atlas.finalize_sim_run(
                run_dir=run_kept,
                page_map_path=PAGE_MAP,
                repo_root=ROOT,
                out_root=atlas_root,
                keep=3,
                keep_raw=True,
            )
            self.assertFalse(res_kept["removedRaw"])
            self.assertTrue((run_kept / "raw" / "iphone" / "home-dashboard.png").is_file())
            self.assertTrue((run_kept / "captures" / "iphone" / "home-dashboard.webp").is_file())

    def test_assemble_auto_rotates_landscape_portrait_png_90_ccw_and_leaves_others_alone(self):
        import ui_atlas

        with tempfile.TemporaryDirectory() as tmp:
            atlas_root = pathlib.Path(tmp) / "ui-atlas"
            run_dir = atlas_root / "20261221-1900-abcdef1"
            raw_ipad_land = run_dir / "raw" / "ipad-landscape"
            raw_iphone = run_dir / "raw" / "iphone"
            raw_ipad_land.mkdir(parents=True)
            raw_iphone.mkdir(parents=True)

            # 120x240 (width < height) in ipad-landscape: left=blue, right=red.
            # After 90 deg CCW rotation -> 240x120 with top=red, bottom=blue.
            (raw_ipad_land / "home-dashboard.png").write_bytes(
                make_split_png(120, 240, left_rgb=(0, 0, 255), right_rgb=(255, 0, 0))
            )
            # Already-landscape 240x120 in ipad-landscape must NOT be rotated.
            (raw_ipad_land / "settings-root.png").write_bytes(make_solid_png(240, 120, (30, 50, 70)))
            # Portrait 120x240 in iphone must NOT be rotated.
            (raw_iphone / "home-dashboard.png").write_bytes(make_solid_png(120, 240, (24, 48, 36)))

            proc = run_cli(
                "--mode",
                "assemble",
                "--input-dir",
                str(run_dir),
                "--out-root",
                str(atlas_root),
                "--keep",
                "3",
            )
            self.assertEqual(proc.returncode, 0, f"stderr:\n{proc.stderr}\nstdout:\n{proc.stdout}")

            rotated_webp = run_dir / "captures" / "ipad-landscape" / "home-dashboard.webp"
            self.assertEqual(
                ui_atlas.image_dimensions(rotated_webp),
                (240, 120),
                "ipad-landscape capture with width < height must be rotated 90 deg CCW to landscape",
            )
            # Verify rotation direction is 90 deg CCW (original right=red -> top, original left=blue -> bottom).
            rgb = ui_atlas._decode_scaled_rgb(rotated_webp, 240, 120)
            top_px = (rgb[0], rgb[1], rgb[2])
            bot_off = (119 * 240) * 3
            bot_px = (rgb[bot_off], rgb[bot_off + 1], rgb[bot_off + 2])
            self.assertGreater(top_px[0], 200, f"expected red top pixel after 90 CCW, got {top_px}")
            self.assertLess(top_px[2], 50, f"expected red top pixel after 90 CCW, got {top_px}")
            self.assertGreater(bot_px[2], 200, f"expected blue bottom pixel after 90 CCW, got {bot_px}")
            self.assertLess(bot_px[0], 50, f"expected blue bottom pixel after 90 CCW, got {bot_px}")

            # Manifest records upright dimensions.
            manifest = json.loads((run_dir / "manifest.json").read_text(encoding="utf-8"))
            entry = next(
                c for c in manifest["captures"]
                if c["device"] == "ipad-landscape" and c["id"] == "home-dashboard"
            )
            self.assertEqual((entry["width"], entry["height"]), (240, 120))

            # Already-landscape and portrait captures keep their original dimensions.
            self.assertEqual(
                ui_atlas.image_dimensions(run_dir / "captures" / "ipad-landscape" / "settings-root.webp"),
                (240, 120),
            )
            self.assertEqual(
                ui_atlas.image_dimensions(run_dir / "captures" / "iphone" / "home-dashboard.webp"),
                (120, 240),
            )


if __name__ == "__main__":
    unittest.main()
