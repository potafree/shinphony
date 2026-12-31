#!/usr/bin/env python3
"""Unit tests for tool/ui_atlas_host.py and docs/ui-atlas/extensions-map.json."""

from __future__ import annotations

import json
import pathlib
import struct
import sys
import tempfile
import unittest
import zlib

REPO_ROOT = pathlib.Path(__file__).resolve().parent.parent
sys.path.insert(0, str(REPO_ROOT / "tool"))

import ui_atlas_host  # noqa: E402


def write_test_png(path: pathlib.Path, width: int, height: int) -> None:
    def chunk(tag: bytes, payload: bytes) -> bytes:
        return struct.pack(">I", len(payload)) + tag + payload + struct.pack(">I", zlib.crc32(tag + payload) & 0xFFFFFFFF)

    ihdr = struct.pack(">IIBBBBB", width, height, 8, 2, 0, 0, 0)
    raw = b"".join(b"\x00" + (b"\x21\x21\x21" * width) for _ in range(height))
    data = b"\x89PNG\r\n\x1a\n" + chunk(b"IHDR", ihdr) + chunk(b"IDAT", zlib.compress(raw)) + chunk(b"IEND", b"")
    path.parent.mkdir(parents=True, exist_ok=True)
    path.write_bytes(data)


class UiAtlasHostTests(unittest.TestCase):
    def _make_fake_repo(self, root: pathlib.Path) -> pathlib.Path:
        for rel in [
            "native-ios/Extensions/TaskActivity/TaskActivityView.swift",
            "native-ios/Extensions/TaskActivity/HostPulseWidget.swift",
            "native-ios/Extensions/NotificationService/NotificationService.swift",
            "native-ios/Extensions/NotificationService/Tests/delivered_facts.swift",
            "native-ios/tool/render_extensions_catalog.sh",
        ]:
            target = root / rel
            target.parent.mkdir(parents=True, exist_ok=True)
            target.write_text("// stub\n", encoding="utf-8")
        return root

    def _valid_manifest(self) -> dict:
        return {
            "version": 1,
            "renderer": "native-ios/tool/render_extensions_catalog.sh",
            "surfaces": [
                {
                    "id": "lock-screen",
                    "title": "Lock Screen",
                    "kind": "swiftui-extension",
                    "symbol": "TaskActivityView",
                    "sources": ["native-ios/Extensions/TaskActivity/TaskActivityView.swift"],
                    "states": [
                        {"id": "working", "png": "lock-screen/working.png", "label": "Working", "theme": "dark"},
                    ],
                },
                {
                    "id": "widgets",
                    "title": "Widgets",
                    "kind": "swiftui-extension",
                    "symbol": "HostPulseContent",
                    "sources": ["native-ios/Extensions/TaskActivity/HostPulseWidget.swift"],
                    "states": [
                        {"id": "medium", "png": "widgets/medium.png", "label": "Medium", "theme": "dark"},
                    ],
                },
                {
                    "id": "nse",
                    "title": "Notification Service",
                    "kind": "payload-contract",
                    "symbol": "NotificationService",
                    "sources": ["native-ios/Extensions/NotificationService/NotificationService.swift"],
                    "linkedTests": ["native-ios/Extensions/NotificationService/Tests/delivered_facts.swift"],
                    "states": [
                        {"id": "banner-full", "png": "nse/banner-full.png", "label": "Full", "theme": "dark"},
                    ],
                },
            ],
        }

    def test_repo_extensions_map_passes_coverage(self) -> None:
        report = ui_atlas_host.check_coverage(
            REPO_ROOT / "docs" / "ui-atlas" / "extensions-map.json",
            REPO_ROOT,
        )
        self.assertTrue(report["ok"], f"Unexpected errors: {report['errors']}")
        self.assertEqual(report["surfaceCount"], 5)
        self.assertGreaterEqual(report["stateCount"], 34)
        self.assertEqual(report["shippingCount"], 5)

    def test_missing_shipping_file_reference_is_rejected(self) -> None:
        with tempfile.TemporaryDirectory() as tmp:
            root = self._make_fake_repo(pathlib.Path(tmp))
            manifest = self._valid_manifest()
            manifest["surfaces"] = [s for s in manifest["surfaces"] if s["id"] != "widgets"]
            manifest_path = root / "extensions-map.json"
            manifest_path.write_text(json.dumps(manifest), encoding="utf-8")

            report = ui_atlas_host.check_coverage(manifest_path, root)
            self.assertFalse(report["ok"])
            self.assertTrue(any("HostPulseWidget.swift" in e for e in report["errors"]))

    def test_missing_declared_source_file_is_rejected(self) -> None:
        with tempfile.TemporaryDirectory() as tmp:
            root = self._make_fake_repo(pathlib.Path(tmp))
            manifest = self._valid_manifest()
            manifest["surfaces"][0]["sources"].append("native-ios/Extensions/TaskActivity/DoesNotExist.swift")
            manifest_path = root / "extensions-map.json"
            manifest_path.write_text(json.dumps(manifest), encoding="utf-8")

            report = ui_atlas_host.check_coverage(manifest_path, root)
            self.assertFalse(report["ok"])
            self.assertTrue(any("DoesNotExist.swift" in e for e in report["errors"]))

    def test_duplicate_surface_and_state_ids_rejected(self) -> None:
        with tempfile.TemporaryDirectory() as tmp:
            root = self._make_fake_repo(pathlib.Path(tmp))
            manifest = self._valid_manifest()
            manifest["surfaces"].append(dict(manifest["surfaces"][0]))
            manifest["surfaces"][0]["states"].append(
                {"id": "working", "png": "lock-screen/dup.png", "label": "Dup"}
            )
            manifest_path = root / "extensions-map.json"
            manifest_path.write_text(json.dumps(manifest), encoding="utf-8")

            report = ui_atlas_host.check_coverage(manifest_path, root)
            self.assertFalse(report["ok"])
            self.assertTrue(any("Duplicate surface id" in e for e in report["errors"]))
            self.assertTrue(any("duplicate state id" in e for e in report["errors"]))

    def test_missing_linked_test_and_path_traversal_rejected(self) -> None:
        with tempfile.TemporaryDirectory() as tmp:
            root = self._make_fake_repo(pathlib.Path(tmp))
            manifest = self._valid_manifest()
            manifest["surfaces"][2]["linkedTests"].append("native-ios/Extensions/NotificationService/Tests/missing.swift")
            manifest["surfaces"][0]["states"][0]["png"] = "../escape.png"
            manifest_path = root / "extensions-map.json"
            manifest_path.write_text(json.dumps(manifest), encoding="utf-8")

            report = ui_atlas_host.check_coverage(manifest_path, root)
            self.assertFalse(report["ok"])
            self.assertTrue(any("missing.swift" in e for e in report["errors"]))
            self.assertTrue(any("must stay relative" in e for e in report["errors"]))

    def test_verify_rendered_pngs_detects_missing_and_empty(self) -> None:
        with tempfile.TemporaryDirectory() as tmp:
            root = self._make_fake_repo(pathlib.Path(tmp))
            manifest_path = root / "extensions-map.json"
            manifest_path.write_text(json.dumps(self._valid_manifest()), encoding="utf-8")
            ext_dir = root / "out"
            write_test_png(ext_dir / "lock-screen/working.png", 120, 40)
            (ext_dir / "widgets").mkdir(parents=True)
            (ext_dir / "widgets/medium.png").write_bytes(b"")

            errors = ui_atlas_host.verify_rendered_pngs(manifest_path, ext_dir)
            self.assertEqual(len(errors), 2)
            self.assertTrue(any("Empty PNG" in e for e in errors))
            self.assertTrue(any("Missing PNG" in e for e in errors))

    def test_contact_sheet_combines_multiple_dirs_and_is_self_contained(self) -> None:
        with tempfile.TemporaryDirectory() as tmp:
            root = self._make_fake_repo(pathlib.Path(tmp))
            manifest_path = root / "extensions-map.json"
            manifest_path.write_text(json.dumps(self._valid_manifest()), encoding="utf-8")

            ext_dir = root / "extensions"
            host_dir = root / "catalyst"
            write_test_png(ext_dir / "lock-screen/working.png", 393, 116)
            write_test_png(ext_dir / "widgets/medium.png", 338, 158)
            write_test_png(ext_dir / "nse/banner-full.png", 393, 134)
            write_test_png(host_dir / "files-preview.png", 1179, 2556)

            out_html = root / "contact-sheet.html"
            result = ui_atlas_host.build_contact_sheet(
                [ext_dir, host_dir],
                out_html,
                manifest_path=manifest_path,
            )
            self.assertEqual(result["imageCount"], 4)
            self.assertEqual(result["surfaceCount"], 4)

            content = out_html.read_text(encoding="utf-8")
            self.assertIn('<meta charset="utf-8">', content)
            self.assertIn("data-theme=\"dark\"", content)
            self.assertIn("Switch to Light", content)
            self.assertIn("393×116 px", content)
            self.assertIn("1179×2556 px", content)
            self.assertIn("files-preview.png", content)
            self.assertIn("delivered_facts.swift", content)
            self.assertNotIn("http://", content)
            self.assertNotIn("https://", content)


if __name__ == "__main__":
    unittest.main()
