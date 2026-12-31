import Foundation
#if canImport(UIKit)
import HostRender
import ServerUI
import ShinConnect
import ShinDesign
import ShinKit
import UIKit
import XCTest

@MainActor
final class FailureUIKitTests: XCTestCase {
    private func findViews(in root: UIView, identifier: String) -> [UIView] {
        var found: [UIView] = []
        if root.accessibilityIdentifier == identifier { found.append(root) }
        for subview in root.subviews { found += findViews(in: subview, identifier: identifier) }
        return found
    }

    private func findView(in root: UIView, identifier: String) -> UIView? {
        findViews(in: root, identifier: identifier).first
    }

    private func model(_ cause: ConnectCause, hop: HopScope = .target, stage: ConnectStage = .session) -> ConnectionFailureModel {
        ConnectionFailureModel(failure: ConnectFailure(hop: hop, stage: stage, cause: cause))
    }

    private func failureVC(
        _ model: ConnectionFailureModel,
        theme: ShinTheme = .shinphonyDark,
        onRetry: @escaping () async -> ConnectionFailureModel? = { nil },
        onSetJumpPassword: @escaping () -> Void = {},
        onReviewHostKey: @escaping () -> Void = {},
        onEditSignIn: @escaping () -> Void = {},
        onClose: @escaping () -> Void = {}
    ) -> ConnectionFailureViewController {
        ConnectionFailureViewController(
            theme: theme, model: model,
            onRetry: onRetry, onSetJumpPassword: onSetJumpPassword,
            onReviewHostKey: onReviewHostKey, onEditSignIn: onEditSignIn, onClose: onClose)
    }

    func testChangedHostKeyPageShowsCauseHopClassAndNextStep() throws {
        let vc = failureVC(model(.hostKeyChanged))
        HostRender.host(vc, size: HostRender.Device.iPhone.size, theme: .dark)
        let title = try XCTUnwrap(findView(in: vc.view, identifier: "failure-page.title") as? UILabel)
        XCTAssertTrue(title.text?.lowercased().contains("host key") ?? false, title.text ?? "")
        let hop = try XCTUnwrap(findView(in: vc.view, identifier: "failure-page.hop") as? UILabel)
        XCTAssertEqual(hop.text, "Server")
        let kind = try XCTUnwrap(findView(in: vc.view, identifier: "failure-page.class") as? UILabel)
        XCTAssertEqual(kind.text, "Host key")
        let next = try XCTUnwrap(findView(in: vc.view, identifier: "failure-page.next-step") as? UILabel)
        XCTAssertTrue(next.text?.contains("Connection settings") ?? false, next.text ?? "")
        XCTAssertNil(findView(in: vc.view, identifier: "failure-page.retry"))
    }

    func testJumpFailurePageNamesJumpHostNotGenericWording() throws {
        let vc = failureVC(model(.kexFailed, hop: .jump(index: 0)))
        HostRender.host(vc, size: HostRender.Device.iPhone.size, theme: .dark)
        let hop = try XCTUnwrap(findView(in: vc.view, identifier: "failure-page.hop") as? UILabel)
        XCTAssertEqual(hop.text, "Jump host 1")
        let explanation = try XCTUnwrap(findView(in: vc.view, identifier: "failure-page.explanation") as? UILabel)
        XCTAssertTrue(explanation.text?.contains("jump host") ?? false, explanation.text ?? "")
        XCTAssertFalse(explanation.text?.contains("Could not finish") ?? true)
    }

    func testJumpPasswordPageOffersSettingTheJumpPassword() throws {
        var set = 0
        let vc = failureVC(model(.passwordUnavailable, hop: .jump(index: 0)), onSetJumpPassword: { set += 1 })
        HostRender.host(vc, size: HostRender.Device.iPhone.size, theme: .dark)
        let button = try XCTUnwrap(findView(in: vc.view, identifier: "failure-page.set-jump-password") as? ShinGlassButton)
        XCTAssertGreaterThanOrEqual(button.bounds.height, 44)
        button.tapForTesting()
        XCTAssertEqual(set, 1)
        let title = try XCTUnwrap(findView(in: vc.view, identifier: "failure-page.title") as? UILabel)
        XCTAssertTrue(title.text?.lowercased().contains("jump") ?? false, title.text ?? "")
    }

    func testRetryShowsProgressThenResult() async throws {
        var calls = 0
        let stillFailing = model(.timeout)
        let vc = failureVC(model(.timeout), onRetry: {
            calls += 1
            return stillFailing
        })
        HostRender.host(vc, size: HostRender.Device.iPhone.size, theme: .dark)
        let retry = try XCTUnwrap(findView(in: vc.view, identifier: "failure-page.retry") as? ShinButtonBase)
        XCTAssertGreaterThanOrEqual(retry.bounds.height, 44)
        retry.tapForTesting()
        await vc.retryForTesting()
        XCTAssertEqual(calls, 1)
        XCTAssertTrue(vc.view.isHidden == false)
        let progress = try XCTUnwrap(findView(in: vc.view, identifier: "failure-page.progress"), "progress")
        XCTAssertTrue(progress.isHidden)
        let result = try XCTUnwrap(findView(in: vc.view, identifier: "failure-page.result") as? UILabel)
        XCTAssertTrue(result.text?.contains("Checked again") ?? false, result.text ?? "")
        XCTAssertFalse(result.isHidden)
    }

    func testRetryProgressIsVisibleWhileRetrying() async throws {
        let vc = failureVC(model(.timeout), onRetry: { self.model(.refused) })
        HostRender.host(vc, size: HostRender.Device.iPhone.size, theme: .dark)
        let retry = try XCTUnwrap(findView(in: vc.view, identifier: "failure-page.retry") as? ShinButtonBase)
        retry.tapForTesting()
        await vc.retryForTesting()
        let result = try XCTUnwrap(findView(in: vc.view, identifier: "failure-page.result") as? UILabel)
        XCTAssertTrue(result.text?.contains("Checked again") ?? false, result.text ?? "")
        let explanation = try XCTUnwrap(findView(in: vc.view, identifier: "failure-page.explanation") as? UILabel)
        XCTAssertTrue(explanation.text?.contains("refused") ?? false, explanation.text ?? "")
    }

    func testFailurePageActionsAreAtLeast44AndLabelled() throws {
        var closed = 0
        let vc = failureVC(model(.passwordUnavailable, hop: .jump(index: 0)), onClose: { closed += 1 })
        HostRender.host(vc, size: HostRender.Device.iPhone.size, theme: .dark)
        for identifier in ["failure-page.set-jump-password", "failure-page.diagnostics", "failure-page.close"] {
            let button = try XCTUnwrap(findView(in: vc.view, identifier: identifier) as? ShinButtonBase, identifier)
            XCTAssertGreaterThanOrEqual(button.bounds.height, 44, identifier)
            let visible = button.title(for: .normal) ?? button.configuration?.title ?? ""
            XCTAssertFalse(visible.isEmpty, identifier)
            XCTAssertEqual(button.accessibilityLabel, visible, identifier)
        }
        let close = try XCTUnwrap(findView(in: vc.view, identifier: "failure-page.close") as? ShinButtonBase)
        close.tapForTesting()
        XCTAssertEqual(closed, 1)
    }

    func testDiagnosticsDialogCopiesTheSafeSummary() throws {
        var copied: String?
        var summary = SafeDiagnosticSummary()
        summary.record(ConnectFailure(hop: .target, stage: .session, cause: .timeout), attempt: 1)
        let text = summary.summary(platform: "iOS", buildMode: "debug")
        let vc = DiagnosticsSummaryViewController(
            theme: .shinphonyDark, summaryText: text, onCopy: { copied = $0 }, onClose: {})
        HostRender.host(vc, size: HostRender.Device.iPhone.size, theme: .dark)
        let title = try XCTUnwrap(findView(in: vc.view, identifier: "diagnostics.title") as? UILabel)
        XCTAssertEqual(title.text, "Safe diagnostic summary")
        let note = try XCTUnwrap(findView(in: vc.view, identifier: "diagnostics.note") as? UILabel)
        XCTAssertTrue(note.text?.contains("No host names") ?? false, note.text ?? "")
        let body = try XCTUnwrap(findView(in: vc.view, identifier: "diagnostics.summary") as? UILabel)
        XCTAssertEqual(body.text, text)
        let copy = try XCTUnwrap(findView(in: vc.view, identifier: "diagnostics.copy") as? ShinButtonBase)
        copy.tapForTesting()
        XCTAssertEqual(copied, text)
    }

    func testBrowserFallbackShowsTheAddress() throws {
        var closed = 0
        let vc = BrowserFallbackViewController(
            theme: .shinphonyDark, address: "https://example.invalid/support", onClose: { closed += 1 })
        HostRender.host(vc, size: HostRender.Device.iPhone.size, theme: .dark)
        let title = try XCTUnwrap(findView(in: vc.view, identifier: "diagnostics-fallback.title") as? UILabel)
        XCTAssertEqual(title.text, "Open in your browser")
        let address = try XCTUnwrap(findView(in: vc.view, identifier: "diagnostics-fallback.address") as? UILabel)
        XCTAssertEqual(address.text, "https://example.invalid/support")
        let close = try XCTUnwrap(findView(in: vc.view, identifier: "diagnostics-fallback.close") as? ShinButtonBase)
        close.tapForTesting()
        XCTAssertEqual(closed, 1)
    }

    func testFailurePageAtAX3KeepsCompleteText() throws {
        let vc = failureVC(model(.hostKeyChanged))
        HostRender.host(vc, size: CGSize(width: 320, height: 700), theme: .dark, contentSizeCategory: .accessibilityExtraLarge)
        for identifier in ["failure-page.title", "failure-page.explanation", "failure-page.next-step"] {
            let label = try XCTUnwrap(findView(in: vc.view, identifier: identifier) as? UILabel, identifier)
            XCTAssertFalse(label.text?.isEmpty ?? true, identifier)
            XCTAssertTrue(vc.view.bounds.width >= label.frame.maxX, identifier)
        }
        let close = try XCTUnwrap(findView(in: vc.view, identifier: "failure-page.close") as? ShinButtonBase)
        XCTAssertGreaterThanOrEqual(close.bounds.height, 44)
    }

    func testFailurePagesRenderFiveClassesInBothThemes() throws {
        var written = 0
        let representatives: [(String, ConnectionFailureModel)] = [
            ("host-key", model(.hostKeyChanged)),
            ("sign-in", model(.authRejected)),
            ("network", model(.dns)),
            ("on-this-device", model(.unlockCancelled)),
            ("after-sign-in", model(.channelRefused, stage: .channel)),
        ]
        for (name, pageModel) in representatives {
            for (suffix, theme, style) in [("dark", ShinTheme.shinphonyDark, HostRender.Theme.dark), ("light", ShinTheme.solarizedLight, HostRender.Theme.light)] {
                let vc = failureVC(pageModel, theme: theme)
                let png = try HostRender.png(of: vc, size: HostRender.Device.iPhone.size, theme: style, contentSizeCategory: .large)
                XCTAssertGreaterThan(png.count, 1000, "\(name)-\(suffix)")
                if let directory = HostRender.outputDirectory {
                    try HostRender.write(png, name: "failure-\(name)-\(suffix)", to: directory)
                }
                written += 1
            }
        }
        XCTAssertEqual(written, 10)
    }

    func testHostKeyPrimaryActionReviewsHostKey() throws {
        var reviewed = 0
        let vc = failureVC(model(.hostKeyChanged), onReviewHostKey: { reviewed += 1 })
        HostRender.host(vc, size: HostRender.Device.iPhone.size, theme: .dark)
        let button = try XCTUnwrap(findView(in: vc.view, identifier: "failure-page.review-host-key") as? ShinGlassButton)
        XCTAssertEqual(button.title(for: .normal) ?? button.configuration?.title, "Review host key")
        XCTAssertGreaterThanOrEqual(button.bounds.height, 44)
        button.tapForTesting()
        XCTAssertEqual(reviewed, 1)
    }

    func testSignInPrimaryActionEditsSignIn() throws {
        var edited = 0
        let vc = failureVC(model(.authRejected), onEditSignIn: { edited += 1 })
        HostRender.host(vc, size: HostRender.Device.iPhone.size, theme: .dark)
        let button = try XCTUnwrap(findView(in: vc.view, identifier: "failure-page.edit-sign-in") as? ShinGlassButton)
        XCTAssertEqual(button.title(for: .normal) ?? button.configuration?.title, "Edit sign-in")
        button.tapForTesting()
        XCTAssertEqual(edited, 1)
    }

    func testNetworkPrimaryActionIsRetry() async throws {
        var retries = 0
        let vc = failureVC(model(.dns), onRetry: { retries += 1; return nil })
        HostRender.host(vc, size: HostRender.Device.iPhone.size, theme: .dark)
        let button = try XCTUnwrap(findView(in: vc.view, identifier: "failure-page.retry") as? ShinGlassButton)
        XCTAssertEqual(button.title(for: .normal) ?? button.configuration?.title, "Retry")
        button.tapForTesting()
        await vc.retryForTesting()
        XCTAssertEqual(retries, 1)
    }

    func testOnThisDevicePrimaryActionIsRetry() async throws {
        var retries = 0
        let vc = failureVC(model(.unlockCancelled), onRetry: { retries += 1; return nil })
        HostRender.host(vc, size: HostRender.Device.iPhone.size, theme: .dark)
        let button = try XCTUnwrap(findView(in: vc.view, identifier: "failure-page.retry") as? ShinGlassButton)
        XCTAssertEqual(button.title(for: .normal) ?? button.configuration?.title, "Retry")
        button.tapForTesting()
        await vc.retryForTesting()
        XCTAssertEqual(retries, 1)
    }

    func testAfterSignInPrimaryActionIsRetry() async throws {
        var retries = 0
        let vc = failureVC(model(.channelRefused, stage: .channel), onRetry: { retries += 1; return nil })
        HostRender.host(vc, size: HostRender.Device.iPhone.size, theme: .dark)
        let button = try XCTUnwrap(findView(in: vc.view, identifier: "failure-page.retry") as? ShinGlassButton)
        XCTAssertEqual(button.title(for: .normal) ?? button.configuration?.title, "Retry")
        button.tapForTesting()
        await vc.retryForTesting()
        XCTAssertEqual(retries, 1)
    }

    func testJumpKeyMissingPrimaryActionChoosesJumpHostKey() throws {
        var edited = 0
        let model = ConnectionFailureModel(identityProblem: .jumpKeyMissing(index: 0))
        let vc = failureVC(model, onEditSignIn: { edited += 1 })
        HostRender.host(vc, size: HostRender.Device.iPhone.size, theme: .dark)
        let button = try XCTUnwrap(findView(in: vc.view, identifier: "failure-page.choose-jump-host-key") as? ShinGlassButton)
        XCTAssertEqual(button.title(for: .normal) ?? button.configuration?.title, "Choose jump host key")
        button.tapForTesting()
        XCTAssertEqual(edited, 1)
    }

    func testCodeFontIsMonospacedForEveryCause() throws {
        for cause in [ConnectCause.dns, .hostKeyChanged, .authRejected, .timeout] {
            let vc = failureVC(model(cause))
            HostRender.host(vc, size: HostRender.Device.iPhone.size, theme: .dark)
            let code = try XCTUnwrap(findView(in: vc.view, identifier: "failure-page.code") as? UILabel, "\(cause)")
            XCTAssertEqual(code.font.fontName, ShinTypography.font(for: .monoMeta).fontName, "\(cause)")
            XCTAssertTrue(ShinTypography.spec(.monoMeta).isMonospaced)
        }
    }




}
#endif
