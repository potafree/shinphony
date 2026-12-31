import io
import plistlib
import tempfile
import unittest
from contextlib import redirect_stdout

import config_parity

USAGE_KEYS = list(config_parity.USAGE_KEYS)
TEAM = ""
APP_ID = "net.potafree.shinphony"
SPIKE_ID = "net.potafree.shinphony.spike"
GROUP = "$(AppIdentifierPrefix)net.potafree.shinphony.shared"


def base_info():
    info = {
        "CFBundleURLTypes": [
            {"CFBundleURLName": "net.potafree.shinphony.activity",
             "CFBundleURLSchemes": ["shinphony"]}
        ],
        "NSBonjourServices": ["_shinphony-permission._tcp", "_shinphony._tcp"],
        "UIApplicationSupportsIndirectInputEvents": True,
        "NSSupportsLiveActivities": True,
    }
    for key in USAGE_KEYS:
        info[key] = "Shinphony fixture text for " + key
    return info


def base_entitlements():
    return {
        "keychain-access-groups": ["$(AppIdentifierPrefix)" + APP_ID, GROUP],
    }


def base_privacy():
    return {
        "NSPrivacyAccessedAPITypes": [
            {"NSPrivacyAccessedAPIType": "NSPrivacyAccessedAPICategoryUserDefaults",
             "NSPrivacyAccessedAPITypeReasons": ["CA92.1"]}
        ]
    }


def yml_text(app_id, team, extensions):
    lines = [
        "settings:",
        "  base:",
        "    DEVELOPMENT_TEAM: " + team,
        "targets:",
        "  Shinphony:",
        "    settings:",
        "      base:",
        "        PRODUCT_BUNDLE_IDENTIFIER: " + app_id,
        "  ShinphonyUITests:",
        "    settings:",
        "      base:",
        "        PRODUCT_BUNDLE_IDENTIFIER: " + app_id + ".UITests",
    ]
    for suffix in extensions:
        lines.append("  Ext%s:" % suffix)
        lines.append("        PRODUCT_BUNDLE_IDENTIFIER: " + app_id + "." + suffix)
    return "\n".join(lines) + "\n"


def write_plist(path, data):
    path.parent.mkdir(parents=True, exist_ok=True)
    with open(path, "wb") as handle:
        plistlib.dump(data, handle)


def build_tree(root, native=None):
    native = native or {}
    root = config_parity.pathlib.Path(root)
    write_plist(root / "native-ios/App/Info.plist", native.get("info", base_info()))
    entitlements = native.get("entitlements", base_entitlements())
    if entitlements is not None:
        write_plist(root / "native-ios/App/Shinphony.entitlements", entitlements)
    privacy = native.get("privacy", base_privacy())
    if privacy is not None:
        write_plist(root / "native-ios/App/PrivacyInfo.xcprivacy", privacy)
    (root / "native-ios").mkdir(parents=True, exist_ok=True)
    (root / "native-ios/project.yml").write_text(
        native.get("project_yml") or yml_text(
            native.get("app_id", APP_ID),
            native.get("team", TEAM),
            native.get("extensions", ["TaskActivity", "NotificationService"]),
        )
    )
    for rel, text in (native.get("config_files") or {}).items():
        path = root / "native-ios" / rel
        path.parent.mkdir(parents=True, exist_ok=True)
        path.write_text(text)


def compare(native=None):
    with tempfile.TemporaryDirectory() as td:
        build_tree(td, native)
        return config_parity.compare_roots(td)


def row(rows, item):
    matches = [r for r in rows if r["item"] == item]
    assert len(matches) == 1, item
    return matches[0]


class ConfigParityTests(unittest.TestCase):
    def test_valid_native_tree_all_same(self):
        rows = compare()
        self.assertEqual(len(rows), 17)
        self.assertEqual({r["status"] for r in rows}, {"same"})
        self.assertEqual(config_parity.diff_count(rows), 0)

    def test_keychain_order_difference_is_diff(self):
        ent = base_entitlements()
        ent["keychain-access-groups"] = list(reversed(ent["keychain-access-groups"]))
        rows = compare(native={"entitlements": ent})
        self.assertEqual(row(rows, "keychain_access_groups")["status"], "DIFF")

    def test_missing_keychain_entitlements_is_diff(self):
        rows = compare(native={"entitlements": None})
        self.assertEqual(row(rows, "keychain_access_groups")["status"], "DIFF")

    def test_missing_or_empty_usage_description_is_diff(self):
        info = base_info()
        del info["NSCameraUsageDescription"]
        info["NSFaceIDUsageDescription"] = "   "
        rows = compare(native={"info": info})
        self.assertEqual(row(rows, "NSCameraUsageDescription")["status"], "DIFF")
        self.assertEqual(row(rows, "NSFaceIDUsageDescription")["status"], "DIFF")
        self.assertEqual(row(rows, "NSMicrophoneUsageDescription")["status"], "same")

    def test_spike_bundle_id_is_diff(self):
        rows = compare(native={"app_id": SPIKE_ID})
        found = row(rows, "bundle_id")
        self.assertEqual(found["status"], "DIFF")
        self.assertEqual(found["native"], SPIKE_ID)

    def test_team_mismatch_is_diff(self):
        rows = compare(native={"team": "OTHERTEAM1"})
        self.assertEqual(row(rows, "team_id")["status"], "DIFF")
        self.assertIsNone(row(rows, "team_id")["expected"])

    def test_url_scheme_difference_is_diff(self):
        info = base_info()
        info["CFBundleURLTypes"] = [{"CFBundleURLSchemes": ["shinphony", "extra"]}]
        rows = compare(native={"info": info})
        self.assertEqual(row(rows, "url_schemes")["status"], "DIFF")

    def test_bonjour_difference_is_diff(self):
        info = base_info()
        info["NSBonjourServices"] = ["_shinphony-permission._tcp", "_other._tcp"]
        rows = compare(native={"info": info})
        self.assertEqual(row(rows, "NSBonjourServices")["status"], "DIFF")

    def test_bool_flags_difference_is_diff(self):
        info = base_info()
        info["UIApplicationSupportsIndirectInputEvents"] = False
        del info["NSSupportsLiveActivities"]
        rows = compare(native={"info": info})
        self.assertEqual(row(rows, "UIApplicationSupportsIndirectInputEvents")["status"], "DIFF")
        self.assertEqual(row(rows, "NSSupportsLiveActivities")["status"], "DIFF")

    def test_export_compliance_difference_is_diff(self):
        info = base_info()
        info["ITSAppUsesNonExemptEncryption"] = True
        rows = compare(native={"info": info})
        self.assertEqual(row(rows, "export_compliance")["status"], "DIFF")

    def test_privacy_reasons_difference_is_diff(self):
        privacy = base_privacy()
        privacy["NSPrivacyAccessedAPITypes"][0]["NSPrivacyAccessedAPITypeReasons"] = ["CA92.1", "35F9.1"]
        rows = compare(native={"privacy": privacy})
        self.assertEqual(row(rows, "privacy_required_reasons")["status"], "DIFF")

    def test_missing_privacy_manifest_is_diff(self):
        rows = compare(native={"privacy": None})
        self.assertEqual(row(rows, "privacy_required_reasons")["status"], "DIFF")
        self.assertIsNone(row(rows, "privacy_required_reasons")["native"])

    def test_extension_bundle_ids_difference_is_diff(self):
        rows = compare(native={"extensions": ["TaskActivity"]})
        found = row(rows, "extension_bundle_ids")
        self.assertEqual(found["status"], "DIFF")
        self.assertEqual(found["expected"], ["NotificationService", "TaskActivity"])

    def test_app_group_difference_is_diff(self):
        ent = base_entitlements()
        ent["com.apple.security.application-groups"] = ["group.example.other"]
        rows = compare(native={"entitlements": ent})
        self.assertEqual(row(rows, "app_group")["status"], "DIFF")

    def test_main_report_only_exit_zero_and_strict_fails(self):
        with tempfile.TemporaryDirectory() as td:
            build_tree(td, native={"app_id": "com.example.other"})
            self.assertEqual(config_parity.main(["--root", td]), 0)
            self.assertEqual(config_parity.main(["--root", td, "--strict"]), 1)

    def test_main_strict_passes_when_no_diffs(self):
        with tempfile.TemporaryDirectory() as td:
            build_tree(td)
            self.assertEqual(config_parity.main(["--root", td, "--strict"]), 0)

    def test_json_output_shape(self):
        with tempfile.TemporaryDirectory() as td:
            build_tree(td)
            out = io.StringIO()
            with redirect_stdout(out):
                self.assertEqual(config_parity.main(["--root", td, "--json"]), 0)
        payload = config_parity.json.loads(out.getvalue())
        self.assertEqual(payload["diff_count"], 0)
        self.assertEqual(len(payload["rows"]), 17)
        for found in payload["rows"]:
            self.assertEqual(set(found), {"item", "expected", "native", "status", "reason"})


FORMAL_XCCONFIG = (
    "SHIN_APP_BUNDLE_ID = net.potafree.shinphony\n"
    "SHIN_KEYCHAIN_GROUP_PREFIX =\n"
    "SHIN_SHARED_KEYCHAIN_GROUP = $(SHIN_KEYCHAIN_GROUP_PREFIX)net.potafree.shinphony.shared\n"
)
SPIKED_XCCONFIG = FORMAL_XCCONFIG.replace(
    "SHIN_KEYCHAIN_GROUP_PREFIX =\n",
    "SHIN_KEYCHAIN_GROUP_PREFIX = spike.\n",
)
ACTIVE_XCCONFIG = '#include "Spike.xcconfig"\n'
VARIABLE_ENTITLEMENTS = {
    "keychain-access-groups": [
        "$(AppIdentifierPrefix)$(SHIN_KEYCHAIN_GROUP_PREFIX)net.potafree.shinphony",
        "$(AppIdentifierPrefix)$(SHIN_SHARED_KEYCHAIN_GROUP)",
    ],
}


def variable_entitlements():
    return {"keychain-access-groups": list(VARIABLE_ENTITLEMENTS["keychain-access-groups"])}


class ConfigExpansionTests(unittest.TestCase):
    """MG-1 item 4: the build settings the native plists and project.yml use are expanded before validating."""

    def compare_with_config(self, xcconfig):
        project = yml_text("$(SHIN_APP_BUNDLE_ID)", TEAM, ["TaskActivity", "NotificationService"])
        return compare(native={
            "entitlements": variable_entitlements(),
            "project_yml": project,
            "config_files": {
                "Extensions/Config/Active.xcconfig": ACTIVE_XCCONFIG,
                "Extensions/Config/Spike.xcconfig": xcconfig,
            },
        })

    def test_the_unexpanded_formal_settings_compare_same(self):
        rows = self.compare_with_config(FORMAL_XCCONFIG)
        self.assertEqual(row(rows, "bundle_id")["status"], "same")
        self.assertEqual(row(rows, "keychain_access_groups")["status"], "same")
        self.assertEqual(row(rows, "extension_bundle_ids")["status"], "same")
        self.assertEqual(config_parity.diff_count(rows), 0)

    def test_the_spike_prefix_is_a_diff(self):
        rows = self.compare_with_config(SPIKED_XCCONFIG)
        self.assertEqual(row(rows, "keychain_access_groups")["status"], "DIFF")

    def test_an_unknown_variable_stays_literal_and_differs(self):
        entitlements = variable_entitlements()
        entitlements["keychain-access-groups"] = ["$(AppIdentifierPrefix)$(NOT_DEFINED_ANYWHERE)"]
        rows = compare(native={"entitlements": entitlements})
        self.assertEqual(row(rows, "keychain_access_groups")["status"], "DIFF")
        rows = compare(native={"project_yml": yml_text("$(SHIN_APP_BUNDLE_ID)", TEAM, [])})
        self.assertEqual(row(rows, "bundle_id")["status"], "DIFF")

    def test_expansion_includes_nested_config_files_and_ignores_comments(self):
        with tempfile.TemporaryDirectory() as td:
            root = config_parity.pathlib.Path(td)
            (root / "Extensions/Config").mkdir(parents=True)
            (root / "Extensions/Config/Active.xcconfig").write_text(
                ACTIVE_XCCONFIG + "SHIN_EXTRA = // not a value\n")
            (root / "Extensions/Config/Spike.xcconfig").write_text('#include "Base.xcconfig"\n')
            (root / "Extensions/Config/Base.xcconfig").write_text(FORMAL_XCCONFIG)
            values = config_parity.xcconfig_values(root / "Extensions/Config/Active.xcconfig")
            self.assertEqual(values["SHIN_APP_BUNDLE_ID"], "net.potafree.shinphony")
            self.assertEqual(
                config_parity.expand_build_settings("$(SHIN_APP_BUNDLE_ID).TaskActivity", values),
                "net.potafree.shinphony.TaskActivity",
            )


if __name__ == "__main__":
    unittest.main()
