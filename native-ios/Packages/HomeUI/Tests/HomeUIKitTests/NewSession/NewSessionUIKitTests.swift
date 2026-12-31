import Foundation
#if canImport(UIKit)
import HostRender
import Sessions
import ShinDesign
import ShinModels
import UIKit
import XCTest
@testable import HomeUI

final class FakeNewSessionCreator: NewSessionCreating, @unchecked Sendable {
    var requests: [NewSessionRequest] = []
    var errorToThrow: Error?
    var result = "created-ref"
    var delayNanoseconds: UInt64 = 0

    func create(_ request: NewSessionRequest) async throws -> String {
        requests.append(request)
        if delayNanoseconds > 0 { try? await Task.sleep(nanoseconds: delayNanoseconds) }
        if let errorToThrow { throw errorToThrow }
        return result
    }
}

@MainActor
final class NewSessionUIKitTests: XCTestCase {
    private func probe(
        kinds: Set<NewSessionKind> = [.herdr, .rex, .tmux],
        spaces: [HerdrSpace] = [HerdrSpace(id: "sp1", name: "proj", live: 1)],
        tmuxSessions: [String] = ["main", "work"]
    ) -> NewSessionProbe {
        NewSessionProbe(supportedKinds: kinds, herdrSpaces: spaces, tmuxSessions: tmuxSessions)
    }

    private func makePanel(
        theme: ShinTheme = .shinphonyDark,
        probe: NewSessionProbe? = nil,
        creator: FakeNewSessionCreator = FakeNewSessionCreator(),
        presenter: NewSessionFolderPickerPresenter? = nil,
        onCreated: ((String) -> Void)? = nil
    ) -> (NewSessionViewController, FakeNewSessionCreator) {
        let model = NewSessionModel(probe: probe ?? self.probe(), operationId: "0123456789abcdef0123456789abcdef", nowMillis: { 1_763_250_000_000 })
        let vc = NewSessionViewController(
            theme: theme,
            model: model,
            creator: creator,
            onCreated: onCreated,
            presentFolderPicker: presenter
        )
        _ = HostRender.host(vc, size: CGSize(width: 393, height: 852), theme: theme.isDark ? .dark : .light)
        return (vc, creator)
    }

    /// R3b: the kinds are "Run with" rows with checkmarks (was a segmented control).
    func testKindRowsOfferOnlySupportedKinds() {
        let (vc, _) = makePanel(probe: probe(kinds: [.rex, .tmux]))
        XCTAssertEqual(vc.model.kind, .rex)
        XCTAssertEqual(vc.kindRowTitles, ["Rex", "tmux"])
    }

    func testCreateHerdrCallsCreatorAndOnCreated() async {
        var created: [String] = []
        let (vc, creator) = makePanel(onCreated: { created.append($0) })
        vc.nameField.textField.text = "shell-9"
        await vc.createFromUI()
        XCTAssertEqual(creator.requests.count, 1)
        XCTAssertEqual(creator.requests.first?.kind, .herdr)
        XCTAssertEqual(created, ["created-ref"])
        XCTAssertNil(vc.failureText)
        XCTAssertTrue(vc.failureLabel.isHidden)
    }

    func testCreateRexBuildsRexRequest() async {
        let (vc, creator) = makePanel()
        vc.selectKindForTesting(.rex)
        vc.nameField.textField.text = "rex-one"
        await vc.createFromUI()
        XCTAssertEqual(creator.requests.first?.rex?.name, "rex-one")
        XCTAssertEqual(creator.requests.first?.operationId, "0123456789abcdef0123456789abcdef")
    }

    func testCreateTmuxWindowBuildsTmuxRequest() async {
        let (vc, creator) = makePanel()
        vc.selectKindForTesting(.tmux)
        vc.selectTmuxModeForTesting(.newWindow)
        vc.nameField.textField.text = "win-1"
        await vc.createFromUI()
        XCTAssertEqual(creator.requests.first?.tmuxWindow, true)
        XCTAssertEqual(creator.requests.first?.tmuxSession, "main")
    }

    func testRetryAfterHerdrFailureShowsInlineMessageAndSameOperationId() async {
        let creator = FakeNewSessionCreator()
        creator.errorToThrow = RemoteProviderException(failure: RemoteProviderFailure(.unavailable, "herdr-core reported \"registry writer stopped\"."))
        let (vc, _) = makePanel(creator: creator)
        await vc.createFromUI()
        XCTAssertEqual(vc.failureText, "herdr-core reported \"registry writer stopped\".")
        XCTAssertFalse(vc.failureLabel.isHidden)
        XCTAssertFalse(vc.retryButton.isHidden)
        XCTAssertEqual(vc.failureLabel.text, vc.failureText)
        creator.errorToThrow = nil
        await vc.retryFromUI()
        XCTAssertEqual(creator.requests.count, 2)
        XCTAssertEqual(creator.requests[0].operationId, creator.requests[1].operationId)
        XCTAssertNil(vc.failureText)
    }

    func testRexTypedFailureShowsInlineWithRetry() async {
        let creator = FakeNewSessionCreator()
        creator.errorToThrow = RexFailure("server_stopped")
        let (vc, _) = makePanel(creator: creator)
        vc.selectKindForTesting(.rex)
        await vc.createFromUI()
        XCTAssertEqual(vc.failureText, "The Rex server is stopped or inaccessible. Start it on the server, then refresh.")
        XCTAssertFalse(vc.retryButton.isHidden)
        XCTAssertFalse(vc.failureLabel.isHidden)
    }

    func testTmuxTypedFailureShowsInlineWithRetry() async {
        let creator = FakeNewSessionCreator()
        creator.errorToThrow = TmuxProviderError.invalidName
        let (vc, _) = makePanel(creator: creator)
        vc.selectKindForTesting(.tmux)
        vc.nameField.textField.text = "not valid!"
        await vc.createFromUI()
        XCTAssertEqual(vc.failureText, "That name cannot be used for a tmux session. Use letters, numbers, dash or underscore.")
        XCTAssertFalse(vc.retryButton.isHidden)
        XCTAssertFalse(vc.failureLabel.isHidden)
    }

    func testEmptyNameSendsGeneratedDefault() async {
        let (vc, creator) = makePanel()
        vc.selectKindForTesting(.rex)
        vc.nameField.textField.text = "   "
        await vc.createFromUI()
        XCTAssertEqual(creator.requests.first?.name, "shell-" + String(1_763_250_000_000, radix: 36))
    }

    func testFolderRowOpensPickerAndShowsCanonicalResult() {
        var presentedStart: String?
        var storedCompletion: ((String?) -> Void)?
        let presenter: NewSessionFolderPickerPresenter = { _, start, completion in
            presentedStart = start
            storedCompletion = completion
        }
        let (vc, _) = makePanel(presenter: presenter)
        XCTAssertEqual(vc.folderValueText, "~")
        vc.openFolderPicker()
        XCTAssertEqual(presentedStart, "~")
        storedCompletion?("/home/user/proj")
        XCTAssertEqual(vc.model.folder, "/home/user/proj")
        XCTAssertEqual(vc.folderValueText, "/home/user/proj")
        storedCompletion?(nil)
        XCTAssertEqual(vc.folderValueText, "/home/user/proj")
    }

    func testReturnInNameFieldCreates() async {
        var created: [String] = []
        let (vc, creator) = makePanel(onCreated: { created.append($0) })
        vc.nameField.textField.text = "via-return"
        let handled = vc.textFieldShouldReturn(vc.nameField.textField)
        XCTAssertTrue(handled)
        for _ in 0..<100 where created.isEmpty {
            try? await Task.sleep(nanoseconds: 10_000_000)
        }
        XCTAssertEqual(creator.requests.first?.name, "via-return")
        XCTAssertEqual(created, ["created-ref"])
    }

    func testKeyboardUpSwitchesDetentToLargeAndBack() {
        let (vc, _) = makePanel()
        XCTAssertEqual(vc.keyboardVisible, false)
        XCTAssertEqual(vc.preferredDetentIdentifier, .medium)
        vc.applyKeyboardVisible(true)
        XCTAssertTrue(vc.keyboardVisible)
        XCTAssertEqual(vc.preferredDetentIdentifier, .large)
        vc.applyKeyboardVisible(false)
        XCTAssertEqual(vc.preferredDetentIdentifier, .medium)
    }

    func testSheetConfigurationOffersMediumAndLargeDetents() {
        let (vc, _) = makePanel()
        vc.configureSheetPresentation()
        XCTAssertEqual(vc.configuredDetents, [.medium(), .large()])
    }

    func testKeyboardUpCancelAndDismissKeyboardRemainAvailable() {
        let (vc, _) = makePanel()
        vc.applyKeyboardVisible(true)
        XCTAssertNotNil(vc.navigationItem.leftBarButtonItem)
        XCTAssertEqual(vc.navigationItem.leftBarButtonItem?.title, "Cancel")
        XCTAssertNil(vc.navigationItem.rightBarButtonItem, "R3b: one primary, Start, below the form")
        XCTAssertFalse(vc.startButton.isHidden)
        XCTAssertEqual(vc.tableView.keyboardDismissMode, .interactive)
        let toolbar = try! XCTUnwrap(vc.nameField.textField.inputAccessoryView as? UIToolbar)
        let done = toolbar.items?.first { $0.title == "Done" }
        XCTAssertNotNil(done)
        XCTAssertEqual(done?.accessibilityIdentifier, "newSession.keyboardDone")
        vc.nameField.textField.becomeFirstResponder()
        vc.dismissKeyboard()
        XCTAssertFalse(vc.nameField.textField.isFirstResponder)
    }

    func testFormIsInsetGroupedListWithSectionsAndRaisedCells() {
        for theme in [ShinTheme.shinphonyDark, ShinTheme.solarizedLight] {
            let (vc, _) = makePanel(theme: theme)
            XCTAssertEqual(vc.tableView.style, .insetGrouped)
            XCTAssertEqual(vc.tableView.backgroundColor, theme.canvas.uiColor)
            XCTAssertEqual(vc.view.backgroundColor, theme.canvas.uiColor)
            // R3b: fields (name, folder, space), then Run with (herdr, Rex, tmux).
            XCTAssertEqual(vc.tableView.numberOfSections, 2)
            XCTAssertEqual(vc.tableView.numberOfRows(inSection: 0), 3)
            XCTAssertEqual(vc.tableView.numberOfRows(inSection: 1), 3)
            let nameCell = vc.tableView.dataSource?.tableView(vc.tableView, cellForRowAt: IndexPath(row: 0, section: 0))
            XCTAssertEqual(nameCell?.backgroundColor, theme.raised.uiColor)
            XCTAssertEqual(vc.nameField.textField.backgroundColor, theme.raised.uiColor)
        }
    }

    func testRetryIsAccentTextButtonCellNotTintedBlock() async {
        let creator = FakeNewSessionCreator()
        creator.errorToThrow = RexFailure("server_stopped")
        let (vc, _) = makePanel(creator: creator)
        vc.selectKindForTesting(.rex)
        await vc.createFromUI()
        XCTAssertEqual(vc.tableView.numberOfSections, 3)
        XCTAssertEqual(vc.tableView.numberOfRows(inSection: 2), 2)
        XCTAssertEqual(vc.retryButton.titleLabel?.text, "Retry")
        XCTAssertEqual(vc.retryButton.titleColor(for: .normal), vc.theme.accent.uiColor)
        XCTAssertTrue(vc.retryButton.backgroundColor == nil || vc.retryButton.backgroundColor == .clear)
    }

    func testCreatingShowsProgressInPlaceAndDisablesCreate() async {
        let creator = FakeNewSessionCreator()
        creator.result = "later-ref"
        creator.delayNanoseconds = 300_000_000
        let (vc, _) = makePanel(creator: creator)
        let task = Task { await vc.createFromUI() }
        try? await Task.sleep(nanoseconds: 50_000_000)
        XCTAssertTrue(vc.isCreating)
        XCTAssertFalse(vc.progressIndicator.isHidden)
        await task.value
        XCTAssertFalse(vc.isCreating)
        XCTAssertTrue(vc.progressIndicator.isHidden)
    }

    func testThemeTokensCanvasInDarkAndLight() {
        for theme in [ShinTheme.shinphonyDark, ShinTheme.solarizedLight] {
            let (vc, _) = makePanel(theme: theme)
            XCTAssertEqual(vc.view.backgroundColor, theme.canvas.uiColor)
            XCTAssertEqual(vc.nameField.componentTheme.canvas, theme.canvas)
        }
    }

    func testCapsuleChevronStaysVisibleWith200CharTitle() {
        let capsule = NeedsYouCapsuleView(theme: .shinphonyDark)
        capsule.accessibilityIdentifier = "needsYou.capsule"
        let longTitle = String(repeating: "a very long session title ", count: 8)
        XCTAssertGreaterThan(longTitle.count, 200)
        capsule.apply(NeedsYouCapsulePresentation(
            markText: "C",
            headlineText: "Claude needs you · \(longTitle)",
            messageText: "Which branch should I merge into?",
            accessibilityLabel: "Claude needs you",
            accessibilityHint: "Opens the session",
            opensList: false,
            sessionId: "c_long",
            identityKey: "long"
        ))
        capsule.frame = CGRect(x: 0, y: 0, width: 360, height: 56)
        capsule.layoutIfNeeded()
        let chevron = findView(identifier: "needsYou.chevron", in: capsule)
        let image = chevron as? UIImageView
        XCTAssertNotNil(image)
        XCTAssertGreaterThan(image?.frame.width ?? 0, 0)
        XCTAssertLessThanOrEqual(image?.frame.maxX ?? .greatestFiniteMagnitude, capsule.bounds.width + 0.5)
        XCTAssertFalse(image?.isHidden ?? true)
    }

    func testPerfOpeningPanelFirstLayoutWithin16ms() throws {
        try perfBudgetGate()
        var best = Double.greatestFiniteMagnitude
        for _ in 0..<5 {
            let model = NewSessionModel(probe: probe(), operationId: "0123456789abcdef0123456789abcdef")
            let vc = NewSessionViewController(theme: .shinphonyDark, model: model, creator: FakeNewSessionCreator())
            let start = Date()
            _ = HostRender.host(vc, size: CGSize(width: 393, height: 852), theme: .dark)
            best = min(best, Date().timeIntervalSince(start) * 1000)
        }
        print(String(format: "PERF_BUDGET name=new-session-open-first-layout best_ms=%.3f budget_ms=16", best))
        XCTAssertLessThanOrEqual(best, 16)
    }

    private func findView(identifier: String, in view: UIView) -> UIView? {
        if view.accessibilityIdentifier == identifier { return view }
        for subview in view.subviews {
            if let found = findView(identifier: identifier, in: subview) { return found }
        }
        return nil
    }
}

private func perfBudgetGate() throws {
    let env = ProcessInfo.processInfo.environment
    #if os(macOS) || targetEnvironment(macCatalyst)
    try XCTSkipUnless(env["SHINPHONY_PERF_BUDGET"] == "1" || env["TEST_RUNNER_SHINPHONY_PERF_BUDGET"] == "1", "perf budget gated")
    #endif
}
#endif
