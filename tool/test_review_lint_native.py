import unittest

import review_lint
import review_lint_native as native


class SwitchTintRuleTest(unittest.TestCase):
    def test_token_tinted_switch_component_passes(self):
        found = native.switch_findings({
            "native-ios/Packages/ShinDesign/Sources/ShinDesign/Components/ShinSwitch.swift":
                "let s = UISwitch()\ns.onTintColor = ShinDesign.Color.accent\n",
            "native-ios/Packages/SettingsUI/Sources/SettingsUI/General/General.swift":
                "let row = ShinSwitch(isOn: true)\n",
        })
        self.assertEqual(found, [])

    def test_bare_uiswitch_outside_the_component_is_rejected(self):
        found = native.switch_findings({
            "native-ios/Packages/SettingsUI/Sources/SettingsUI/General/General.swift":
                "let s = UISwitch()\n",
        })
        self.assertEqual(len(found), 1)
        self.assertIn("General.swift:1", found[0])

    def test_system_green_tint_is_rejected_even_in_a_component_file(self):
        found = native.switch_findings({
            "native-ios/Packages/ShinDesign/Sources/ShinDesign/Components/ShinSwitch.swift":
                "s.onTintColor = .systemGreen\n",
        })
        self.assertEqual(len(found), 1)


class SessionDelegateRuleTest(unittest.TestCase):
    LAZY_SELF = (
        "final class Fetcher: NSObject, URLSessionDataDelegate {\n"
        "    private lazy var session: URLSession = {\n"
        "        let c = URLSessionConfiguration.ephemeral\n"
        "        return URLSession(configuration: c, delegate: self, delegateQueue: nil)\n"
        "    }()\n"
        "    deinit {\n"
        "        session.invalidateAndCancel()\n"
        "    }\n"
        "}\n")

    def test_lazy_session_with_self_delegate_touched_in_deinit_is_rejected(self):
        found = native.session_delegate_findings({"native-ios/Packages/X/Sources/X/F.swift": self.LAZY_SELF})
        self.assertEqual(len(found), 2)
        self.assertIn("F.swift:4", found[0])
        self.assertIn("F.swift:6", found[1])

    def test_multiline_self_delegate_is_rejected(self):
        found = native.session_delegate_findings({"native-ios/Packages/X/Sources/X/F.swift":
            "let s = URLSession(\n    configuration: c,\n    delegate: self,\n    delegateQueue: nil)\n"})
        self.assertEqual(len(found), 1)

    def test_separate_delegate_and_init_session_pass(self):
        found = native.session_delegate_findings({"native-ios/Packages/X/Sources/X/F.swift":
            "final class Fetcher {\n"
            "    private let session: URLSession\n"
            "    init() { session = URLSession(configuration: c, delegate: handler, delegateQueue: nil) }\n"
            "    deinit { session.invalidateAndCancel() }\n"
            "    func load() { _ = URLSession(configuration: .ephemeral) ; let d = Foo(delegate: self) }\n"
            "}\n"
            "final class Bridge {\n"
            "    private lazy var session: URLSession = { URLSession(configuration: c, delegate: delegate, delegateQueue: nil) }()\n"
            "}\n"})
        self.assertEqual(found, [])


class PillRadiusRuleTest(unittest.TestCase):
    def test_raw_pill_radius_is_rejected(self):
        found = native.pill_radius_findings({
            "native-ios/Packages/HomeUI/Sources/HomeUI/Capsule/View.swift":
                "layer.cornerRadius = ShinRadius.pill\n"
                "dot.layer.cornerRadius = CGFloat(ShinRadius.pill)\n",
        })
        self.assertEqual(len(found), 2)

    def test_clamped_pill_radius_passes(self):
        found = native.pill_radius_findings({
            "native-ios/Packages/ShinDesign/Sources/ShinDesign/Components/ShinSegments.swift":
                "pillView.layer.cornerRadius = min(ShinRadius.pill, pillView.bounds.height / 2)\n"
                "layer.cornerRadius = bounds.height / 2\n",
        })
        self.assertEqual(found, [])


class CornerRadiusRuleTest(unittest.TestCase):
    def test_token_corner_radius_passes(self):
        found = native.corner_radius_findings({
            "native-ios/Packages/HomeUI/Sources/HomeUI/List/Row.swift":
                "view.layer.cornerRadius = ShinDesign.Corner.card\n"
                "config.background.cornerRadius = ShinDesign.Corner.chip\n",
        })
        self.assertEqual(found, [])

    def test_numeric_corner_radius_is_rejected(self):
        found = native.corner_radius_findings({
            "native-ios/Packages/HomeUI/Sources/HomeUI/List/Row.swift":
                "view.layer.cornerRadius = 12\n",
        })
        self.assertEqual(len(found), 1)
        self.assertIn("Row.swift:1", found[0])

    def test_token_definition_file_may_hold_literals(self):
        found = native.corner_radius_findings({
            "native-ios/Packages/ShinDesign/Sources/ShinDesign/Tokens/Corner.swift":
                "static let card: CGFloat = 14\n"
                "view.layer.cornerRadius = 14\n",
        })
        self.assertEqual(found, [])


class ColourTokenRuleTest(unittest.TestCase):
    def test_token_colour_and_theme_colour_pass(self):
        found = native.colour_findings({
            "native-ios/Packages/HomeUI/Sources/HomeUI/List/Row.swift":
                "view.backgroundColor = ShinDesign.Color.canvas\n"
                "handle.tintColor = UIColor(argb: theme.cursor)\n",
        })
        self.assertEqual(found, [])

    def test_literal_uicolour_is_rejected(self):
        found = native.colour_findings({
            "native-ios/Packages/HomeUI/Sources/HomeUI/List/Row.swift":
                "view.backgroundColor = UIColor(red: 0x1F / 255, green: 0, blue: 0, alpha: 1)\n",
        })
        self.assertEqual(len(found), 1)
        self.assertIn("Row.swift:1", found[0])

    def test_hex_literal_in_a_colour_assignment_is_rejected(self):
        found = native.colour_findings({
            "native-ios/Packages/HomeUI/Sources/HomeUI/List/Row.swift":
                "let tint = CGColor(red: 1, green: 0, blue: 0, alpha: 1) // 0xFF0000\n",
        })
        self.assertEqual(len(found), 1)

    def test_tokens_and_tests_are_out_of_scope(self):
        found = native.colour_findings({
            "native-ios/Packages/ShinDesign/Sources/ShinDesign/Tokens/Color.swift":
                "static let canvas = UIColor(red: 0.1, green: 0.1, blue: 0.1, alpha: 1)\n",
            "native-ios/Packages/HomeUI/Tests/HomeUITests/RowTests.swift":
                "let c = UIColor(red: 1, green: 0, blue: 0, alpha: 1)\n",
        })
        self.assertEqual(found, [])


class ProtectedPasswordKeychainRuleTest(unittest.TestCase):
    GOOD = (
        "let a = SecAccessControlCreateWithFlags(nil, "
        "kSecAttrAccessibleWhenPasscodeSetThisDeviceOnly, .biometryCurrentSet, &error)\n"
        "q[kSecAttrAccessControl as String] = access\n"
        "q[kSecAttrSynchronizable as String: false] = true\n"
        "let s = SecItemCopyMatching(q, &item)\n"
        "q[kSecUseAuthenticationContext as String] = context\n"
    )

    def test_strict_constraints_pass(self):
        found = native.protected_password_findings({
            "native-ios/Packages/ShinAuth/Sources/ShinAuth/ProtectedSshPassword.swift": self.GOOD,
        })
        self.assertEqual(found, [])

    def test_a_removed_constraint_is_rejected(self):
        found = native.protected_password_findings({
            "native-ios/Packages/ShinAuth/Sources/ShinAuth/ProtectedSshPassword.swift":
                self.GOOD.replace(".biometryCurrentSet", ".userPresence"),
        })
        self.assertEqual(len(found), 2)
        self.assertTrue(any("biometryCurrentSet" in item for item in found))

    def test_a_passcode_fallback_flag_is_rejected(self):
        found = native.protected_password_findings({
            "native-ios/Packages/ShinAuth/Sources/ShinAuth/ProtectedSshPassword.swift":
                self.GOOD + "let f: SecAccessControlCreateFlags = .deviceOwnerAuthentication\n",
        })
        self.assertEqual(len(found), 1)

    def test_no_protected_password_file_yet_passes(self):
        found = native.protected_password_findings({
            "native-ios/Packages/ShinAuth/Sources/ShinAuth/Policy.swift": "struct Policy {}\n",
        })
        self.assertEqual(found, [])


class BareActiveRuleTest(unittest.TestCase):
    def test_switch_on_application_state_passes(self):
        found = native.bare_active_findings({
            "native-ios/Packages/ShinAuth/Sources/ShinAuth/Policy.swift":
                "switch app.applicationState {\ncase .active: break\ncase .inactive: wait()\n}\n",
        })
        self.assertEqual(found, [])

    def test_bare_active_guard_is_rejected(self):
        found = native.bare_active_findings({
            "native-ios/Packages/ShinAuth/Sources/ShinAuth/Policy.swift":
                "guard app.applicationState == .active else { return }\n"
                "if app.applicationState != .active { fail() }\n",
        })
        self.assertEqual(len(found), 2)


class AddedCommentRuleTest(unittest.TestCase):
    def diff(self, *added, path="native-ios/App/Root.swift"):
        body = "".join(f"+{line}\n" for line in added)
        return f"--- a/{path}\n+++ b/{path}\n@@ -1,0 +10,{len(added)} @@\n{body}"

    def test_doc_comment_and_code_pass(self):
        found = native.added_comment_findings(self.diff(
            "/// Defines the public contract.",
            "let answer = 42",
        ))
        self.assertEqual(found, [])

    def test_new_plain_comment_is_rejected(self):
        found = native.added_comment_findings(self.diff("  // do not remove this later"))
        self.assertEqual(len(found), 1)
        self.assertIn("Root.swift:10", found[0])

    def test_non_swift_paths_are_ignored(self):
        found = native.added_comment_findings(self.diff("// note", path="native-ios/tool/check.sh"))
        self.assertEqual(found, [])

    def test_slashes_inside_a_string_are_not_a_comment(self):
        found = native.added_comment_findings(self.diff('let u = "a//b"'))
        self.assertEqual(found, [])


class StrayFileRuleTest(unittest.TestCase):
    def test_clean_tree_passes(self):
        found = native.stray_file_findings([
            "native-ios/App/Root.swift",
            "native-ios/Packages/ShinDesign/Package.swift",
        ])
        self.assertEqual(found, [])

    def test_import_named_and_backup_files_are_rejected(self):
        found = native.stray_file_findings([
            "native-ios/dart:ui",
            "native-ios/App/Root.swift.orig",
            "native-ios/.DS_Store",
        ])
        self.assertEqual(len(found), 3)


class UiImportRuleTest(unittest.TestCase):
    def test_ui_package_importing_protocol_packages_passes(self):
        found = native.ui_import_findings({
            "native-ios/Packages/HomeUI/Sources/HomeUI/List/Row.swift":
                "import ShinKit\nimport ShinDesign\n",
            "native-ios/Packages/ShinSSH/Sources/ShinSSH/SSHSession.swift":
                "import CLibssh2\n",
        })
        self.assertEqual(found, [])

    def test_ui_package_importing_a_binary_module_is_rejected(self):
        found = native.ui_import_findings({
            "native-ios/Packages/HomeUI/Sources/HomeUI/List/Row.swift":
                "import GhosttyVT\n",
            "native-ios/Packages/TerminalUI/Sources/TerminalUI/TerminalView.swift":
                "import COpenSSLCrypto\n",
        })
        self.assertEqual(len(found), 2)



class LocalPackageArchiveRuleTest(unittest.TestCase):
    LOCAL = (
        'diff --git a/native-ios/Shinphony.xcodeproj/project.pbxproj b/native-ios/Shinphony.xcodeproj/project.pbxproj\n'
        '--- a/native-ios/Shinphony.xcodeproj/project.pbxproj\n'
        '+++ b/native-ios/Shinphony.xcodeproj/project.pbxproj\n'
        '@@ -1,0 +2,6 @@\n'
        '+\t\t33855FD4 /* XCLocalSwiftPackageReference "Packages/AppShell" */,\n'
        '+\t\t33855FD4 /* XCLocalSwiftPackageReference "Packages/AppShell" */ = {\n'
        '+\t\t\tisa = XCLocalSwiftPackageReference;\n'
        '+\t\t\tisa = XCSwiftPackageProductDependency;\n'
        'diff --git a/native-ios/project.yml b/native-ios/project.yml\n'
        '--- a/native-ios/project.yml\n'
        '+++ b/native-ios/project.yml\n'
        '@@ -1,0 +2,2 @@\n'
        '+  AppShell:\n'
        '+    path: Packages/AppShell\n'
    )
    REMOTE = (
        'diff --git a/native-ios/Shinphony.xcodeproj/project.pbxproj b/native-ios/Shinphony.xcodeproj/project.pbxproj\n'
        '--- a/native-ios/Shinphony.xcodeproj/project.pbxproj\n'
        '+++ b/native-ios/Shinphony.xcodeproj/project.pbxproj\n'
        '@@ -1,0 +2 @@\n'
        '+\t\t\tisa = XCRemoteSwiftPackageReference;\n'
    )

    def test_local_package_reference_and_product_dependency_need_no_archive_record(self):
        self.assertEqual(review_lint.native_dependency_findings(self.LOCAL), [])

    def test_remote_package_reference_still_needs_an_archive_record(self):
        found = review_lint.native_dependency_findings(self.REMOTE)
        self.assertEqual(len(found), 2)
        self.assertIn("XCRemoteSwiftPackageReference", found[0])


class PowerLedgerRuleTest(unittest.TestCase):
    PATH = "native-ios/Packages/X/Sources/X/Poller.swift"

    @staticmethod
    def entry(kind, file=PATH, count=1, status="tracked-legacy"):
        return {"id": f"{kind}-{file}", "owner": "X", "file": file, "kind": kind, "count": count,
                "cadence": "1 s", "start_stop": "start on appear, stop on disappear", "status": status}

    @staticmethod
    def ledger(*entries):
        return {"schema": "shinphony.power-ledger.v1", "entries": list(entries)}

    def check(self, source, *entries, path=PATH):
        return native.power_ledger_findings({path: source}, self.ledger(*entries))

    TIMER = "let t = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { _ in tick() }\n"
    ONE_SHOT = "let t = Timer.scheduledTimer(withTimeInterval: 1, repeats: false) { _ in tick() }\n"
    SOURCE = "source.schedule(deadline: .now(), repeating: .seconds(2))\n"
    SLEEP = "while !Task.isCancelled {\n    poll()\n    try? await Task.sleep(nanoseconds: 1_000_000_000)\n}\n"

    def test_unregistered_repeating_timer_is_rejected(self):
        found = self.check(self.TIMER)
        self.assertEqual(len(found), 1)
        self.assertIn("Poller.swift:1", found[0])
        self.assertIn("power_ledger.json", found[0])

    def test_registered_repeating_timer_passes(self):
        self.assertEqual(self.check(self.TIMER, self.entry("timer")), [])

    def test_one_shot_timer_needs_no_entry(self):
        self.assertEqual(self.check(self.ONE_SHOT), [])

    def test_multiline_repeating_timer_is_found(self):
        found = self.check("Timer.scheduledTimer(\n    withTimeInterval: 1,\n    repeats: true,\n    block: { _ in })\n")
        self.assertEqual(len(found), 1)

    def test_repeating_dispatch_source_timer_is_rejected_until_registered(self):
        self.assertEqual(len(self.check(self.SOURCE)), 1)
        self.assertEqual(self.check(self.SOURCE, self.entry("dispatch-timer")), [])

    def test_dispatch_source_timer_without_repeat_passes(self):
        self.assertEqual(self.check("source.schedule(deadline: .now() + 1, repeating: .never)\n"), [])
        self.assertEqual(self.check("source.schedule(deadline: .now() + 1)\n"), [])

    def test_while_loop_that_sleeps_is_rejected_until_registered(self):
        self.assertEqual(len(self.check(self.SLEEP)), 1)
        self.assertEqual(self.check(self.SLEEP, self.entry("sleep-loop")), [])

    def test_clock_sleep_in_a_while_loop_counts(self):
        found = self.check("while running {\n    try await clock.sleep(for: .seconds(1))\n}\n")
        self.assertEqual(len(found), 1)

    def test_sleep_outside_a_loop_and_loop_without_sleep_pass(self):
        self.assertEqual(self.check("func wait() async { try? await Task.sleep(nanoseconds: 5) }\n"), [])
        self.assertEqual(self.check("while index < 3 {\n    index += 1\n}\n"), [])

    def test_second_site_in_a_file_needs_its_own_count(self):
        both = self.TIMER + self.TIMER
        self.assertEqual(len(self.check(both, self.entry("timer"))), 1)
        self.assertEqual(self.check(both, self.entry("timer", count=2)), [])

    def test_stale_entry_without_a_site_is_rejected(self):
        found = self.check("let x = 1\n", self.entry("timer"))
        self.assertEqual(len(found), 1)
        self.assertIn("stale", found[0])

    def test_entry_for_a_missing_file_is_stale(self):
        found = native.power_ledger_findings({}, self.ledger(self.entry("timer")))
        self.assertEqual(len(found), 1)

    def test_entry_needs_owner_cadence_start_stop_and_known_status(self):
        bad = dict(self.entry("timer"), status="maybe")
        del bad["owner"]
        found = self.check(self.TIMER, bad)
        self.assertTrue(any("owner" in line for line in found))
        self.assertTrue(any("status" in line for line in found))

    def test_comments_and_tests_are_ignored(self):
        self.assertEqual(self.check("// Timer.scheduledTimer(withTimeInterval: 1, repeats: true)\n"), [])
        self.assertEqual(self.check(self.TIMER, path="native-ios/Packages/X/Tests/XTests/PollerTests.swift"), [])

    def test_allow_comment_skips_a_site(self):
        self.assertEqual(self.check("// review-lint: allow NR15 proven one-off\n" + self.TIMER), [])

    def test_remote_screen_and_app_sources_are_scanned(self):
        self.assertEqual(len(self.check(self.TIMER, path="apple/RemoteScreen/Sources/ShinphonyRemoteScreen/Poll.swift")), 1)
        self.assertEqual(len(self.check(self.TIMER, path="native-ios/App/AppPoll.swift")), 1)

    def test_the_real_tree_matches_the_real_ledger(self):
        self.assertEqual(native.nr15(), [])


if __name__ == "__main__":
    unittest.main()
