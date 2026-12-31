#!/usr/bin/env python3
"""Validate cross-platform Shinphony maps under docs/maps/ against disk and page-map.json."""
from __future__ import annotations

import json
import pathlib
import re
import sys

REPO_ROOT = pathlib.Path(__file__).resolve().parent.parent
MAPS_DIR = REPO_ROOT / "docs" / "maps"
PAGE_MAP_PATH = REPO_ROOT / "docs" / "ui-atlas" / "page-map.json"
VALID_STATUSES = {"parity", "platform-native", "gap", "ios-only", "android-only"}
STATUS_ORDER = ("parity", "platform-native", "gap", "ios-only", "android-only")
FORM_FACTORS = ("phone", "tablet", "foldable")
STALE_MAP_TOKENS = ("ShinCommerce", "ProPageViewController", "StoreKitSource")
REQUIRED_ENGINE_IDS = {
    "ghostty-vt", "rex-snapshot", "libssh2-crypto", "cmarkdown-md4c",
    "cmermaid", "chc-message", "terminal-gpu-renderer", "remote-screen-codec-udp",
    "mosh-and-e2e-crypto",
}
REQUIRED_DOMAINS = {
    "home",
    "terminal",
    "files",
    "git",
    "screen",
    "settings",
    "server",
    "onboarding",
    "notify",
    "extensions",
}


def _strip_md_code(cell: str) -> str:
    s = cell.strip()
    if len(s) >= 2 and s.startswith("`") and s.endswith("`"):
        return s[1:-1].strip()
    return s


def _parse_md_code_list(cell: str) -> list[str]:
    s = cell.strip()
    if not s or s in {"—", "-", "None"}:
        return []
    return [_strip_md_code(part) for part in s.split(",") if part.strip()]


def _discover_android_test_names(repo_root: pathlib.Path) -> set[str]:
    android_root = repo_root / "native-android"
    if not android_root.is_dir():
        return set()
    names: set[str] = set()
    for pattern in ("**/src/test/**/*.kt", "**/src/androidTest/**/*.kt"):
        for path in android_root.glob(pattern):
            if not path.is_file():
                continue
            names.add(path.stem)
            text = path.read_text(encoding="utf-8", errors="ignore")
            for match in re.finditer(r"\bclass\s+([A-Za-z_][A-Za-z0-9_]*)\b", text):
                names.add(match.group(1))
    return names


def check_feature_map(
    errors: list[str],
    maps_dir: pathlib.Path | None = None,
    repo_root: pathlib.Path | None = None,
) -> tuple[int, dict[str, dict[str, int]], dict[str, dict[str, dict[str, int]]], dict[str, dict]]:
    maps_dir = maps_dir or MAPS_DIR
    repo_root = repo_root or REPO_ROOT
    p = maps_dir / "feature-map.json"
    if not p.is_file():
        errors.append(f"Missing {p.relative_to(repo_root)}")
        return 0, {}, {}, {}
    data = json.loads(p.read_text(encoding="utf-8"))
    if data.get("version") != 1:
        errors.append(f"feature-map.json expected version=1, got {data.get('version')!r}")
    features = data.get("features")
    if not isinstance(features, list) or not features:
        errors.append("feature-map.json has empty or non-list 'features'")
        return 0, {}, {}, {}

    seen_ids: set[str] = set()
    features_by_id: dict[str, dict] = {}
    seen_domains: set[str] = set()
    tallies: dict[str, dict[str, int]] = {
        ff: {s: 0 for s in VALID_STATUSES} for ff in FORM_FACTORS
    }
    domain_tallies: dict[str, dict[str, dict[str, int]]] = {}
    domain_totals: dict[str, int] = {}
    for idx, feat in enumerate(features):
        fid = feat.get("id")
        if not fid or not isinstance(fid, str):
            errors.append(f"feature[{idx}] missing string id")
            continue
        if fid in seen_ids:
            errors.append(f"Duplicate feature id: {fid}")
        seen_ids.add(fid)

        dom = feat.get("domain")
        if dom not in REQUIRED_DOMAINS:
            errors.append(f"Feature {fid} has unknown domain {dom!r}")
        else:
            seen_domains.add(dom)
            domain_totals[dom] = domain_totals.get(dom, 0) + 1
            if dom not in domain_tallies:
                domain_tallies[dom] = {ff: {s: 0 for s in VALID_STATUSES} for ff in FORM_FACTORS}

        ffs = feat.get("formFactors") or {}
        for ff in FORM_FACTORS:
            st = ffs.get(ff)
            if st not in VALID_STATUSES:
                errors.append(f"Feature {fid} invalid formFactors.{ff}={st!r}")
            else:
                tallies[ff][st] += 1
                if dom in domain_tallies:
                    domain_tallies[dom][ff][st] += 1

        for side in ("ios", "android"):
            block = feat.get(side) or {}
            for rel in block.get("files") or []:
                if not isinstance(rel, str) or not rel.strip():
                    continue
                if any(ch in rel for ch in ("*", "?")):
                    continue
                full = repo_root / rel
                if not full.exists():
                    errors.append(f"Feature {fid} references missing {side} path: {rel}")

        if fid not in features_by_id:
            features_by_id[fid] = {
                "id": fid,
                "domain": dom,
                "title": (feat.get("title") or "").strip(),
                "phone": ffs.get("phone"),
                "tablet": ffs.get("tablet"),
                "foldable": ffs.get("foldable"),
                "ios_packages": list((feat.get("ios") or {}).get("packages") or []),
                "android_modules": list((feat.get("android") or {}).get("modules") or []),
            }

    missing_domains = REQUIRED_DOMAINS - seen_domains
    if missing_domains:
        errors.append(f"feature-map.json missing domains: {sorted(missing_domains)}")

    # Verify summary section matches actual features list
    summary = data.get("summary")
    if not isinstance(summary, dict):
        errors.append("feature-map.json missing 'summary' object")
    else:
        if summary.get("totalFeatures") != len(features):
            errors.append(
                f"feature-map.json summary.totalFeatures={summary.get('totalFeatures')!r} "
                f"!= actual features length {len(features)}"
            )
        sum_by_ff = summary.get("byFormFactor")
        if not isinstance(sum_by_ff, dict):
            errors.append("feature-map.json summary missing 'byFormFactor'")
        else:
            for ff in FORM_FACTORS:
                expected_ff = {s: c for s, c in tallies[ff].items() if c > 0}
                actual_ff = {k: v for k, v in (sum_by_ff.get(ff) or {}).items() if v}
                if actual_ff != expected_ff:
                    errors.append(
                        f"feature-map.json summary.byFormFactor.{ff}={actual_ff} != computed {expected_ff}"
                    )
        sum_by_dom = summary.get("byDomain")
        if not isinstance(sum_by_dom, dict):
            errors.append("feature-map.json summary missing 'byDomain'")
        else:
            if set(sum_by_dom.keys()) != seen_domains:
                errors.append(
                    f"feature-map.json summary.byDomain keys {sorted(sum_by_dom.keys())} "
                    f"!= actual domains {sorted(seen_domains)}"
                )
            for dom in sorted(seen_domains):
                dom_sum = sum_by_dom.get(dom) or {}
                if dom_sum.get("total") != domain_totals[dom]:
                    errors.append(
                        f"feature-map.json summary.byDomain.{dom}.total={dom_sum.get('total')!r} "
                        f"!= computed {domain_totals[dom]}"
                    )
                for ff in FORM_FACTORS:
                    expected_dom_ff = {s: c for s, c in domain_tallies[dom][ff].items() if c > 0}
                    actual_dom_ff = {k: v for k, v in (dom_sum.get(ff) or {}).items() if v}
                    if actual_dom_ff != expected_dom_ff:
                        errors.append(
                            f"feature-map.json summary.byDomain.{dom}.{ff}={actual_dom_ff} "
                            f"!= computed {expected_dom_ff}"
                        )

    return len(features), tallies, domain_tallies, features_by_id


def check_ui_map(
    errors: list[str],
    maps_dir: pathlib.Path | None = None,
    page_map_path: pathlib.Path | None = None,
    repo_root: pathlib.Path | None = None,
) -> tuple[int, int, dict[str, dict], int, int]:
    maps_dir = maps_dir or MAPS_DIR
    repo_root = repo_root or REPO_ROOT
    page_map_path = page_map_path or (repo_root / "docs" / "ui-atlas" / "page-map.json")
    p = maps_dir / "ui-map-android.json"
    if not p.is_file():
        errors.append(f"Missing {p.relative_to(repo_root)}")
        return 0, 0, {}, 0, 0
    data = json.loads(p.read_text(encoding="utf-8"))
    if data.get("version") != 1:
        errors.append(f"ui-map-android.json expected version=1, got {data.get('version')!r}")

    profiles = data.get("profiles") or {}
    required_profiles = {
        "phone-portrait",
        "tablet-portrait",
        "tablet-landscape",
        "foldable-book",
        "foldable-tabletop",
    }
    if isinstance(profiles, dict):
        profile_keys = set(profiles.keys())
    elif isinstance(profiles, list):
        profile_keys = {x.get("id") for x in profiles if isinstance(x, dict)}
    else:
        profile_keys = set()
    missing_profiles = required_profiles - profile_keys
    if missing_profiles:
        errors.append(f"ui-map-android.json missing profiles: {sorted(missing_profiles)}")

    ios_scene_ids: set[str] = set()
    if page_map_path.is_file():
        pm = json.loads(page_map_path.read_text(encoding="utf-8"))
        ios_scene_ids = {s["id"] for s in pm.get("scenes", []) if "id" in s}

    android_test_names = _discover_android_test_names(repo_root)

    scenes = data.get("scenes") or []
    seen_scenes: set[str] = set()
    scenes_by_id: dict[str, dict] = {}
    linked_count = 0
    tested_count = 0
    for idx, sc in enumerate(scenes):
        sid = sc.get("id")
        if not sid:
            errors.append(f"ui-map scene[{idx}] missing id")
            continue
        if sid in seen_scenes:
            errors.append(f"Duplicate ui-map scene id: {sid}")
        seen_scenes.add(sid)
        ios_ref = sc.get("iosSceneId") or None
        if ios_ref:
            linked_count += 1
            if ios_scene_ids and ios_ref not in ios_scene_ids:
                errors.append(f"ui-map scene {sid} references unknown iOS page-map scene: {ios_ref}")
        robo_test = sc.get("roborazziTest") or None
        if robo_test:
            tested_count += 1
            if android_test_names and robo_test not in android_test_names:
                errors.append(f"ui-map scene {sid} references nonexistent Roborazzi test: {robo_test}")
        if sid not in scenes_by_id:
            scenes_by_id[sid] = {
                "id": sid,
                "domain": (sc.get("domain") or "").strip(),
                "iosSceneId": ios_ref,
                "androidModule": (sc.get("androidModule") or "").strip(),
                "composable": (sc.get("composable") or "").strip(),
                "roborazziTest": robo_test,
                "requiredFormFactors": [str(x).strip() for x in (sc.get("requiredFormFactors") or [])],
            }

    # Validate ui-map-android.json summary counts against actual profiles and scenes
    summary = data.get("summary")
    if not isinstance(summary, dict):
        errors.append("ui-map-android.json missing 'summary' object")
    else:
        expected_summary = {
            "totalProfiles": len(profile_keys),
            "totalScenes": len(scenes),
            "scenesWithExistingRoborazzi": tested_count,
            "scenesNeedingNewRoborazzi": len(scenes) - tested_count,
            "scenesMappedToIosPageMap": linked_count,
        }
        for key, expected_val in expected_summary.items():
            if summary.get(key) != expected_val:
                errors.append(
                    f"ui-map-android.json summary.{key}={summary.get(key)!r} != computed {expected_val}"
                )

    return len(profile_keys), len(scenes), scenes_by_id, linked_count, tested_count


def check_engine_map(errors: list[str]) -> int:
    path = MAPS_DIR / "engine-map.json"
    if not path.is_file():
        errors.append("Missing docs/maps/engine-map.json")
        return 0
    data = json.loads(path.read_text(encoding="utf-8"))
    if data.get("version") != 1:
        errors.append("engine-map.json expected version=1")
    engines = data.get("engines")
    if not isinstance(engines, list) or not engines:
        errors.append("engine-map.json must contain an engine list")
        return 0

    native_source_suffixes = {".c", ".cc", ".cpp", ".cxx", ".h", ".hpp"}
    ios_targets = {
        str(target.relative_to(REPO_ROOT))
        for target in REPO_ROOT.glob("native-ios/Packages/*/Sources/C*")
        if target.is_dir() and any(
            f.is_file() and f.suffix in native_source_suffixes for f in target.rglob("*")
        )
    }
    android_modules = {
        f":native:{target.name}"
        for target in REPO_ROOT.glob("native-android/native/*")
        if target.is_dir() and (
            (target / "build.gradle.kts").is_file() or (target / "build.gradle").is_file()
            or any(target.rglob("CMakeLists.txt"))
        )
    }
    ids: set[str] = set()
    registered_ios: set[str] = set()
    registered_android: set[str] = set()
    for engine in engines:
        eid = engine.get("id")
        if not isinstance(eid, str) or not eid or eid in ids:
            errors.append(f"Invalid or duplicate engine id {eid!r}")
            continue
        ids.add(eid)
        mode = engine.get("sharingMode")
        if mode not in {"shared-binary", "shared-source", "platform-native-equivalent"}:
            errors.append(f"Engine {eid} has invalid sharingMode {mode!r}")
        for field in ("name", "iosPackage", "androidModule", "targetBudget"):
            if not isinstance(engine.get(field), str) or not engine[field].strip():
                errors.append(f"Engine {eid} missing {field}")
        package = engine.get("iosPackage", "")
        if not (REPO_ROOT / "native-ios/Packages" / package / "Package.swift").is_file():
            errors.append(f"Engine {eid} missing iOS package {package}")
        sources = engine.get("iosSources") or []
        if not sources:
            errors.append(f"Engine {eid} missing iosSources")
        for source in sources:
            if not (REPO_ROOT / source).exists():
                errors.append(f"Engine {eid} missing iOS source {source}")
            registered_ios.add(source)
        module = engine.get("androidModule", "")
        registered_android.add(module)
        module_path = REPO_ROOT / "native-android" / module.strip(":").replace(":", "/")
        if not (module_path / "build.gradle.kts").is_file():
            errors.append(f"Engine {eid} missing Android module {module}")
        cmake = engine.get("androidCMake")
        cmake_text = ""
        if module.startswith(":native:"):
            if not cmake or not (REPO_ROOT / cmake).is_file():
                errors.append(f"Engine {eid} missing Android CMake {cmake}")
            elif not (REPO_ROOT / cmake).is_relative_to(module_path):
                errors.append(f"Engine {eid} Android CMake is outside {module}")
            else:
                cmake_text = re.sub(r"#.*$", "", (REPO_ROOT / cmake).read_text(), flags=re.MULTILINE)
        for field in ("iosBenchmark", "androidBenchmark"):
            benchmarks = engine.get(field)
            if isinstance(benchmarks, str):
                benchmarks = [benchmarks]
            if not isinstance(benchmarks, list) or not benchmarks:
                errors.append(f"Engine {eid} missing {field}")
            else:
                for benchmark in benchmarks:
                    if not isinstance(benchmark, str) or not (REPO_ROOT / benchmark).is_file():
                        errors.append(f"Engine {eid} missing {field}: {benchmark}")
        if mode == "shared-source":
            shared = engine.get("sharedSourceFiles") or []
            if not shared:
                errors.append(f"Engine {eid} has no sharedSourceFiles")
            for source in shared:
                if not (REPO_ROOT / source).is_file():
                    errors.append(f"Engine {eid} missing shared source {source}")
                if not re.search(r'(?<![\w/])\$\{SHINPHONY_REPO_ROOT\}/' + re.escape(source) + r'(?=[\s")]|$)', cmake_text):
                    errors.append(f"Engine {eid} CMake does not reference shared source {source}")
            discovered = {
                str(f.relative_to(REPO_ROOT))
                for source in sources
                for f in (REPO_ROOT / source).rglob("*")
                if f.is_file() and f.suffix in {".c", ".cc", ".cpp", ".cxx"}
            }
            for source in sorted(discovered - set(shared)):
                errors.append(f"Engine {eid} unregistered shared source {source}")

    for eid in sorted(REQUIRED_ENGINE_IDS - ids):
        errors.append(f"Engine inventory missing required engine: {eid}")
    for target in sorted(ios_targets - registered_ios):
        errors.append(f"Unregistered iOS native target: {target}")
    for module in sorted(android_modules - registered_android):
        errors.append(f"Unregistered Android native module: {module}")
    return len(engines)


def check_markdown_docs(
    errors: list[str],
    *,
    maps_dir: pathlib.Path | None = None,
    repo_root: pathlib.Path | None = None,
    feat_count: int = 0,
    tallies: dict[str, dict[str, int]] | None = None,
    domain_tallies: dict[str, dict[str, dict[str, int]]] | None = None,
    features_by_id: dict[str, dict] | None = None,
    prof_count: int = 0,
    scenes_by_id: dict[str, dict] | None = None,
    linked_count: int = 0,
    tested_count: int = 0,
) -> None:
    maps_dir = maps_dir or MAPS_DIR
    repo_root = repo_root or REPO_ROOT
    doc_texts: dict[str, str] = {}
    for name in ("FEATURE_MAP.md", "UI_MAP.md", "INTERACTION_MAP.md", "ENGINE_MAP.md", "README.md"):
        p = maps_dir / name
        if not p.is_file() or p.stat().st_size < 200:
            errors.append(f"Missing or empty {p.relative_to(repo_root)}")
        else:
            doc_texts[name] = p.read_text(encoding="utf-8")

    # Reject stale removed StoreKit/IAP paths or symbols across all map files
    for p in sorted(maps_dir.iterdir()):
        if not p.is_file() or p.suffix not in {".md", ".json"}:
            continue
        text = doc_texts.get(p.name) or p.read_text(encoding="utf-8")
        for token in STALE_MAP_TOKENS:
            if token in text:
                errors.append(f"{p.relative_to(repo_root)} contains stale removed reference: {token}")

    # README.md parity with feature-map.json feature total
    readme_text = doc_texts.get("README.md", "")
    if feat_count and readme_text:
        m = re.search(r"(\d+)\s+concrete user-facing features", readme_text)
        if not m or int(m.group(1)) != feat_count:
            got = m.group(1) if m else "missing"
            errors.append(f"docs/maps/README.md feature count ({got}) != feature-map.json ({feat_count})")

    # FEATURE_MAP.md parity with feature-map.json
    fmd = doc_texts.get("FEATURE_MAP.md", "")
    if feat_count and fmd and tallies and domain_tallies:
        m_tot = re.search(r"\*\*Total concrete user-facing features audited:\*\*\s*\*\*(\d+)\*\*", fmd)
        if not m_tot or int(m_tot.group(1)) != feat_count:
            got = m_tot.group(1) if m_tot else "missing"
            errors.append(f"docs/maps/FEATURE_MAP.md total features ({got}) != feature-map.json ({feat_count})")

        ff_labels = {
            "phone": "Phone",
            "tablet": "Tablet",
            "foldable": "Foldable",
        }
        for ff, label in ff_labels.items():
            row_re = re.compile(
                rf"^\|\s*{label}\b[^|]*\|\s*(\d+)\s*\|\s*(\d+)\s*\|\s*(\d+)\s*\|\s*(\d+)\s*\|\s*(\d+)\s*\|\s*(\d+)\s*\|$",
                re.MULTILINE,
            )
            m_row = row_re.search(fmd)
            expected_nums = (
                tallies[ff]["parity"],
                tallies[ff]["platform-native"],
                tallies[ff]["gap"],
                tallies[ff]["ios-only"],
                tallies[ff]["android-only"],
                feat_count,
            )
            if not m_row:
                errors.append(f"docs/maps/FEATURE_MAP.md missing Overall Form-Factor Scorecard row for {label}")
            else:
                actual_nums = tuple(int(m_row.group(i)) for i in range(1, 7))
                if actual_nums != expected_nums:
                    errors.append(
                        f"docs/maps/FEATURE_MAP.md {label} scorecard {actual_nums} != feature-map.json {expected_nums}"
                    )

        for dom in sorted(domain_tallies):
            dom_re = re.compile(
                rf"^\|\s*`{re.escape(dom)}`\s*\|\s*(\d+)\s*\|\s*([0-9 /]+)\|\s*([0-9 /]+)\|\s*([0-9 /]+)\|$",
                re.MULTILINE,
            )
            m_dom = dom_re.search(fmd)
            if not m_dom:
                errors.append(f"docs/maps/FEATURE_MAP.md missing Per-Domain Scorecard row for `{dom}`")
            else:
                dom_total = sum(domain_tallies[dom]["phone"].values())
                if int(m_dom.group(1)) != dom_total:
                    errors.append(
                        f"docs/maps/FEATURE_MAP.md domain `{dom}` total {m_dom.group(1)} != feature-map.json {dom_total}"
                    )
                for idx, ff in enumerate(FORM_FACTORS, start=2):
                    actual_tuple = tuple(int(x.strip()) for x in m_dom.group(idx).split("/"))
                    expected_tuple = tuple(domain_tallies[dom][ff][s] for s in STATUS_ORDER)
                    if actual_tuple != expected_tuple:
                        errors.append(
                            f"docs/maps/FEATURE_MAP.md domain `{dom}` {ff} {actual_tuple} != feature-map.json {expected_tuple}"
                        )

        if features_by_id is not None:
            current_domain: str | None = None
            md_features: dict[str, dict] = {}
            duplicate_md_features: list[str] = []
            for line in fmd.splitlines():
                m_head = re.match(r"^###\s+`([a-z0-9-]+)`\s*$", line.strip())
                if m_head:
                    current_domain = m_head.group(1)
                    continue
                if not re.match(r"^\|\s*`[a-z]+\.[a-z0-9-]+`\s*\|", line):
                    continue
                cols = [c.strip() for c in line.strip().strip("|").split("|")]
                if len(cols) < 7:
                    errors.append(f"docs/maps/FEATURE_MAP.md malformed feature row: {line[:80]}")
                    continue
                fid = _strip_md_code(cols[0])
                if fid in md_features:
                    duplicate_md_features.append(fid)
                    continue
                md_features[fid] = {
                    "id": fid,
                    "domain": current_domain,
                    "title": cols[1].strip(),
                    "phone": _strip_md_code(cols[2]),
                    "tablet": _strip_md_code(cols[3]),
                    "foldable": _strip_md_code(cols[4]),
                    "ios_packages": _parse_md_code_list(cols[5]),
                    "android_modules": _parse_md_code_list(cols[6]),
                }

            for dup in duplicate_md_features:
                errors.append(f"docs/maps/FEATURE_MAP.md duplicate feature row: {dup}")

            feature_ids = set(features_by_id.keys())
            md_feature_ids = set(md_features.keys())
            missing_in_md = sorted(feature_ids - md_feature_ids)
            extra_in_md = sorted(md_feature_ids - feature_ids)
            if missing_in_md:
                errors.append(f"docs/maps/FEATURE_MAP.md missing feature rows: {missing_in_md[:5]}")
            if extra_in_md:
                errors.append(f"docs/maps/FEATURE_MAP.md has extra feature rows not in JSON: {extra_in_md[:5]}")

            for fid in sorted(feature_ids & md_feature_ids):
                expected = features_by_id[fid]
                actual = md_features[fid]
                for field in ("domain", "title", "phone", "tablet", "foldable", "ios_packages", "android_modules"):
                    if actual[field] != expected[field]:
                        errors.append(
                            f"docs/maps/FEATURE_MAP.md feature `{fid}` {field}={actual[field]!r} "
                            f"!= feature-map.json {expected[field]!r}"
                        )

    # UI_MAP.md parity with ui-map-android.json
    umd = doc_texts.get("UI_MAP.md", "")
    if scenes_by_id is not None and umd:
        scene_ids = set(scenes_by_id.keys())
        expected_scenes = len(scene_ids)
        m_prof = re.search(r"-\s*\*\*Canonical profiles:\*\*\s*(\d+)", umd)
        if not m_prof or int(m_prof.group(1)) != prof_count:
            got = m_prof.group(1) if m_prof else "missing"
            errors.append(f"docs/maps/UI_MAP.md canonical profiles ({got}) != ui-map-android.json ({prof_count})")

        m_mapped = re.search(
            r"-\s*\*\*Mapped Android scenes:\*\*\s*(\d+)\s*\((\d+)\s+(?:linked|mapped)", umd
        )
        if not m_mapped or int(m_mapped.group(1)) != expected_scenes or int(m_mapped.group(2)) != linked_count:
            got = f"{m_mapped.group(1)} ({m_mapped.group(2)})" if m_mapped else "missing"
            errors.append(
                f"docs/maps/UI_MAP.md mapped scenes ({got}) != ui-map-android.json ({expected_scenes} ({linked_count}))"
            )

        m_tested = re.search(r"-\s*\*\*With existing Roborazzi test:\*\*\s*(\d+)", umd)
        if not m_tested or int(m_tested.group(1)) != tested_count:
            got = m_tested.group(1) if m_tested else "missing"
            errors.append(f"docs/maps/UI_MAP.md tested scenes ({got}) != ui-map-android.json ({tested_count})")

        m_missing = re.search(r"-\s*\*\*Needing new Roborazzi test:\*\*\s*(\d+)", umd)
        expected_missing = expected_scenes - tested_count
        if not m_missing or int(m_missing.group(1)) != expected_missing:
            got = m_missing.group(1) if m_missing else "missing"
            errors.append(
                f"docs/maps/UI_MAP.md missing-test scenes ({got}) != ui-map-android.json ({expected_missing})"
            )

        md_scenes: dict[str, dict] = {}
        duplicate_md_scenes: list[str] = []
        for line in umd.splitlines():
            if not re.match(r"^\|\s*`android-[a-z0-9-]+`\s*\|", line):
                continue
            cols = [c.strip() for c in line.strip().strip("|").split("|")]
            if len(cols) < 7:
                errors.append(f"docs/maps/UI_MAP.md malformed scene row: {line[:80]}")
                continue
            sid = _strip_md_code(cols[0])
            if sid in md_scenes:
                duplicate_md_scenes.append(sid)
                continue
            ios_cell = cols[2].strip()
            ios_ref = None if ("android-only" in ios_cell.lower() or ios_cell in {"—", "-", ""}) else _strip_md_code(ios_cell)
            test_cell = cols[5].strip()
            robo_test = None if ("missing" in test_cell.lower() or test_cell in {"—", "-", ""}) else _strip_md_code(test_cell)
            md_scenes[sid] = {
                "id": sid,
                "domain": _strip_md_code(cols[1]),
                "iosSceneId": ios_ref,
                "androidModule": _strip_md_code(cols[3]),
                "composable": _strip_md_code(cols[4]),
                "roborazziTest": robo_test,
                "requiredFormFactors": [x.strip() for x in cols[6].split(",") if x.strip()],
            }

        for dup in duplicate_md_scenes:
            errors.append(f"docs/maps/UI_MAP.md duplicate scene row: {dup}")

        md_scene_ids = set(md_scenes.keys())
        missing_scenes = sorted(scene_ids - md_scene_ids)
        extra_scenes = sorted(md_scene_ids - scene_ids)
        if missing_scenes:
            errors.append(
                f"docs/maps/UI_MAP.md missing {len(missing_scenes)} scene row(s) from ui-map-android.json: {missing_scenes[:5]}"
            )
        if extra_scenes:
            errors.append(
                f"docs/maps/UI_MAP.md has {len(extra_scenes)} extra scene row(s) not in ui-map-android.json: {extra_scenes[:5]}"
            )

        for sid in sorted(scene_ids & md_scene_ids):
            expected = scenes_by_id[sid]
            actual = md_scenes[sid]
            for field in (
                "domain",
                "iosSceneId",
                "androidModule",
                "composable",
                "roborazziTest",
                "requiredFormFactors",
            ):
                if actual[field] != expected[field]:
                    errors.append(
                        f"docs/maps/UI_MAP.md scene `{sid}` {field}={actual[field]!r} "
                        f"!= ui-map-android.json {expected[field]!r}"
                    )


def main() -> int:
    errors: list[str] = []
    feat_count, tallies, domain_tallies, features_by_id = check_feature_map(errors)
    prof_count, scene_count, scenes_by_id, linked_count, tested_count = check_ui_map(errors)
    engine_count = check_engine_map(errors)
    check_markdown_docs(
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
    if errors:
        print(f"FAIL: {len(errors)} map validation error(s):", file=sys.stderr)
        for e in errors[:40]:
            print(f"  - {e}", file=sys.stderr)
        if len(errors) > 40:
            print(f"  ... and {len(errors) - 40} more", file=sys.stderr)
        return 1
    p = tallies["phone"]
    t = tallies["tablet"]
    f = tallies["foldable"]
    print(
        f"PASS: docs/maps validated — {feat_count} features "
        f"(Phone P={p['parity']}/PN={p['platform-native']}/G={p['gap']}, "
        f"Tablet P={t['parity']}/PN={t['platform-native']}/G={t['gap']}, "
        f"Foldable P={f['parity']}/PN={f['platform-native']}/G={f['gap']}), "
        f"{prof_count} form-factor profiles, {scene_count} Android UI scenes, {engine_count} engines, 0 errors."
    )
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
