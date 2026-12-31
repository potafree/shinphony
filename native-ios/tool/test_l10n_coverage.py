import json
import os
import plistlib
import subprocess
import sys
import tempfile
import unittest

import l10n_coverage

HERE = os.path.dirname(os.path.abspath(__file__))
NATIVE_ROOT = os.path.normpath(os.path.join(HERE, ".."))


def unit(value, state="translated"):
    return {"stringUnit": {"state": state, "value": value}}


def entry(en, hans, hant):
    """A complete entry: the five #952 PR 3 locales reuse the zh-Hant value (the gate checks presence and specifiers)."""
    localizations = {"en": unit(en), "zh-Hans": unit(hans), "zh-Hant": unit(hant)}
    for locale in ("ja", "ko", "de", "fr", "es"):
        localizations[locale] = unit(hant)
    return {"extractionState": "manual", "localizations": localizations}


class Fixture:
    """A minimal native-ios tree: three catalogs, Info.plist, one ShinL10n source and one migrated UI package."""

    def __init__(self):
        self.directory = tempfile.TemporaryDirectory()
        self.root = self.directory.name
        self.shin = {
            "home.title": entry("Home", "首页", "首頁"),
            "home.opened": entry("Opened %1$@ on %2$@", "已在 %2$@ 上打开 %1$@", "已在 %2$@ 上打開 %1$@"),
            "home.older": entry("Older (%lld)", "更早 (%lld)", "較舊 (%lld)"),
        }
        self.app = {"shinphony.localNetwork.deniedSettingsExplanation": entry(
            "Allow Local Network", "允许本地网络", "允許區域網路")}
        self.plist = {"NSCameraUsageDescription": entry("Scan a code", "扫描代码", "掃描代碼")}
        self.l10n_source = (
            'enum L10n {\n'
            '    static var home: String { ShinL10n.tr("home.title", fallback: "Home") }\n'
            '    static func opened(_ a: String, _ b: String) -> String {\n'
            '        ShinL10n.trFormat("home.opened", fallback: "Opened %1$@ on %2$@", a, b)\n'
            '    }\n'
            '    static func older(_ n: Int) -> String { ShinL10n.trFormat("home.older", fallback: "Older (%lld)", n) }\n'
            '}\n')
        self.ui_source = (
            'final class HomeVC {\n'
            '    func setUp() {\n'
            '        title = L10n.home\n'
            '        label.accessibilityIdentifier = "home.title"\n'
            '        image = UIImage(systemName: "gearshape")\n'
            '    }\n'
            '}\n')
        self.app_source = 'let text = String(localized: "shinphony.localNetwork.deniedSettingsExplanation")\n'
        self.allowlist = "# proper nouns\nSSH\n"

    def write(self):
        def put(relative, content, mode="w"):
            path = os.path.join(self.root, relative)
            os.makedirs(os.path.dirname(path), exist_ok=True)
            with open(path, mode) as handle:
                handle.write(content)

        def catalog(strings):
            return json.dumps({"sourceLanguage": "en", "strings": strings, "version": "1.0"}, ensure_ascii=False)

        put(l10n_coverage.SHIN_CATALOG, catalog(self.shin))
        put(l10n_coverage.APP_CATALOG, catalog(self.app))
        put(l10n_coverage.INFOPLIST_CATALOG, catalog(self.plist))
        put(l10n_coverage.INFO_PLIST, plistlib.dumps({"NSCameraUsageDescription": "x"}), mode="wb")
        put("Packages/ShinL10n/Sources/ShinL10n/L10n+Home.swift", self.l10n_source)
        put("Packages/HomeUI/Sources/HomeUI/HomeVC.swift", self.ui_source)
        put("App/Wiring.swift", self.app_source)
        put(l10n_coverage.ALLOWLIST, self.allowlist)
        return self.root

    def cli(self):
        self.write()
        return subprocess.run(
            [sys.executable, os.path.join(HERE, "l10n_coverage.py"), "--root", self.root, "--packages", "HomeUI"],
            capture_output=True, text=True)

    def close(self):
        self.directory.cleanup()


class L10nCoverageTests(unittest.TestCase):
    def setUp(self):
        self.fixture = Fixture()

    def tearDown(self):
        self.fixture.close()

    def findings(self):
        findings, _ = l10n_coverage.run(self.fixture.write(), packages=("HomeUI",))
        return findings

    def test_clean_fixture_passes_with_exit_0(self):
        self.assertEqual(self.findings(), [])
        result = self.fixture.cli()
        self.assertEqual(result.returncode, 0, result.stdout + result.stderr)
        self.assertIn("5 keys x 8 locales complete", result.stdout)

    def test_missing_zh_hant_fails_with_exit_1(self):
        del self.fixture.shin["home.title"]["localizations"]["zh-Hant"]
        result = self.fixture.cli()
        self.assertEqual(result.returncode, 1)
        self.assertIn("home.title missing zh-Hant", result.stdout)

    def test_gate_checks_all_eight_locales(self):
        self.assertEqual(l10n_coverage.LOCALES, ("en", "zh-Hans", "zh-Hant", "ja", "ko", "de", "fr", "es"))
        for locale in ("ja", "ko", "de", "fr", "es"):
            fixture = Fixture()
            try:
                del fixture.shin["home.title"]["localizations"][locale]
                fixture.shin["home.older"]["localizations"][locale] = unit("Older (%@)")
                findings, _ = l10n_coverage.run(fixture.write(), packages=("HomeUI",))
                self.assertIn("ShinL10n catalog: home.title missing " + locale, findings)
                self.assertTrue(any("home.older" in f and locale in f and "specifier" in f for f in findings), findings)
            finally:
                fixture.close()

    def test_missing_locale_in_app_and_infoplist_catalogs_fails(self):
        del self.fixture.app["shinphony.localNetwork.deniedSettingsExplanation"]["localizations"]["zh-Hans"]
        del self.fixture.plist["NSCameraUsageDescription"]["localizations"]["zh-Hant"]
        findings = self.findings()
        self.assertIn("App catalog: shinphony.localNetwork.deniedSettingsExplanation missing zh-Hans", findings)
        self.assertIn("InfoPlist catalog: NSCameraUsageDescription missing zh-Hant", findings)

    def test_mismatched_object_and_integer_specifiers_fail_with_exit_1(self):
        self.fixture.shin["home.older"] = entry("Older (%lld)", "更早 (%@)", "較舊 (%lld)")
        result = self.fixture.cli()
        self.assertEqual(result.returncode, 1)
        self.assertIn("home.older zh-Hans format specifiers", result.stdout)

    def test_reordered_positional_specifiers_pass_but_a_dropped_one_fails(self):
        self.assertEqual(self.findings(), [])
        self.fixture.shin["home.opened"] = entry("Opened %1$@ on %2$@", "已打开 %1$@", "已在 %2$@ 上打開 %1$@")
        self.assertTrue(any("home.opened zh-Hans format specifiers" in f for f in self.findings()))

    def test_several_non_positional_specifiers_fail(self):
        self.fixture.shin["home.opened"] = entry("Opened %@ on %@", "已在 %@ 上打开 %@", "已在 %@ 上打開 %@")
        self.fixture.l10n_source = self.fixture.l10n_source.replace("Opened %1$@ on %2$@", "Opened %@ on %@")
        self.assertTrue(any("non-positional" in f for f in self.findings()))

    def test_empty_whitespace_and_needs_review_values_fail(self):
        self.fixture.shin["home.title"]["localizations"]["zh-Hans"] = unit("  ")
        self.fixture.shin["home.older"]["localizations"]["zh-Hant"] = unit("較舊 (%lld)", state="needs_review")
        findings = self.findings()
        self.assertIn("ShinL10n catalog: home.title zh-Hans is empty", findings)
        self.assertIn("ShinL10n catalog: home.older zh-Hant state is needs_review", findings)

    def test_undefined_swift_key_fails_with_exit_1(self):
        self.fixture.l10n_source += 'let x = ShinL10n.tr("home.missing", fallback: "Missing")\n'
        result = self.fixture.cli()
        self.assertEqual(result.returncode, 1)
        self.assertIn("key home.missing is not in the ShinL10n catalog", result.stdout)

    def test_fallback_that_differs_from_catalog_english_fails(self):
        self.fixture.l10n_source = self.fixture.l10n_source.replace('fallback: "Home"', 'fallback: "Start"')
        self.assertTrue(any("fallback for home.title differs" in f for f in self.findings()))

    def test_orphan_catalog_keys_fail(self):
        self.fixture.shin["home.unused"] = entry("Unused", "未使用", "未使用")
        self.fixture.app["shinphony.unused"] = entry("Unused", "未使用", "未使用")
        self.fixture.plist["NSMicrophoneUsageDescription"] = entry("Mic", "麦克风", "麥克風")
        findings = self.findings()
        self.assertIn("ShinL10n catalog: home.unused is not used by any ShinL10n.tr call", findings)
        self.assertIn("App catalog: shinphony.unused is not referenced in Swift", findings)
        self.assertIn("InfoPlist catalog: NSMicrophoneUsageDescription is not a key of App/Info.plist", findings)

    def test_unlocalized_ui_literals_fail_unless_allowlisted(self):
        self.fixture.ui_source = self.fixture.ui_source.replace(
            "title = L10n.home",
            'title = "Home"\n        button.setTitle("Retry", for: .normal)\n'
            '        field.placeholder = "Search sessions"\n        tag.text = "SSH"\n'
            '        menu = UIAction(title: "Copy \\(name)", image: UIImage(systemName: "doc")) { _ in }\n'
            '        dot.text = "\\u{25CF}"\n        rule.text = "https://example.com" // a link')
        findings = self.findings()
        literals = sorted(f.split("literal ", 1)[1] for f in findings if "unlocalized UI literal" in f)
        self.assertEqual(literals, ['"Copy \\(name)"', '"Home"', '"Retry"', '"Search sessions"',
                                    '"https://example.com"'])
        result = self.fixture.cli()
        self.assertEqual(result.returncode, 1)

    def test_identifiers_symbols_and_comments_are_not_ui_literals(self):
        self.fixture.ui_source = self.fixture.ui_source.replace(
            "title = L10n.home",
            'title = L10n.home // title = "Home"\n        /// Shows title: "Docs"\n'
            '        cell.accessibilityIdentifier = "settings.row.title"')
        self.assertEqual(self.findings(), [])

    def test_nested_interpolations_count_only_the_outer_literal(self):
        self.fixture.ui_source = self.fixture.ui_source.replace(
            "title = L10n.home",
            'title = "\\(L10n.home), \\(name ?? "")"\n'
            '        label.text = "Installed \\(version ?? "an older release")"\n'
            '        queue = DispatchQueue(label: "shinphony.queue")')
        literals = sorted(f.split("literal ", 1)[1] for f in self.findings() if "unlocalized UI literal" in f)
        self.assertEqual(literals, ['"Installed \\(version ?? "an older release")"'])

    def test_app_and_wiring_sentences_and_sinks_fail_unless_allowlisted(self):
        """#952 (d): App/ and AppWiring are scanned for sink literals and for sentence literals anywhere; debug-only
        scenes, App/Wiring's own Package.swift, logs, shell text and allowlisted literals are not."""
        wiring = (
            'enum Errors {\n'
            '    static let failed = "Could not save this computer. Try again."\n'
            '    static func put(_ m: String) -> String { "Files over 8 MB cannot be sent to \\(m)." }\n'
            '    static let title = L10n.home\n'
            '    static let command = "rev-parse --abbrev-ref HEAD"\n'
            '    static let posix = "cd -- \\(path) && pwd -P"\n'
            '    static let marker = "no PEM block"\n'
            '    static let short = "Default Configuration"\n'
            '    func f() { log.info("ensure start id=\\(id) intent=\\(name) entry=\\(code)"); ConnectLog.note("home connect skipped: not listed") }\n'
            '}\n')
        self.fixture.write()
        root = self.fixture.root

        def put(relative, content):
            path = os.path.join(root, relative)
            os.makedirs(os.path.dirname(path), exist_ok=True)
            with open(path, "w") as handle:
                handle.write(content)

        put("App/Wiring/Sources/AppWiring/Errors.swift", wiring)
        put("App/Wiring/Package.swift", 'let note = "This package file is not app text at all"\n')
        put("App/AppWindow.swift", 'let c = UIKeyCommand(title: "Show Sessions", action: #selector(x), input: "k")\n')
        put("App/DebugAtlasScenes.swift", 'let t = "Debug fixture text stays English here"\nlabel.text = "Fixture"\n')
        put(l10n_coverage.ALLOWLIST, self.fixture.allowlist + "no PEM block\n")
        findings = l10n_coverage.check_app_literals(root, l10n_coverage.load_allowlist(root))
        self.assertEqual(sorted(findings), sorted([
            'App/AppWindow.swift:1: unlocalized UI literal "Show Sessions"',
            'App/Wiring/Sources/AppWiring/Errors.swift:2: unlocalized UI literal '
            '"Could not save this computer. Try again."',
            'App/Wiring/Sources/AppWiring/Errors.swift:3: unlocalized UI literal '
            '"Files over 8 MB cannot be sent to \\(m)."',
        ]))
        all_findings, _ = l10n_coverage.run(root, packages=("HomeUI",))
        self.assertEqual(len([f for f in all_findings if "unlocalized UI literal" in f]), 3)
        self.assertTrue(l10n_coverage.is_sentence("Can't reach this computer. Open it to retry."))
        self.assertFalse(l10n_coverage.is_sentence("Get-Process | Sort-Object CPU -Descending"))
        self.assertFalse(l10n_coverage.is_sentence("net.potafree.shinphony.hc-multiplex"))

    def test_specifier_parsing(self):
        self.assertEqual(l10n_coverage.specifiers("%1$@ on %2$lld, 100%%"), [(1, ":@"), (2, "ll:int")])
        self.assertEqual(l10n_coverage.specifiers("%2$lld 于 %1$@"), [(1, ":@"), (2, "ll:int")])
        self.assertNotEqual(l10n_coverage.specifiers("%d"), l10n_coverage.specifiers("%lld"))

    def test_gate_enforces_all_thirteen_ui_packages(self):
        graph = json.load(open(os.path.join(NATIVE_ROOT, "tool", "package_graph.json")))
        ui = sorted(name for name, entry in graph["packages"].items() if entry.get("kind") == "ui")
        self.assertEqual(sorted(l10n_coverage.MIGRATED_PACKAGES), ui)
        self.assertEqual(len(l10n_coverage.MIGRATED_PACKAGES), 13)

    def test_repository_catalogs_are_complete_and_migrated_packages_clean(self):
        findings, counts = l10n_coverage.run(NATIVE_ROOT)
        self.assertEqual(findings, [])
        self.assertEqual(l10n_coverage.APP_SOURCES, (("App", False), ("App/Wiring/Sources/AppWiring", True)))
        self.assertGreaterEqual(len(list(l10n_coverage.app_swift_files(NATIVE_ROOT))), 80)
        self.assertGreater(counts["shin"], 300)


if __name__ == "__main__":
    unittest.main()
