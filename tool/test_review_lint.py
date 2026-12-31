import hashlib
import json
import pathlib
import sys
import tempfile
import unittest

sys.path.insert(0, str(pathlib.Path(__file__).resolve().parent))

import review_lint
import review_lint_native


class RegisteredRulesTest(unittest.TestCase):
    def test_only_native_rules_are_registered(self):
        expected = {"R33", "R37", "R39", "R41"} | {f"NR{i:02d}" for i in range(1, 16)}
        self.assertEqual(set(review_lint.RULES), expected)


class OneGhosttyCopyRuleTest(unittest.TestCase):
    def test_a_second_archive_defining_ghostty_symbols_is_refused(self):
        found = review_lint.second_ghostty_findings({
            'native/ghostty_vt/GhosttyVT.xcframework/ios-arm64/libShinphonyGhosttyVT.a': ['_ghostty_terminal_new'],
            'native/rex_snapshot/ShinphonyRexSnapshot.xcframework/ios-arm64/libShinphonyRexSnapshot.a': [
                '_sp_rex_snapshot_vt', '_ghostty_formatter_terminal_new'],
        })
        self.assertEqual(len(found), 1)
        self.assertIn('libShinphonyRexSnapshot.a', found[0])
        self.assertIn('_ghostty_formatter_terminal_new', found[0])

    def test_a_bridge_that_only_references_ghostty_passes(self):
        self.assertEqual(review_lint.second_ghostty_findings({
            'native/ghostty_vt/GhosttyVT.xcframework/macos-arm64_x86_64/libShinphonyGhosttyVT.a': ['_ghostty_x'],
            'native/rex_snapshot/ShinphonyRexSnapshot.xcframework/ios-arm64/libShinphonyRexSnapshot.a': [
                '_sp_rex_snapshot_vt', '_sp_rex_free'],
        }), [])


class NativeDependencyArchiveRuleTest(unittest.TestCase):
    """M103: a new native SwiftPM dependency needs a recorded release archive build."""

    SWIFTPM = (
        'diff --git a/apple/RemoteScreen/Package.swift b/apple/RemoteScreen/Package.swift\n'
        'new file mode 100644\n'
        '--- /dev/null\n'
        '+++ b/apple/RemoteScreen/Package.swift\n'
        '@@ -0,0 +1,2 @@\n'
        '+    .package(url: "https://github.com/krzyzanowskim/CryptoSwift", from: "1.8.0"),\n'
        '+let package = Package(name: "x")\n'
    )
    PBXPROJ = (
        'diff --git a/native-ios/Shinphony.xcodeproj/project.pbxproj b/native-ios/Shinphony.xcodeproj/project.pbxproj\n'
        '--- a/native-ios/Shinphony.xcodeproj/project.pbxproj\n'
        '+++ b/native-ios/Shinphony.xcodeproj/project.pbxproj\n'
        '@@ -1,0 +2 @@\n'
        '+\t\tAB12 /* XCRemoteSwiftPackageReference "RoyalVNCKit" */ = {\n'
    )
    RECORD = (
        'diff --git a/docs/release_archive_checks.md b/docs/release_archive_checks.md\n'
        '--- a/docs/release_archive_checks.md\n'
        '+++ b/docs/release_archive_checks.md\n'
        '@@ -5,0 +6 @@\n'
        '+| 2026-12-01 | remote-screen-a | CryptoSwift, RoyalVNCKit | signed release archive | ok |\n'
    )

    def test_a_new_swiftpm_package_without_a_record_is_refused(self):
        found = review_lint.native_dependency_findings(self.SWIFTPM)
        self.assertEqual(len(found), 2)
        self.assertIn('apple/RemoteScreen/Package.swift', found[0])
        self.assertIn('docs/release_archive_checks.md', found[-1])

    def test_project_remote_package_references_are_dependencies(self):
        self.assertEqual(len(review_lint.native_dependency_findings(self.PBXPROJ)), 2)

    def test_a_record_in_release_archive_checks_passes(self):
        diff = self.SWIFTPM + self.PBXPROJ + self.RECORD
        self.assertEqual(review_lint.native_dependency_findings(diff), [])

    def test_ordinary_changes_pass(self):
        diff = (
            'diff --git a/native-ios/Shinphony.xcodeproj/project.pbxproj b/native-ios/Shinphony.xcodeproj/project.pbxproj\n'
            '--- a/native-ios/Shinphony.xcodeproj/project.pbxproj\n'
            '+++ b/native-ios/Shinphony.xcodeproj/project.pbxproj\n'
            '@@ -1 +1 @@\n'
            '+\t\t\t\tCURRENT_PROJECT_VERSION = 196;\n'
        )
        self.assertEqual(review_lint.native_dependency_findings(diff), [])

    def test_a_local_native_ios_package_reference_is_not_an_archive_dependency(self):
        diff = (
            'diff --git a/native-ios/Packages/ShinStore/Package.swift b/native-ios/Packages/ShinStore/Package.swift\n'
            '--- a/native-ios/Packages/ShinStore/Package.swift\n'
            '+++ b/native-ios/Packages/ShinStore/Package.swift\n'
            '@@ -5,0 +6 @@\n'
            '+        .package(path: "../ShinModels"),\n'
        )
        self.assertEqual(review_lint.native_dependency_findings(diff), [])

    def test_a_remote_package_in_native_ios_is_still_refused(self):
        diff = (
            'diff --git a/native-ios/Packages/ShinStore/Package.swift b/native-ios/Packages/ShinStore/Package.swift\n'
            '--- a/native-ios/Packages/ShinStore/Package.swift\n'
            '+++ b/native-ios/Packages/ShinStore/Package.swift\n'
            '@@ -5,0 +6 @@\n'
            '+        .package(url: "https://example.com/x.git", from: "1.0.0"),\n'
        )
        self.assertEqual(len(review_lint.native_dependency_findings(diff)), 2)

    def test_a_new_native_ios_binary_target_without_a_record_is_refused(self):
        diff = (
            'diff --git a/native-ios/Packages/ShinSSH/Package.swift b/native-ios/Packages/ShinSSH/Package.swift\n'
            '--- a/native-ios/Packages/ShinSSH/Package.swift\n'
            '+++ b/native-ios/Packages/ShinSSH/Package.swift\n'
            '@@ -15,0 +16 @@\n'
            '+        .binaryTarget(name: "CLibssh2", path: "Vendor/CLibssh2.xcframework"),\n'
        )
        found = review_lint.native_dependency_findings(diff)
        self.assertEqual(len(found), 2)
        self.assertIn('native-ios/Packages/ShinSSH/Package.swift', found[0])
        self.assertEqual(review_lint.native_dependency_findings(diff + self.RECORD), [])


class NativeIosBinaryTargetRuleTest(unittest.TestCase):
    """R37 (M103): every native-ios SwiftPM binaryTarget is SHA-256 pinned."""

    def _package(self, root, content=b'fake archive'):
        package = root / 'native-ios/Packages/Foo'
        package.mkdir(parents=True)
        (package / 'Package.swift').write_text(
            '// swift-tools-version: 5.9\n'
            'import PackageDescription\n'
            'let package = Package(name: "Foo", targets: [.binaryTarget(name: "Foo", path: "Vendor/Foo.xcframework")])\n',
            encoding='utf-8',
        )
        binary = package / 'Vendor/Foo.xcframework/ios-arm64/libFoo.a'
        binary.parent.mkdir(parents=True)
        binary.write_bytes(content)
        return package

    def test_a_pinned_binary_target_passes_and_is_reported_checked(self):
        with tempfile.TemporaryDirectory() as temporary:
            root = pathlib.Path(temporary)
            package = self._package(root)
            digest = hashlib.sha256(b'fake archive').hexdigest()
            (package / 'Vendor/binary-sha256.json').write_text(
                json.dumps({'Foo.xcframework/ios-arm64/libFoo.a': digest}), encoding='utf-8')
            findings, checked = review_lint.native_ios_binary_target_findings(root)
            self.assertEqual(findings, [])
            self.assertEqual(len(checked), 1)
            self.assertIn('Foo', checked[0])
            self.assertIn('Vendor/Foo.xcframework', checked[0])

    def test_an_unpinned_binary_target_path_is_flagged(self):
        with tempfile.TemporaryDirectory() as temporary:
            root = pathlib.Path(temporary)
            self._package(root)
            findings, checked = review_lint.native_ios_binary_target_findings(root)
            self.assertEqual(len(findings), 1)
            self.assertIn('Foo', findings[0])
            self.assertIn('binary-sha256.json', findings[0])
            self.assertEqual(len(checked), 1)

    def test_a_sha_mismatch_against_the_pin_is_flagged(self):
        with tempfile.TemporaryDirectory() as temporary:
            root = pathlib.Path(temporary)
            package = self._package(root)
            (package / 'Vendor/binary-sha256.json').write_text(
                json.dumps({'Foo.xcframework/ios-arm64/libFoo.a': '0' * 64}), encoding='utf-8')
            findings, _checked = review_lint.native_ios_binary_target_findings(root)
            self.assertEqual(len(findings), 1)
            self.assertIn('sha256 mismatch', findings[0])
            self.assertIn('libFoo.a', findings[0])

    def test_a_root_relative_pin_outside_the_package_passes(self):
        with tempfile.TemporaryDirectory() as temporary:
            root = pathlib.Path(temporary)
            package = root / 'native-ios/Packages/Bar'
            package.mkdir(parents=True)
            (package / 'Package.swift').write_text(
                'let package = Package(name: "Bar", targets: [\n'
                '    .binaryTarget(\n'
                '        name: "Bar",\n'
                '        path: "../../../native/bar_pod/Bar.xcframework"\n'
                '    )\n])\n',
                encoding='utf-8',
            )
            binary = root / 'native/bar_pod/Bar.xcframework/ios-arm64/libBar.a'
            binary.parent.mkdir(parents=True)
            binary.write_bytes(b'bar archive')
            digest = hashlib.sha256(b'bar archive').hexdigest()
            (root / 'native/bar_pod/binary-sha256.json').write_text(
                json.dumps({'native/bar_pod/Bar.xcframework/ios-arm64/libBar.a': digest}), encoding='utf-8')
            findings, checked = review_lint.native_ios_binary_target_findings(root)
            self.assertEqual(findings, [])
            self.assertEqual(len(checked), 1)
            self.assertIn('Bar', checked[0])


class TraitHandlerPreviousTraitsRuleTest(unittest.TestCase):
    """M125/NR14: a registerForTraitChanges handler gets the PREVIOUS traits; it must not read them as current."""

    def test_handler_naming_the_previous_traits_traits_is_rejected(self):
        findings = review_lint_native.trait_handler_findings({
            'native-ios/Packages/X/Sources/X/Banner.swift':
                'registerForTraitChanges([UITraitPreferredContentSizeCategory.self]) { (self: Self, traits: UITraitCollection) in\n'
                '    self.category = traits.preferredContentSizeCategory\n}\n',
            'native-ios/Packages/X/Sources/X/Button.swift':
                'let a = 1\nregisterForTraitChanges([UITraitPreferredContentSizeCategory.self]) {\n'
                '    (self: WebToolbarButton, traits: UITraitCollection) in\n'
                '    self.refresh(category: traits.preferredContentSizeCategory)\n}\n',
            'native-ios/Packages/X/Sources/X/Handler.swift':
                'field.registerForTraitChanges([UITraitPreferredContentSizeCategory.self], handler: { [weak self] (_: ShinTextField, t: UITraitCollection) in\n'
                '    self?.apply(t)\n})\n',
        })
        self.assertEqual(len(findings), 3, findings)
        self.assertTrue(any('Banner.swift:1' in f for f in findings))
        self.assertTrue(any('Button.swift:2' in f for f in findings))
        self.assertTrue(any('Handler.swift:1' in f for f in findings))

    def test_ignored_or_previous_named_parameter_and_allow_comment_are_accepted(self):
        findings = review_lint_native.trait_handler_findings({
            'native-ios/Packages/X/Sources/X/A.swift':
                'registerForTraitChanges([UITraitPreferredContentSizeCategory.self]) { (self: Self, _: UITraitCollection) in\n'
                '    self.refresh()\n}\n',
            'native-ios/Packages/X/Sources/X/B.swift':
                'registerForTraitChanges([UITraitUserInterfaceStyle.self]) { (self: Self, previous: UITraitCollection) in\n'
                '    if previous.userInterfaceStyle != self.traitCollection.userInterfaceStyle { self.refresh() }\n}\n',
            'native-ios/Packages/X/Sources/X/C.swift':
                '// review-lint: allow NR14 compares old and new explicitly\n'
                'registerForTraitChanges([UITraitUserInterfaceStyle.self]) { (self: Self, old: UITraitCollection) in\n}\n',
            'native-ios/Packages/X/Sources/X/D.swift':
                'registerForTraitChanges([UITraitPreferredContentSizeCategory.self], target: self, action: #selector(f))\n',
        })
        self.assertEqual(findings, [])


class UserDefaultsStandardRuleTest(unittest.TestCase):
    """M123/NR13: the native app reads and writes defaults through ShinStore, never UserDefaults.standard."""

    def test_standard_outside_shin_store_is_rejected(self):
        findings = review_lint_native.userdefaults_standard_findings({
            'native-ios/Packages/ShinTrace/Sources/ShinTrace/TapTrace.swift':
                'let lines = UserDefaults.standard.stringArray(forKey: key)\n',
            'native-ios/App/AppServices.swift':
                'let defaults = UserDefaults.standard\n',
            'native-ios/Packages/ShinNotify/Sources/ShinNotify/Presence/NotificationPresence.swift':
                'defaults.set(value, forKey: key)\n',
        })
        self.assertEqual(len(findings), 2)
        self.assertTrue(any('TapTrace.swift:1' in f for f in findings))
        self.assertTrue(any('AppServices.swift:1' in f for f in findings))

    def test_shin_store_and_an_allow_comment_are_accepted(self):
        findings = review_lint_native.userdefaults_standard_findings({
            'native-ios/Packages/ShinStore/Sources/ShinStore/Defaults/DefaultsBackend.swift':
                'defaults = suiteName.flatMap(UserDefaults.init(suiteName:)) ?? .standard\n',
            'native-ios/Packages/ShinPairing/Tests/ShinPairingTests/Pairing/PairingSecurityTests.swift':
                'let all = UserDefaults.standard.dictionaryRepresentation() '
                '// review-lint: allow NR13 the test proves the secret is not in the defaults\n',
        })
        self.assertEqual(findings, [])

    def test_suites_are_not_the_shared_store(self):
        findings = review_lint_native.userdefaults_standard_findings({
            'native-ios/Packages/ShinTrace/Tests/ShinTraceTests/TapTraceStoreTests.swift':
                'let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))\n',
        })
        self.assertEqual(findings, [])

    def test_the_tree_is_green(self):
        self.assertEqual(review_lint_native.nr13(), [])


class UnittestMainPositionTest(unittest.TestCase):
    """M113: tests defined after the __main__ block never run as a script."""

    def test_main_before_a_class_is_refused(self):
        text = "import unittest\nclass A(unittest.TestCase):\n    pass\n\nif __name__ == '__main__':\n    unittest.main()\n\nclass B(unittest.TestCase):\n    pass\n"
        found = review_lint.unittest_main_position_findings({"tool/test_x.py": text})
        self.assertEqual(len(found), 1)
        self.assertIn("class B", found[0])

    def test_main_at_the_end_passes(self):
        text = "import unittest\nclass A(unittest.TestCase):\n    pass\n\nif __name__ == '__main__':\n    unittest.main()\n"
        self.assertEqual(review_lint.unittest_main_position_findings({"tool/test_x.py": text}), [])


if __name__ == '__main__':
    unittest.main()
