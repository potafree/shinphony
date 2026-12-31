#!/usr/bin/env python3
"""Unit tests for tool/check_maps.py JSON <-> Markdown parity, row fields, duplicates, summary, and stale-token guards."""
from __future__ import annotations

import json
import pathlib
import shutil
import sys
import tempfile
import unittest

TOOL_DIR = pathlib.Path(__file__).resolve().parent
REPO_ROOT = TOOL_DIR.parent
if str(TOOL_DIR) not in sys.path:
    sys.path.insert(0, str(TOOL_DIR))

import check_maps  # noqa: E402


class CheckMapsParityTests(unittest.TestCase):
    def _copy_maps_fixture(self, tmp: pathlib.Path) -> pathlib.Path:
        maps_dst = tmp / "docs" / "maps"
        shutil.copytree(REPO_ROOT / "docs" / "maps", maps_dst)
        return maps_dst

    def _run_fixture_checks(self, maps_dir: pathlib.Path, tmp: pathlib.Path) -> list[str]:
        errors: list[str] = []
        feat_count, tallies, domain_tallies, features_by_id = check_maps.check_feature_map(
            errors, maps_dir=maps_dir, repo_root=REPO_ROOT
        )
        prof_count, _sc, scenes_by_id, linked_count, tested_count = check_maps.check_ui_map(
            errors, maps_dir=maps_dir, repo_root=REPO_ROOT
        )
        check_maps.check_markdown_docs(
            errors,
            maps_dir=maps_dir,
            repo_root=tmp,
            feat_count=feat_count,
            tallies=tallies,
            domain_tallies=domain_tallies,
            features_by_id=features_by_id,
            prof_count=prof_count,
            scenes_by_id=scenes_by_id,
            linked_count=linked_count,
            tested_count=tested_count,
        )
        return errors

    def test_live_repo_maps_pass_cleanly(self) -> None:
        errors: list[str] = []
        feat_count, tallies, domain_tallies, features_by_id = check_maps.check_feature_map(errors)
        prof_count, scene_count, scenes_by_id, linked_count, tested_count = check_maps.check_ui_map(errors)
        check_maps.check_markdown_docs(
            errors,
            feat_count=feat_count,
            tallies=tallies,
            domain_tallies=domain_tallies,
            features_by_id=features_by_id,
            prof_count=prof_count,
            scenes_by_id=scenes_by_id,
            linked_count=linked_count,
            tested_count=tested_count,
        )
        self.assertEqual(errors, [])
        self.assertEqual(feat_count, 80)
        self.assertEqual(scene_count, 88)
        self.assertEqual(linked_count, 86)
        self.assertEqual(tested_count, 82)

    def test_rejects_feature_map_summary_drift(self) -> None:
        with tempfile.TemporaryDirectory(prefix="check-maps-test-") as td:
            tmp = pathlib.Path(td)
            maps_dir = self._copy_maps_fixture(tmp)
            fm_path = maps_dir / "feature-map.json"
            data = json.loads(fm_path.read_text(encoding="utf-8"))
            data["summary"]["totalFeatures"] = 81
            data["summary"]["byDomain"]["settings"]["total"] = 12
            data["summary"]["byFormFactor"]["phone"]["ios-only"] = 4
            fm_path.write_text(json.dumps(data, indent=2), encoding="utf-8")

            errors: list[str] = []
            check_maps.check_feature_map(errors, maps_dir=maps_dir, repo_root=REPO_ROOT)
            joined = "\n".join(errors)
            self.assertIn("summary.totalFeatures=81 != actual features length 80", joined)
            self.assertIn("summary.byDomain.settings.total=12 != computed 11", joined)
            self.assertIn("summary.byFormFactor.phone", joined)

    def test_rejects_ui_map_scene_row_drift(self) -> None:
        with tempfile.TemporaryDirectory(prefix="check-maps-test-") as td:
            tmp = pathlib.Path(td)
            maps_dir = self._copy_maps_fixture(tmp)
            ui_md = maps_dir / "UI_MAP.md"
            lines = [
                line
                for line in ui_md.read_text(encoding="utf-8").splitlines()
                if not line.startswith("| `android-shell-render` |")
            ]
            ui_md.write_text("\n".join(lines) + "\n", encoding="utf-8")

            errors = self._run_fixture_checks(maps_dir, tmp)
            joined = "\n".join(errors)
            self.assertIn("missing 1 scene row(s)", joined)
            self.assertIn("android-shell-render", joined)

    def test_rejects_stale_storekit_tokens_in_maps(self) -> None:
        for token in ("ShinCommerce", "ProPageViewController", "StoreKitSource"):
            with self.subTest(token=token):
                with tempfile.TemporaryDirectory(prefix="check-maps-test-") as td:
                    tmp = pathlib.Path(td)
                    maps_dir = self._copy_maps_fixture(tmp)
                    im_path = maps_dir / "INTERACTION_MAP.md"
                    im_path.write_text(
                        im_path.read_text(encoding="utf-8") + f"\n<!-- {token} -->\n",
                        encoding="utf-8",
                    )
                    errors = self._run_fixture_checks(maps_dir, tmp)
                    self.assertTrue(
                        any(token in e for e in errors),
                        f"expected error mentioning {token}, got {errors}",
                    )

    def test_rejects_wrong_ios_scene_id_in_ui_map_md(self) -> None:
        with tempfile.TemporaryDirectory(prefix="check-maps-test-") as td:
            tmp = pathlib.Path(td)
            maps_dir = self._copy_maps_fixture(tmp)
            ui_md = maps_dir / "UI_MAP.md"
            text = ui_md.read_text(encoding="utf-8")
            corrupted = text.replace(
                "| `android-home-dashboard` | `home` | `home-dashboard` |",
                "| `android-home-dashboard` | `home` | `home-empty` |",
                1,
            )
            self.assertNotEqual(text, corrupted)
            ui_md.write_text(corrupted, encoding="utf-8")

            errors = self._run_fixture_checks(maps_dir, tmp)
            joined = "\n".join(errors)
            self.assertIn("android-home-dashboard", joined)
            self.assertIn("iosSceneId='home-empty'", joined)

    def test_rejects_nonexistent_roborazzi_test_name(self) -> None:
        with tempfile.TemporaryDirectory(prefix="check-maps-test-") as td:
            tmp = pathlib.Path(td)
            maps_dir = self._copy_maps_fixture(tmp)
            um_path = maps_dir / "ui-map-android.json"
            data = json.loads(um_path.read_text(encoding="utf-8"))
            data["scenes"][0]["roborazziTest"] = "DoesNotExistRoborazziTest"
            um_path.write_text(json.dumps(data, indent=2), encoding="utf-8")

            errors = self._run_fixture_checks(maps_dir, tmp)
            joined = "\n".join(errors)
            self.assertIn("nonexistent Roborazzi test: DoesNotExistRoborazziTest", joined)

    def test_rejects_duplicate_scene_row_in_ui_map_md(self) -> None:
        with tempfile.TemporaryDirectory(prefix="check-maps-test-") as td:
            tmp = pathlib.Path(td)
            maps_dir = self._copy_maps_fixture(tmp)
            ui_md = maps_dir / "UI_MAP.md"
            lines = ui_md.read_text(encoding="utf-8").splitlines()
            dup_row = next(line for line in lines if line.startswith("| `android-home-dashboard` |"))
            idx = lines.index(dup_row)
            lines.insert(idx + 1, dup_row)
            ui_md.write_text("\n".join(lines) + "\n", encoding="utf-8")

            errors = self._run_fixture_checks(maps_dir, tmp)
            joined = "\n".join(errors)
            self.assertIn("duplicate scene row: android-home-dashboard", joined)

    def test_rejects_stale_ui_map_summary_total_scenes(self) -> None:
        with tempfile.TemporaryDirectory(prefix="check-maps-test-") as td:
            tmp = pathlib.Path(td)
            maps_dir = self._copy_maps_fixture(tmp)
            um_path = maps_dir / "ui-map-android.json"
            data = json.loads(um_path.read_text(encoding="utf-8"))
            data["summary"]["totalScenes"] = 53
            um_path.write_text(json.dumps(data, indent=2), encoding="utf-8")

            errors = self._run_fixture_checks(maps_dir, tmp)
            joined = "\n".join(errors)
            self.assertIn("ui-map-android.json summary.totalScenes=53 != computed 88", joined)

    def test_rejects_feature_phone_parity_to_gap_corruption_in_feature_map_md(self) -> None:
        with tempfile.TemporaryDirectory(prefix="check-maps-test-") as td:
            tmp = pathlib.Path(td)
            maps_dir = self._copy_maps_fixture(tmp)
            fmd = maps_dir / "FEATURE_MAP.md"
            text = fmd.read_text(encoding="utf-8")
            corrupted = text.replace(
                "| `home.continue-working-grid` | Continue Working Card Grid | `parity` | `parity` | `parity` |",
                "| `home.continue-working-grid` | Continue Working Card Grid | `gap` | `parity` | `parity` |",
                1,
            )
            self.assertNotEqual(text, corrupted)
            fmd.write_text(corrupted, encoding="utf-8")

            errors = self._run_fixture_checks(maps_dir, tmp)
            joined = "\n".join(errors)
            self.assertIn("home.continue-working-grid", joined)
            self.assertIn("phone='gap'", joined)


if __name__ == "__main__":
    unittest.main()
