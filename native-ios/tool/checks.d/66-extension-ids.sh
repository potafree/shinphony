#!/usr/bin/env bash
# NR-66: validate extension identifiers of both bundle sets (Extensions/Config/Spike.xcconfig, Formal.xcconfig)
# against standalone production invariants. The formal set must match production on every row; the spike set may
# differ only where the allowlist says so (its own bundle id and the `spike.` prefix of the shared Keychain group).
# Also: the active set is the app's bundle id, and the extensions' marketing version is the app's.
set -euo pipefail
ROOT="${NATIVE_IOS_ROOT:-$(cd "$(dirname "$0")/../.." && pwd)}"
REPO="$(cd "$ROOT/.." && pwd)"
exec nice -n 10 python3 - "$ROOT" "$REPO" "$@" <<'PY'
import pathlib
import re
import sys

native, repo = pathlib.Path(sys.argv[1]), pathlib.Path(sys.argv[2])
sys.path.insert(0, str(native / "tool"))
import config_parity  # noqa: E402

EXT = native / "Extensions"
TARGETS = {"NotificationServiceExtension": "NotificationService", "TaskActivityExtension": "TaskActivity"}
EXPECTED_FORMAL = {
    "bundle_id": "net.potafree.shinphony",
    "extension_bundle_ids": ["NotificationService", "TaskActivity"],
    "shared_keychain_group": "$(AppIdentifierPrefix)net.potafree.shinphony.shared",
    "info_keychain_group": "DKSW9646HG.net.potafree.shinphony.shared",
    "app_group": None,
}
SPIKE_ALLOW = {
    "bundle_id": ("net.potafree.shinphony.spike", "spike bundle id (isolated from production)"),
    "shared_keychain_group": ("$(AppIdentifierPrefix)spike.net.potafree.shinphony.shared",
                              "spike must not share the production Keychain"),
    "info_keychain_group": ("DKSW9646HG.spike.net.potafree.shinphony.shared", "same group, as Info.plist states it"),
}


def xcconfig(path, seen=None):
    values = {}
    for line in path.read_text().splitlines():
        line = line.split("//", 1)[0].strip()
        include = re.match(r'#include\s+"(.+)"', line)
        if include:
            values.update(xcconfig(path.parent / include.group(1)))
            continue
        if "=" in line:
            key, value = (part.strip() for part in line.split("=", 1))
            values[key] = value
    return values


def expand(text, values):
    for _ in range(8):
        text = re.sub(r"\$\((\w+)\)", lambda m: values.get(m.group(1), m.group(0)), text)
    return text


def target_settings(targets_yml):
    settings, current = {}, None
    for line in targets_yml.read_text().splitlines():
        head = re.match(r"^  (\w+):\s*$", line)
        if head:
            current = head.group(1)
            settings[current] = {}
            continue
        pair = re.match(r"^\s{8}([A-Z_]+):\s*(.+?)\s*$", line)
        if current and pair:
            settings[current][pair.group(1)] = pair.group(2).strip('"')
    return settings


def native_set(config, team):
    values = dict(xcconfig(config), DEVELOPMENT_TEAM=team)
    settings = target_settings(EXT / "targets.yml")
    app = values["SHIN_APP_BUNDLE_ID"]
    ids, groups, info_groups = [], set(), set()
    for target, folder in TARGETS.items():
        bundle = expand(settings[target]["PRODUCT_BUNDLE_IDENTIFIER"], values)
        ids.append(bundle[len(app) + 1:] if bundle.startswith(app + ".") else bundle)
        entitlements = config_parity.load_plist(native / settings[target]["CODE_SIGN_ENTITLEMENTS"]) or {}
        groups.update(expand(g, dict(values, AppIdentifierPrefix="$(AppIdentifierPrefix)"))
                      .replace("$(AppIdentifierPrefix)$(AppIdentifierPrefix)", "$(AppIdentifierPrefix)")
                      for g in entitlements.get("keychain-access-groups", []))
        if entitlements.get("com.apple.security.application-groups"):
            groups.add("app-group:" + ",".join(entitlements["com.apple.security.application-groups"]))
        info = config_parity.load_plist(native / settings[target]["INFOPLIST_FILE"]) or {}
        info_groups.add(expand(info.get("ShinphonyKeychainAccessGroup", ""), values))
    return {
        "bundle_id": app,
        "extension_bundle_ids": sorted(ids),
        "shared_keychain_group": sorted(groups)[0] if len(groups) == 1 else sorted(groups),
        "info_keychain_group": sorted(info_groups)[0] if len(info_groups) == 1 else sorted(info_groups),
        "app_group": values.get("SHIN_APP_GROUP") or None,
    }


def compare(name, expected, native_values, allow):
    rows, diffs = [], 0
    for item in ["bundle_id", "extension_bundle_ids", "shared_keychain_group", "info_keychain_group", "app_group"]:
        e, n = expected[item], native_values[item]
        status = "same" if e == n else "DIFF"
        if status == "DIFF" and item in allow and allow[item][0] == n:
            status = "allowed (%s)" % allow[item][1]
        diffs += status == "DIFF"
        rows.append("%s | %s | %s | %s | %s" % (name, item, config_parity.format_value(e),
                                                config_parity.format_value(n), status))
    return rows, diffs


def self_test(expected):
    good = native_set(EXT / "Config/Formal.xcconfig", "DKSW9646HG")
    broken = [
        dict(good, extension_bundle_ids=["NotificationService", "Widget"]),
        dict(good, shared_keychain_group="$(AppIdentifierPrefix)net.potafree.shinphony"),
        dict(good, app_group="group.net.potafree.shinphony"),
        dict(good, bundle_id="net.potafree.shinphony.spike"),
    ]
    failed = sum(1 for case in broken if compare("fixture", expected, case, {})[1] == 0)
    allowed_elsewhere = dict(good, extension_bundle_ids=["NotificationService", "Other"])
    failed += compare("fixture", expected, allowed_elsewhere, SPIKE_ALLOW)[1] == 0
    print("extension-ids self-test: %d/%d broken fixtures rejected" % (len(broken) + 1 - failed, len(broken) + 1))
    return failed


problems = self_test(EXPECTED_FORMAL)
team = config_parity.team_value(config_parity.bundle_ids_and_teams((native / "project.yml").read_text())[1]) or "DKSW9646HG"
print("set | item | expected | native | status")
for name, allow in [("formal", {}), ("spike", SPIKE_ALLOW)]:
    rows, diffs = compare(name, EXPECTED_FORMAL, native_set(EXT / ("Config/%s.xcconfig" % name.capitalize()), team), allow)
    print("\n".join(rows))
    problems += diffs
active_cfg = xcconfig(EXT / "Config/Active.xcconfig")
active = active_cfg["SHIN_APP_BUNDLE_ID"]
project = (native / "project.yml").read_text()
raw_app_id = re.search(r"\n  Shinphony:\n(?:.*\n)*?\s+PRODUCT_BUNDLE_IDENTIFIER:\s*(\S+)", project).group(1)
app_id = expand(raw_app_id, active_cfg)
app_version = re.search(r"\n  Shinphony:\n(?:.*\n)*?\s+MARKETING_VERSION:\s*\"?([0-9.]+)", project).group(1)
if active != app_id:
    problems += 1
    print("FAIL: Extensions/Config/Active.xcconfig is %s but the app is %s" % (active, app_id))
for target, values in target_settings(EXT / "targets.yml").items():
    if values.get("MARKETING_VERSION") != app_version:
        problems += 1
        print("FAIL: %s MARKETING_VERSION %s != app %s" % (target, values.get("MARKETING_VERSION"), app_version))
for target in TARGETS:
    if not re.search(r"- target: %s\n" % target, project):
        problems += 1
        print("FAIL: project.yml does not embed %s in the app" % target)
print("extension-ids: %d problem(s)" % problems)
sys.exit(1 if problems else 0)
PY
