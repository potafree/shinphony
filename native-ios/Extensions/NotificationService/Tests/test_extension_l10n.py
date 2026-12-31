"""#952 PR 2: both app extensions (Live Activity widget, Notification Service) ship en + 7 translations.

Run: python3 -I native-ios/Extensions/NotificationService/Tests/test_extension_l10n.py
"""
import json, re, shutil, subprocess, tempfile, unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parents[4]
CATALOG = ROOT / "native-ios/Extensions/Localizable.xcstrings"
LOCALES = ["en", "zh-Hans", "zh-Hant", "ja", "ko", "de", "fr", "es"]
SOURCES = [ROOT / "native-ios/Extensions/TaskActivity" / n for n in
           ("TaskActivityAttributes.swift", "TaskActivityView.swift", "TaskActivityWidget.swift", "HostPulseWidget.swift")] + \
          [ROOT / "native-ios/Extensions/NotificationService/NotificationService.swift"]
SPEC = re.compile(r"%(?:\d+\$)?[@dsfl]+|%lld|%%")


def load():
    return json.loads(CATALOG.read_text(encoding="utf-8"))["strings"]


def used_keys():
    keys = set()
    for src in SOURCES:
        text = src.read_text(encoding="utf-8")
        for m in re.finditer(r'String\(localized: "((?:[^"\\]|\\.)*)"', text):
            keys.add(re.sub(r"\\\((?:[^()]|\([^()]*\))*\)", "%@", m.group(1)))
    return keys


class ExtensionL10n(unittest.TestCase):
    def test_catalog_has_all_eight_locales(self):
        strings = load()
        self.assertGreaterEqual(len(strings), 20)
        for key, entry in strings.items():
            locs = entry["localizations"]
            for loc in LOCALES:
                value = locs.get(loc, {}).get("stringUnit", {}).get("value", "")
                self.assertTrue(value.strip(), f"{key!r} missing {loc}")
                self.assertEqual(SPEC.findall(value), SPEC.findall(key), f"{key!r} specifiers differ in {loc}")

    def test_every_source_key_is_in_catalog_and_none_unused(self):
        strings, used = load(), used_keys()
        self.assertEqual(sorted(used - set(strings)), [], "keys used in Swift but not in the catalog")
        self.assertEqual(sorted(set(strings) - used), [], "catalog keys no Swift source uses")

    def test_status_words_are_not_bare_literals(self):
        text = (ROOT / "native-ios/Extensions/TaskActivity/TaskActivityAttributes.swift").read_text(encoding="utf-8")
        self.assertNotRegex(text, r'return "(Working|Task failed|Session ended)"')

    def test_project_wiring(self):
        project = (ROOT / "native-ios/project.yml").read_text(encoding="utf-8")
        block = project.split("knownRegions:")[1].split("settings:")[0]
        for region in ["en", "Base"] + LOCALES[1:]:
            self.assertRegex(block, rf"- {region}\b")
        targets = (ROOT / "native-ios/Extensions/targets.yml").read_text(encoding="utf-8")
        self.assertEqual(targets.count("Localizable.xcstrings"), 2)

    @unittest.skipUnless(shutil.which("xcrun"), "needs Xcode")
    def test_compiled_lookup_per_locale(self):
        with tempfile.TemporaryDirectory() as out:
            subprocess.run(["xcrun", "xcstringstool", "compile", str(CATALOG), "-o", out], check=True)
            found = sorted(p.name[:-len(".lproj")] for p in Path(out).glob("*.lproj"))
            self.assertEqual(found, sorted(LOCALES))
            for loc, word in [("zh-Hans", "处理中"), ("zh-Hant", "處理中"), ("ja", "作業中"),
                              ("ko", "작업 중"), ("de", "Arbeitet"), ("fr", "En cours"), ("es", "Trabajando")]:
                data = subprocess.run(["plutil", "-convert", "json", "-o", "-",
                                       str(Path(out) / f"{loc}.lproj/Localizable.strings")],
                                      check=True, capture_output=True).stdout
                self.assertEqual(json.loads(data)["Working"], word)


if __name__ == "__main__":
    unittest.main()
