import argparse
import json
import pathlib
import plistlib
import re
import sys

USAGE_KEYS = [
    "NSLocalNetworkUsageDescription",
    "NSMicrophoneUsageDescription",
    "NSFaceIDUsageDescription",
    "NSSpeechRecognitionUsageDescription",
    "NSPhotoLibraryUsageDescription",
    "NSCameraUsageDescription",
]

EXPECTED_STANDALONE = {
    "bundle_id": "net.potafree.shinphony",
    # Left unset in tracked project.yml for unsigned contributor builds;
    # official release builds inject DEVELOPMENT_TEAM via Local.xcconfig or CLI.
    "team_id": None,
    "keychain_access_groups": [
        "$(AppIdentifierPrefix)net.potafree.shinphony",
        "$(AppIdentifierPrefix)net.potafree.shinphony.shared",
    ],
    "app_group": None,
    "url_schemes": ["shinphony"],
    "NSBonjourServices": ["_shinphony-permission._tcp", "_shinphony._tcp"],
    "UIApplicationSupportsIndirectInputEvents": True,
    "NSSupportsLiveActivities": True,
    "export_compliance": None,
    "privacy_required_reasons": [
        {
            "type": "NSPrivacyAccessedAPICategoryUserDefaults",
            "reasons": ["CA92.1"],
        }
    ],
    "extension_bundle_ids": ["NotificationService", "TaskActivity"],
}

ABSENT = "<absent>"


def load_plist(path):
    if not path.is_file():
        return None
    with open(path, "rb") as handle:
        return plistlib.load(handle)


def find_first(paths):
    for path in paths:
        if path.is_file():
            return path
    return None


def bundle_ids_and_teams(text):
    ids = re.findall(r"PRODUCT_BUNDLE_IDENTIFIER[ \t]*[:=][ \t]*\"?([A-Za-z0-9][A-Za-z0-9.\-]*)", text)
    teams = re.findall(r"DEVELOPMENT_TEAM[ \t]*[:=][ \t]*\"?([A-Za-z0-9]+)", text)
    return ids, teams


def xcconfig_values(path, seen=None):
    """The build settings of one xcconfig chain, including its `#include`s (the later assignment wins)."""
    values = {}
    path = pathlib.Path(path)
    seen = set() if seen is None else seen
    if not path.is_file() or path.resolve() in seen:
        return values
    seen.add(path.resolve())
    for raw in path.read_text().splitlines():
        line = raw.split("//", 1)[0].strip()
        include = re.match(r'#include\s+"(.+)"', line)
        if include:
            values.update(xcconfig_values(path.parent / include.group(1), seen))
            continue
        if "=" in line:
            key, value = (part.strip() for part in line.split("=", 1))
            values[key] = value
    return values


def expand_build_settings(value, settings, depth=8):
    """`$(VAR)` -> its value from `settings`; an unknown variable stays literal so the row still differs."""
    if isinstance(value, str):
        for _ in range(depth):
            expanded = re.sub(r"\$\((\w+)\)", lambda m: settings.get(m.group(1), m.group(0)), value)
            if expanded == value:
                break
            value = expanded
        return value
    if isinstance(value, list):
        return [expand_build_settings(item, settings, depth) for item in value]
    if isinstance(value, dict):
        return {key: expand_build_settings(item, settings, depth) for key, item in value.items()}
    return value


def is_test_id(bundle_id):
    return bundle_id.endswith("Tests") or bundle_id.endswith("UITests")


def app_and_extension_ids(ids):
    plain = [bundle_id for bundle_id in ids if not is_test_id(bundle_id)]
    if not plain:
        return None, []
    app_id = min(plain, key=lambda value: (len(value), value))
    extensions = sorted({bundle_id for bundle_id in plain if bundle_id != app_id})
    return app_id, extensions


def team_value(teams):
    unique = sorted(set(teams))
    if not unique:
        return None
    if len(unique) == 1:
        return unique[0]
    return ",".join(unique)


def url_schemes(info):
    if not info:
        return None
    schemes = []
    for entry in info.get("CFBundleURLTypes") or []:
        schemes.extend(entry.get("CFBundleURLSchemes") or [])
    return schemes


def privacy_reasons(privacy):
    if privacy is None:
        return None
    entries = []
    for item in privacy.get("NSPrivacyAccessedAPITypes") or []:
        entries.append({
            "type": item.get("NSPrivacyAccessedAPIType"),
            "reasons": sorted(item.get("NSPrivacyAccessedAPITypeReasons") or []),
        })
    return sorted(entries, key=lambda entry: entry["type"] or "")


def snapshot(info_path, entitlements_paths, privacy_paths, project_paths, settings=None):
    settings = settings or {}
    info = load_plist(info_path) or {}
    entitlements_path = find_first(entitlements_paths)
    entitlements = load_plist(entitlements_path) if entitlements_path else None
    privacy_path = find_first(privacy_paths)
    privacy = load_plist(privacy_path) if privacy_path else None
    ids = []
    teams = []
    for project_path in project_paths:
        if project_path.is_file():
            text = expand_build_settings(project_path.read_text(), settings)
            found_ids, found_teams = bundle_ids_and_teams(text)
            ids.extend(found_ids)
            teams.extend(found_teams)
    ids = [expand_build_settings(identifier, settings) for identifier in ids]
    app_id, extensions = app_and_extension_ids(ids)
    if app_id:
        extensions = [
            value[len(app_id) + 1:] if value.startswith(app_id + ".") else value
            for value in extensions
        ]
    values = {
        "bundle_id": app_id,
        "team_id": team_value(teams),
        "keychain_access_groups": (entitlements or {}).get("keychain-access-groups"),
        "app_group": (entitlements or {}).get("com.apple.security.application-groups"),
        "url_schemes": url_schemes(info),
        "NSBonjourServices": info.get("NSBonjourServices"),
        "UIApplicationSupportsIndirectInputEvents": info.get("UIApplicationSupportsIndirectInputEvents"),
        "NSSupportsLiveActivities": info.get("NSSupportsLiveActivities"),
        "export_compliance": info.get("ITSAppUsesNonExemptEncryption"),
        "privacy_required_reasons": privacy_reasons(privacy),
        "extension_bundle_ids": extensions,
    }
    for key in USAGE_KEYS:
        values[key] = info.get(key)
    return {key: expand_build_settings(value, settings) for key, value in values.items()}


def native_snapshot(root):
    native = root / "native-ios"
    entitlements = sorted((native / "App").glob("*.entitlements")) if (native / "App").is_dir() else []
    settings = xcconfig_values(native / "Extensions/Config/Active.xcconfig")
    return snapshot(
        native / "App/Info.plist",
        entitlements,
        [native / "App/PrivacyInfo.xcprivacy", native / "PrivacyInfo.xcprivacy"],
        [native / "project.yml", native / "Extensions/targets.yml", native / "Shinphony.xcodeproj/project.pbxproj"],
        settings=settings,
    )


def item_order():
    return (["bundle_id", "team_id", "keychain_access_groups", "app_group", "url_schemes"]
            + USAGE_KEYS
            + ["NSBonjourServices", "UIApplicationSupportsIndirectInputEvents",
               "NSSupportsLiveActivities", "export_compliance",
               "privacy_required_reasons", "extension_bundle_ids"])


def validate_native(native, expected=None):
    expected = EXPECTED_STANDALONE if expected is None else expected
    rows = []
    for item in item_order():
        native_value = native.get(item)
        if item in USAGE_KEYS:
            ok = isinstance(native_value, str) and bool(native_value.strip())
            expected_value = "<non-empty string>"
            status = "same" if ok else "DIFF"
            reason = "" if ok else "missing or empty usage description"
        else:
            expected_value = expected.get(item)
            ok = native_value == expected_value
            status = "same" if ok else "DIFF"
            reason = "" if ok else "does not match standalone app invariant"
        rows.append({
            "item": item,
            "expected": expected_value,
            "native": native_value,
            "status": status,
            "reason": reason,
        })
    return rows


def compare_roots(root):
    root = pathlib.Path(root)
    return validate_native(native_snapshot(root))


def diff_count(rows):
    return sum(1 for row in rows if row["status"] == "DIFF")


def format_value(value):
    if value is None:
        return ABSENT
    return json.dumps(value, sort_keys=True)


def main(argv=None):
    parser = argparse.ArgumentParser()
    parser.add_argument("--root", default=str(pathlib.Path(__file__).resolve().parents[2]))
    parser.add_argument("--json", action="store_true")
    parser.add_argument("--strict", action="store_true")
    args = parser.parse_args(argv)
    root = pathlib.Path(args.root)
    if not root.is_dir():
        print("config-parity: root not found: %s" % root, file=sys.stderr)
        return 2
    rows = compare_roots(root)
    diffs = diff_count(rows)
    if args.json:
        print(json.dumps({
            "items": len(rows),
            "diff_count": diffs,
            "allowed_count": 0,
            "rows": rows,
        }, indent=2, sort_keys=True))
    else:
        print("item | expected | native | status")
        for row in rows:
            line = "%s | %s | %s | %s" % (
                row["item"], format_value(row["expected"]),
                format_value(row["native"]), row["status"])
            if row["reason"]:
                line += " (%s)" % row["reason"]
            print(line)
        print("config-parity: %d item(s), %d DIFF" % (len(rows), diffs))
    if args.strict and diffs:
        return 1
    return 0


if __name__ == "__main__":
    sys.exit(main())
