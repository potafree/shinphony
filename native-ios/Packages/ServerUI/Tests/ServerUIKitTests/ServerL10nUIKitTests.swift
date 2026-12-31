#if canImport(UIKit)
import Foundation
import HostRender
import ServerUI
import ShinConnect
import ShinDesign
import ShinKit
import ShinL10n
import ShinModels
import ShinStore
import UIKit
import XCTest

/// #906 PR 3 (criterion 3.1): the Add/Edit Computer editor, host key trust, password entry, key import and the
/// connection failure page render localized titles, labels and guidance in zh-Hans and zh-Hant, keep proper nouns,
/// pass the audit at Large and 320 pt AX3 and keep Save/Cancel/Import in the bar (M126).
@MainActor
final class ServerL10nUIKitTests: XCTestCase {
    override func setUp() async throws {
        try await super.setUp()
        ShinL10n.setLanguage(.english, notify: false)
    }

    override func tearDown() async throws {
        ShinL10n.setLanguage(.english, notify: false)
        try await super.tearDown()
    }

    private func assertClean(_ reports: [AccessibilityAuditReport], file: StaticString = #filePath, line: UInt = #line) {
        for report in reports where !report.isClean {
            XCTFail(report.detail(), file: file, line: line)
        }
    }

    private func allViews(_ root: UIView) -> [UIView] {
        [root] + root.subviews.flatMap { allViews($0) }
    }

    /// Every user-visible string reachable from `controller`: its title, bar items, labels, buttons, text views,
    /// accessibility labels and menu entries.
    private func texts(of controller: UIViewController) -> [String] {
        var found: [String] = []
        if let title = controller.title { found.append(title) }
        if let title = controller.navigationItem.title { found.append(title) }
        for item in (controller.navigationItem.leftBarButtonItems ?? []) + (controller.navigationItem.rightBarButtonItems ?? []) {
            if let title = item.title { found.append(title) }
            if let label = item.accessibilityLabel { found.append(label) }
        }
        for view in allViews(controller.view) {
            if let label = view as? UILabel, let text = label.text { found.append(text) }
            if let field = view as? UITextField {
                if let text = field.text { found.append(text) }
                if let placeholder = field.placeholder { found.append(placeholder) }
            }
            if let text = (view as? UITextView)?.text { found.append(text) }
            if let button = view as? UIButton {
                if let title = button.configuration?.title { found.append(title) }
                if let title = button.title(for: .normal) { found.append(title) }
                for child in button.menu?.children ?? [] { found.append(child.title) }
            }
            if let label = view.accessibilityLabel { found.append(label) }
        }
        return found
    }

    private func profile() -> ServerProfile {
        ServerProfile(
            id: "srv-example", name: "Example host", host: "192.0.2.10", port: 22, username: "alex",
            authMethod: .password, colorTag: .blue)
    }

    private func editor() -> ServerEditorViewController {
        ServerEditorViewController(
            theme: .shinphonyDark, original: profile(), storedKeys: [StoredSshKey(id: "key-1", name: "laptop")],
            defaultUsername: "alex", savedPassword: "", onSave: { _ in }, onCancel: {})
    }

    private func trust() -> HostKeyConfirmationViewController {
        HostKeyConfirmationViewController(
            theme: .shinphonyDark,
            model: HostKeyConfirmationModel(
                question: HostKeyQuestion(
                    host: "192.0.2.10", port: 2222, hop: .target, algorithm: "ssh-ed25519",
                    fingerprint: "SHA256:AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA", change: .firstSeen),
                note: .recordsUnreadable),
            onTrust: {}, onReject: {})
    }

    private func password() -> PasswordEntryViewController {
        PasswordEntryViewController(
            theme: .shinphonyDark, model: PasswordEntryModel(protectOnly: false),
            targetLabel: "192.0.2.10:22", onSubmit: { _, _ in }, onCancel: {})
    }

    private func keyImport() -> KeyImportViewController {
        KeyImportViewController(
            theme: .shinphonyDark,
            model: KeyImportModel(inspector: { _, _ in throw PrivateKeyInspectionError.notAKey }),
            onImported: { _ in }, onCancel: {})
    }

    private func failure() -> ConnectionFailureViewController {
        ConnectionFailureViewController(
            theme: .shinphonyDark,
            model: ConnectionFailureModel(failure: ConnectFailure(hop: .target, stage: .session, cause: .hostKeyChanged)))
    }

    private func hosted(_ controller: UIViewController) -> UIViewController {
        HostRender.host(UINavigationController(rootViewController: controller), size: HostRender.Device.iPhone.size,
                        theme: .dark)
        return controller
    }

    func testServerEditorHostKeyTrustPasswordAndFailurePagesRenderInZhHansAndZhHant() {
        let english = texts(of: hosted(editor()))
        XCTAssertTrue(english.contains("Edit Computer"), "\(english)")
        XCTAssertTrue(english.contains("Save"))

        struct Expectation {
            let language: AppLanguage
            let editor: [String]
            let trust: [String]
            let password: [String]
            let keyImport: [String]
            let failure: [String]
        }
        let expected = [
            Expectation(
                language: .simplifiedChinese, editor: ["编辑电脑", "取消", "保存", "地址"],
                trust: ["信任", "拒绝", "指纹"], password: ["使用密码", "保存在此设备"],
                keyImport: ["导入密钥", "私钥"], failure: ["主机密钥已更改", "重试"]),
            Expectation(
                language: .traditionalChinese, editor: ["編輯電腦", "取消", "儲存", "位址"],
                trust: ["信任", "拒絕", "指紋"], password: ["使用密碼", "儲存在此裝置"],
                keyImport: ["匯入金鑰", "私密金鑰"], failure: ["主機金鑰已變更", "重試"]),
        ]
        for item in expected {
            ShinL10n.setLanguage(item.language, notify: false)
            let name = item.language.rawValue
            let pages: [(String, UIViewController, [String])] = [
                ("editor", editor(), item.editor), ("trust", trust(), item.trust),
                ("password", password(), item.password), ("keyImport", keyImport(), item.keyImport),
                ("failure", failure(), item.failure),
            ]
            for (page, controller, wanted) in pages {
                let found = texts(of: hosted(controller))
                for text in wanted {
                    XCTAssertTrue(found.contains { $0.contains(text) }, "\(name) \(page) lacks \(text): \(found)")
                }
                XCTAssertFalse(found.contains("Cancel") || found.contains("Retry") || found.contains("Reject"),
                               "\(name) \(page): no English button left: \(found)")
            }
            let hostKey = texts(of: hosted(trust()))
            XCTAssertTrue(hostKey.contains { $0.contains("SHA256:AAAA") }, "\(name): the fingerprint stays raw: \(hostKey)")
            let barPages: [UIViewController] = [editor(), password(), keyImport()]
            for page in barPages {
                _ = hosted(page)
                let bar = (page.navigationItem.leftBarButtonItems ?? []) + (page.navigationItem.rightBarButtonItems ?? [])
                XCTAssertFalse(bar.isEmpty, "\(name): the bar keeps its Save/Cancel items (M126)")
            }

            let sizes = [CGSize(width: 320, height: 852), HostRender.Device.iPhone.size]
            let categories: [UIContentSizeCategory] = [.large, .accessibilityExtraLarge]
            assertClean(AccessibilityAudit.matrix("server-l10n-editor-\(name)", sizes: sizes, categories: categories) {
                self.editor()
            })
            assertClean(AccessibilityAudit.matrix("server-l10n-trust-\(name)", sizes: sizes, categories: categories) {
                self.trust()
            })
            assertClean(AccessibilityAudit.matrix("server-l10n-password-\(name)", sizes: sizes, categories: categories) {
                self.password()
            })
            assertClean(AccessibilityAudit.matrix("server-l10n-keyimport-\(name)", sizes: sizes, categories: categories) {
                self.keyImport()
            })
            assertClean(AccessibilityAudit.matrix("server-l10n-failure-\(name)", sizes: sizes, categories: categories) {
                self.failure()
            })
        }
    }

    /// Tier A evidence: the Add/Edit Computer editor in zh-Hans Dark, zh-Hant Light and zh-Hans at AX3 (`HOSTRENDER_OUT`).
    func testHostRendersServerEditorInChinese() throws {
        var written = 0
        let variants: [(String, AppLanguage, ShinTheme, HostRender.Theme, UIContentSizeCategory)] = [
            ("zh-Hans-dark", .simplifiedChinese, .appDark, .dark, .large),
            ("zh-Hant-light", .traditionalChinese, .appLight, .light, .large),
            ("zh-Hans-ax3", .simplifiedChinese, .appDark, .dark, .accessibilityExtraLarge),
        ]
        for (variant, language, theme, host, category) in variants {
            ShinL10n.setLanguage(language, notify: false)
            let controller = ServerEditorViewController(
                theme: theme, original: profile(), storedKeys: [StoredSshKey(id: "key-1", name: "laptop")],
                defaultUsername: "alex", savedPassword: "", onSave: { _ in }, onCancel: {})
            let data = try HostRender.png(
                of: UINavigationController(rootViewController: controller), size: HostRender.Device.iPhone.size,
                theme: host, contentSizeCategory: category)
            XCTAssertGreaterThan(data.count, 5_000)
            if let directory = HostRender.outputDirectory {
                try HostRender.write(data, name: "i18n-server-editor-\(variant)", to: directory)
            }
            written += 1
        }
        XCTAssertEqual(written, 3)
    }
}
#endif
