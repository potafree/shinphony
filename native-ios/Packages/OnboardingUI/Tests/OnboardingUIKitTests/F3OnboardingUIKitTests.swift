#if canImport(UIKit)
import Foundation
import HostRender
import Inventory
import ShinDesign
import ShinModels
import ShinPairing
import UIKit
import XCTest
@testable import OnboardingUI

private struct F3FakePairingService: PairingServicing {
    let candidate: PairingCandidate
    func begin(_ invitation: SshPairInvitation) async throws -> PairingCandidate { candidate }
    func confirm(_ candidate: PairingCandidate, review: PairingReviewValues) async throws -> ConnectedComputer {
        ConnectedComputer(id: "saved-1", name: review.name, username: review.username, address: review.address, port: review.port)
    }
}

/// Wave F3a (#753): onboarding and pairing fixes from the feature-map audit (A7–A9).
@MainActor
final class F3OnboardingUIKitTests: XCTestCase {
    /// #906 PR 3: the pasted OpenSSH config is code, so it keeps the code keyboard bucket.
    func testOpenSshImportTextViewKeepsTheCodeBucket() {
        let vc = OpenSshImportViewController(theme: .appDark, existing: [], onImport: { _ in }, onCancel: {})
        vc.loadViewIfNeeded()
        XCTAssertEqual(vc.textView.textInputContextIdentifier, "net.potafree.shinphony.input.code")
        XCTAssertEqual(vc.textView.smartQuotesType, .no)
        XCTAssertEqual(vc.textView.autocorrectionType, .no)
    }

    private let now = Date(timeIntervalSince1970: 1_795_000_000)
    private let opaque = ShinGlassEnvironment(glassAvailable: false, reduceTransparency: false, increaseContrast: false)
    private let candidate = PairingCandidate(
        name: "Studio", username: "yuki", address: "studio.local", port: 22,
        pins: ["SHA256:0123456789abcdef0123456789abcdef0123456789abcdef0123456789abcdef"], sasCode: "749286")

    private func model(computers: Int, prefs: MemoryOnboardingPrefs = MemoryOnboardingPrefs()) -> OnboardingStartModel {
        let now = self.now
        let m = OnboardingStartModel(prefs: prefs, computers: computers, clock: { now }, commerce: { nil })
        m.moments.markLaunch(now.addingTimeInterval(-60))
        m.refresh()
        return m
    }

    private func find(_ id: String, in root: UIView) -> UIView? {
        var stack: [UIView] = [root]
        while let v = stack.popLast() {
            if v.accessibilityIdentifier == id { return v }
            stack.append(contentsOf: v.subviews)
        }
        return nil
    }

    private func flow(startAt: PairingFlowViewController.Start = .install,
                      onManualSSH: (() -> Void)? = nil) -> PairingFlowViewController {
        PairingFlowViewController(
            theme: .appDark, model: PairingFlowModel(), service: F3FakePairingService(candidate: candidate),
            onOpenSettings: { _ in }, onFinish: { _ in }, onManualSSH: onManualSSH, startAt: startAt)
    }

    // MARK: - A7④ / D3: a text link is `app-text` + 600 weight

    func testLinkTextActionIsSemibold() {
        let link = ShinTextAction(theme: .appLight, title: "Connect with SSH instead", link: true)
        let plain = ShinTextAction(theme: .appLight, title: "Not now")
        let weight = { (font: UIFont) -> CGFloat in
            let traits = font.fontDescriptor.object(forKey: .traits) as? [UIFontDescriptor.TraitKey: Any]
            return (traits?[.weight] as? CGFloat) ?? 0
        }
        XCTAssertEqual(weight(link.buttonFont()), UIFont.Weight.semibold.rawValue, accuracy: 0.01)
        XCTAssertLessThan(weight(plain.buttonFont()), UIFont.Weight.semibold.rawValue)
        XCTAssertEqual(link.buttonFont().pointSize, plain.buttonFont().pointSize, "same size, only the weight differs")
    }

    // MARK: - A8②③: the scan page

    func testScanPageHasNoBlankPreviewBlock() {
        let vc = PairingScanViewController(theme: .appDark, model: PairingFlowModel(), onResult: { _ in }, onOpenSettings: {})
        _ = HostRender.host(vc, size: HostRender.Device.iPhone.size, theme: .dark)
        XCTAssertNil(find("pairing.scan.preview", in: vc.view), "an empty 180 pt block sat between the title and the actions")
    }

    func testScannerTakesTheFirstCodeOnceWithoutATap() {
        var results: [String] = []
        let vc = PairingScanViewController(theme: .appDark, model: PairingFlowModel(), onResult: { results.append($0) }, onOpenSettings: {})
        _ = HostRender.host(vc, size: HostRender.Device.iPhone.size, theme: .dark)
        vc.scannerRecognised([])
        XCTAssertEqual(results, [])
        vc.scannerRecognised(["shinphony://ssh-pair#one", "shinphony://ssh-pair#two"])
        vc.scannerRecognised(["shinphony://ssh-pair#three"])
        XCTAssertEqual(results, ["shinphony://ssh-pair#one"], "the first recognised code is used once; later frames are ignored")
        vc.startScanning()
        vc.scannerRecognised(["shinphony://ssh-pair#four"])
        XCTAssertEqual(results.count, 2, "a new scan accepts a code again")
    }

    // MARK: - A7①: the inline start opens the sheet at scan / paste

    func testFlowCanStartAtScanOrPaste() {
        let scan = flow(startAt: .scan)
        XCTAssertEqual(scan.viewControllers.count, 2)
        XCTAssertTrue(scan.viewControllers.last is PairingScanViewController)
        XCTAssertEqual(scan.model.step, .scan)

        let paste = flow(startAt: .paste)
        XCTAssertEqual(paste.viewControllers.count, 2)
        XCTAssertTrue(paste.viewControllers.last is PairingPastePickViewController)
        XCTAssertEqual(paste.model.step, .pastePick)

        XCTAssertEqual(flow().viewControllers.count, 1, "the default still starts at the install command")
    }

    // MARK: - A8①: the manual SSH link leaves the flow

    func testManualSSHLinkCallsItsHandlerInsteadOfPastePage() throws {
        var manual = 0
        let pairing = flow(onManualSSH: { manual += 1 })
        _ = HostRender.host(pairing, size: HostRender.Device.iPhone.size, theme: .dark)
        let install = try XCTUnwrap(pairing.viewControllers.first as? PairingInstallViewController)
        install.manualSSHButton.tapForTesting()
        XCTAssertEqual(manual, 1)
        XCTAssertEqual(pairing.viewControllers.count, 1)
    }

    // MARK: - A8⑤: confirm is a grouped form and the fingerprint can be copied

    func testConfirmPageIsInsetGroupedAndCopiesTheFingerprint() throws {
        var copied: [String] = []
        let vc = PairingConfirmViewController(
            theme: .appLight, model: PairingFlowModel(), candidate: candidate, onConfirm: { _ in }, onSaveLater: {})
        vc.copyText = { copied.append($0) }
        _ = HostRender.host(vc, size: HostRender.Device.iPhone.size, theme: .light)
        XCTAssertEqual(vc.tableView.style, .insetGrouped)
        XCTAssertEqual(vc.tableView.backgroundColor, ShinTheme.appLight.groupedListBackground.uiColor)
        let row = try XCTUnwrap(find("pairing.confirm.fingerprintRow", in: vc.view) as? UITableViewCell)
        XCTAssertTrue(row.accessibilityTraits.contains(.button))
        let path = try XCTUnwrap(vc.tableView.indexPath(for: row))
        vc.tableView.delegate?.tableView?(vc.tableView, didSelectRowAt: path)
        XCTAssertEqual(copied, candidate.pins)
        XCTAssertEqual(vc.fingerprintStatusLabel.text, "Copied")
    }

    // MARK: - A9①: the connected sheet closes once

    func testConnectedSheetAnswersOnceAfterItIsGone() throws {
        var answers: [Bool] = []
        var dismissals: [() -> Void] = []
        let sheet = ConnectedSheetViewController(theme: .appDark, primary: .turnOnNotifications, liveActivities: false) {
            answers.append($0)
        }
        sheet.dismissSelf = { dismissals.append($0) }
        sheet.loadViewIfNeeded()
        try XCTUnwrap(sheet.buttons["notifications"]).tapForTesting()
        XCTAssertEqual(dismissals.count, 1, "the sheet dismisses itself")
        XCTAssertEqual(answers, [], "and answers only once it is gone, so the app does not dismiss a second time")
        try XCTUnwrap(sheet.buttons["later"]).tapForTesting()
        try XCTUnwrap(sheet.buttons["notifications"]).tapForTesting()
        XCTAssertEqual(dismissals.count, 1, "a second tap during the dismissal does nothing")
        dismissals.first?()
        XCTAssertEqual(answers, [true])
    }

    // MARK: - A9②: SSH config import

    func testSshImportIsAGroupedFormThatStartsEmpty() throws {
        let vc = OpenSshImportViewController(theme: .appLight, existing: [], onImport: { _ in }, onCancel: {})
        let nav = UINavigationController(rootViewController: vc)
        _ = HostRender.host(nav, size: HostRender.Device.iPhone.size, theme: .light)
        XCTAssertEqual(vc.tableView.style, .insetGrouped)
        XCTAssertEqual(vc.textView.text, "", "no made-up computers are pre-filled")
        XCTAssertEqual(vc.importButton?.isEnabled, false)
        XCTAssertFalse(vc.placeholderLabel.isHidden)
        XCTAssertTrue(vc.placeholderLabel.text?.contains("Host ") == true, "the example is a placeholder")
        XCTAssertNotNil(vc.textView.inputAccessoryView, "the multi-line field needs a keyboard Done bar")
        XCTAssertNotNil(find("sshImport.paste", in: vc.view))
        XCTAssertNotNil(find("sshImport.chooseFile", in: vc.view))
    }

    func testSshImportPasteAndFileFillTheField() throws {
        let vc = OpenSshImportViewController(theme: .appDark, existing: [], onImport: { _ in }, onCancel: {})
        let nav = UINavigationController(rootViewController: vc)
        _ = HostRender.host(nav, size: HostRender.Device.iPhone.size, theme: .dark)
        vc.clipboardText = { "Host mini\n  HostName mini.local\n  User yuki\n" }
        vc.pasteFromClipboard()
        XCTAssertTrue(vc.textView.text.contains("Host mini"))
        XCTAssertTrue(vc.placeholderLabel.isHidden)
        XCTAssertEqual(vc.plan.parsed, 1)
        XCTAssertEqual(vc.importButton?.isEnabled, true)

        vc.loadFile(contents: "Host a\n  HostName a.example\nHost b\n  HostName b.example\n")
        XCTAssertEqual(vc.plan.parsed, 2)

        vc.clipboardText = { nil }
        vc.pasteFromClipboard()
        XCTAssertEqual(vc.plan.parsed, 2, "an empty clipboard keeps what was there")
        XCTAssertEqual(vc.status.text, "The clipboard has no text")

        var picked = 0
        vc.onChooseFile = { picked += 1 }
        vc.chooseFile()
        XCTAssertEqual(picked, 1)
    }

    // MARK: - A7②: the start section reports its height so Home can keep the Next Step pill above its list

    func testCardsSectionReportsItsHeightAndTellsHomeWhenItChanges() throws {
        let prefs = MemoryOnboardingPrefs()
        let vc = OnboardingStartViewController(theme: .appDark, model: model(computers: 1, prefs: prefs), callbacks: .init())
        vc.glassEnvironment = opaque
        var changes = 0
        vc.onContentChanged = { changes += 1 }
        _ = HostRender.host(vc, size: CGSize(width: 393, height: 200), theme: .dark)
        XCTAssertNotNil(vc.nextStepPill)
        let height = vc.fittingHeight(width: 393)
        XCTAssertGreaterThanOrEqual(height, 44)
        XCTAssertLessThan(height, 140, "a compact pill, not a page")
        let before = changes
        vc.nextStepPill?.closeButton.tapForTesting()
        XCTAssertGreaterThan(changes, before)
        XCTAssertEqual(vc.fittingHeight(width: 393), 0, "nothing to show takes no room")

        let empty = OnboardingStartViewController(theme: .appDark, model: model(computers: 0), callbacks: .init())
        _ = HostRender.host(empty, size: HostRender.Device.iPhone.size, theme: .dark)
        XCTAssertEqual(empty.fittingHeight(width: 393), 0, "the hero is a full page, not a list accessory")
    }

    func testPillKeepsItsContentInsideAtAccessibilitySizes() throws {
        for category in [UIContentSizeCategory.large, .accessibilityExtraExtraExtraLarge] {
            let vc = OnboardingStartViewController(theme: .appDark, model: model(computers: 1), callbacks: .init())
            vc.glassEnvironment = opaque
            _ = HostRender.host(vc, size: CGSize(width: 393, height: 600), theme: .dark, contentSizeCategory: category)
            let pill = try XCTUnwrap(vc.nextStepPill)
            pill.layoutIfNeeded()
            XCTAssertEqual(pill.bounds.width, 393 - 2 * CGFloat(ShinSpacing.lg), accuracy: 1, "\(category.rawValue): fills the column")
            for part in [pill.progressRing, pill.progressLabel, pill.actionButton, pill.closeButton] as [UIView] {
                let frame = part.convert(part.bounds, to: pill)
                XCTAssertTrue(pill.bounds.insetBy(dx: -0.5, dy: -0.5).contains(frame),
                              "\(category.rawValue): \(part.accessibilityIdentifier ?? "") \(frame) leaves the pill \(pill.bounds)")
            }
            let close = pill.closeButton.convert(pill.closeButton.bounds, to: pill)
            XCTAssertGreaterThanOrEqual(close.width, 44)
            XCTAssertGreaterThanOrEqual(close.height, 44)
            if let image = pill.closeButton.imageView {
                let glyph = image.convert(image.bounds, to: pill.closeButton)
                XCTAssertEqual(glyph.midY, pill.closeButton.bounds.midY, accuracy: 1.5, "\(category.rawValue): the close glyph is centred")
            }
            let action = pill.actionButton.convert(pill.actionButton.bounds, to: pill)
            if category.isAccessibilityCategory {
                XCTAssertGreaterThanOrEqual(action.minY, close.maxY - 0.5, "the action has its own line at accessibility sizes")
            } else {
                XCTAssertEqual(action.midY, close.midY, accuracy: 1)
            }
        }
    }

    /// Home as the app wires it once a computer is saved (`placeOnboardingStart(asAccessory: true)`): the start
    /// section sits in the list's top accessory, sized by `fittingHeight`.
    func homeWithStartSlot(theme: ShinTheme) -> (home: F3StandInHomeList, start: OnboardingStartViewController) {
        let studio = MachineTreeInput(
            server: ServerProfile(id: "studio", name: "Studio", host: "studio.local", port: 22, username: "yuki"),
            connected: true, open: [OpenConversation(id: "o1", title: "api")],
            discovered: [RemoteSessionTarget(manager: .tmux, name: "api", sessionId: "$1"),
                         RemoteSessionTarget(manager: .tmux, name: "logs", sessionId: "$2")])
        let tree = ConversationTree.build([studio])
        // A stand-in for Home's list: OnboardingUI may not depend on HomeUI (package graph), so the slot is
        // rendered above a list that follows the same accessory contract (the accessory inside the scroll view
        // at y = -height, the content inset by that height). Home's own side of the contract is tested in
        // HomeUI (`F3HomeTopAccessoryUIKitTests`).
        let home = F3StandInHomeList(theme: theme, rows: tree.machines.map {
            ($0.server.name, "\(studio.open.count) tab · \($0.connected ? "Connected" : "Not connected")")
        })
        // The App's feed (`AppM4.updateOnboarding`): the same tree Home draws, and the open terminal pages.
        // Round 2's render left this out, so the pill said "1/4 · Connect" over a connected computer.
        let model = model(computers: 1)
        model.progress(
            connected: tree.machines.contains(where: \.connected), hasSession: !studio.open.isEmpty,
            notificationsReady: false)
        let start = OnboardingStartViewController(theme: theme, model: model, callbacks: .init())
        start.glassEnvironment = opaque
        start.isListAccessory = true
        home.addChild(start)
        start.didMove(toParent: home)
        home.setTopAccessory(start.view) { [weak start] width in start?.fittingHeight(width: width) ?? 0 }
        start.onContentChanged = { [weak home] in home?.view.setNeedsLayout() }
        return (home, start)
    }

    /// Review round 1 (A7②): the pill is above Home's first row, inside the list, and takes only its own height.
    func testNextStepPillSitsAboveTheHomeList() throws {
        for category in [UIContentSizeCategory.large, .accessibilityExtraExtraExtraLarge] {
            let (home, start) = homeWithStartSlot(theme: .appDark)
            HostRender.host(home, size: HostRender.Device.iPhone.size, theme: .dark, contentSizeCategory: category)
            HostRender.host(home, size: HostRender.Device.iPhone.size, theme: .dark, contentSizeCategory: category)
            let pill = try XCTUnwrap(start.nextStepPill)
            let pillFrame = pill.convert(pill.bounds, to: home.view)
            let firstRow = home.content.convert(home.content.bounds, to: home.view).minY
            let message = "\(category.rawValue) pill=\(pillFrame) firstRow=\(firstRow) slot=\(start.view.frame)"
            XCTAssertTrue(start.view.superview === home.scrollView, message)
            XCTAssertGreaterThanOrEqual(pillFrame.minY, 0, message)
            XCTAssertGreaterThanOrEqual(pillFrame.height, 44, message)
            XCTAssertLessThanOrEqual(pillFrame.maxY, firstRow, message)
            XCTAssertEqual(start.view.frame.height, pillFrame.height + 2 * CGFloat(ShinSpacing.lg), accuracy: 1,
                           "the slot is the pill and its margins, no empty band: " + message)
            XCTAssertEqual(start.view.frame.maxY, 0, accuracy: 0.5, "the slot ends where the list's content starts: " + message)
        }
    }

    /// Review round 2: the render showed "1/4 · Connect" over a Studio row that said "Connected". The pill
    /// counts what Home shows: with a connected computer and an open tab the server, connect and session steps
    /// are done, and the next one is notifications. The feed is the App's (`AppM4.updateOnboarding`).
    func testThePillCountsWhatHomeShows() throws {
        let (home, start) = homeWithStartSlot(theme: .appDark)
        HostRender.host(home, size: HostRender.Device.iPhone.size, theme: .dark)
        let pill = try XCTUnwrap(start.nextStepPill)
        XCTAssertEqual(pill.progressLabel.text, "3/4")
        XCTAssertEqual(pill.progressRing.done, 3)
        XCTAssertEqual(pill.actionButton.accessibilityHint, "Next step: Get task notifications")
        XCTAssertNotEqual(pill.actionButton.configuration?.title ?? pill.actionButton.title(for: .normal), "Connect")
    }

    // MARK: - Tier A renders

    func testF3aHostRenders() throws {
        guard let dir = HostRender.outputDirectory else { return }
        let saved = PairingPageSupport.glassEnvironment
        defer { PairingPageSupport.glassEnvironment = saved }
        PairingPageSupport.glassEnvironment = opaque
        let devices: [(String, CGSize)] = [("iphone", HostRender.Device.iPhone.size), ("ipad", CGSize(width: 704, height: 995))]
        let sizes: [(String, UIContentSizeCategory)] = [("default", .large), ("ax3", .accessibilityExtraExtraExtraLarge)]
        for render in HostRender.Theme.allCases {
            let theme: ShinTheme = render == .dark ? .appDark : .appLight
            let themeName = render == .dark ? "dark" : "light"
            for (device, size) in devices {
                for (sizeName, category) in sizes {
                    let pages: [(String, () -> UIViewController)] = [
                        ("scan", {
                            let f = PairingFlowViewController(
                                theme: theme, model: PairingFlowModel(), service: F3FakePairingService(candidate: self.candidate),
                                onOpenSettings: { _ in }, onFinish: { _ in }, startAt: .scan)
                            return f
                        }),
                        ("install", {
                            PairingFlowViewController(
                                theme: theme, model: PairingFlowModel(), service: F3FakePairingService(candidate: self.candidate),
                                onOpenSettings: { _ in }, onFinish: { _ in })
                        }),
                        ("confirm", {
                            UINavigationController(rootViewController: PairingConfirmViewController(
                                theme: theme, model: PairingFlowModel(), candidate: self.candidate,
                                onConfirm: { _ in }, onSaveLater: {}))
                        }),
                        ("ssh-import-empty", {
                            UINavigationController(rootViewController: OpenSshImportViewController(
                                theme: theme, existing: [], onImport: { _ in }, onCancel: {}))
                        }),
                        ("ssh-import-filled", {
                            UINavigationController(rootViewController: OpenSshImportViewController(
                                theme: theme, existing: [], text: OpenSshImport.sampleConfig, onImport: { _ in }, onCancel: {}))
                        }),
                        ("hero", {
                            let vc = OnboardingStartViewController(theme: theme, model: self.model(computers: 0), callbacks: .init())
                            vc.glassEnvironment = self.opaque
                            return vc
                        }),
                        ("pill-slot", { self.homeWithStartSlot(theme: theme).home }),
                        ("connected-sheet", {
                            ConnectedSheetViewController(theme: theme, primary: .turnOnNotifications, liveActivities: true) { _ in }
                        }),
                        ("connected-sheet-medium", {
                            // The sheet at its medium detent, over the dimmed page it is presented on.
                            let sheet = ConnectedSheetViewController(theme: theme, primary: .turnOnNotifications, liveActivities: true) { _ in }
                            return F3SheetScene(sheet: sheet, backdrop: theme.canvas.uiColor)
                        }),
                    ]
                    for (name, make) in pages {
                        let png = try HostRender.png(of: make(), size: size, theme: render, contentSizeCategory: category)
                        _ = try HostRender.write(png, name: "f3-\(name)-\(device)-\(themeName)-\(sizeName)", to: dir)
                    }
                }
            }
        }
    }
}
#endif

#if canImport(UIKit)
/// A sheet at its medium detent over a dimmed page, so the render shows what the first presentation looks like.
@MainActor
final class F3SheetScene: UIViewController {
    private let sheet: UIViewController
    private let backdrop: UIColor

    init(sheet: UIViewController, backdrop: UIColor) {
        self.sheet = sheet
        self.backdrop = backdrop
        super.init(nibName: nil, bundle: nil)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("not used") }

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = backdrop
        let dim = UIView(frame: view.bounds)
        dim.backgroundColor = UIColor.black.withAlphaComponent(0.28)
        dim.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        view.addSubview(dim)
        addChild(sheet)
        sheet.view.layer.cornerRadius = CGFloat(ShinRadius.sheet)
        sheet.view.layer.maskedCorners = [.layerMinXMinYCorner, .layerMaxXMinYCorner]
        sheet.view.layer.masksToBounds = true
        view.addSubview(sheet.view)
        sheet.didMove(toParent: self)
    }

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        let height = (view.bounds.height / 2).rounded()
        sheet.view.frame = CGRect(x: 0, y: view.bounds.height - height, width: view.bounds.width, height: height)
    }
}
#endif

#if canImport(UIKit)
/// A list with Home's top-accessory contract, for rendering the Next Step slot without HomeUI: the accessory is
/// a subview of the scroll view at y = -height and the content is inset by that height.
@MainActor
final class F3StandInHomeList: UIViewController {
    let scrollView = UIScrollView()
    let content = UIStackView()
    private let theme: ShinTheme
    private let rows: [(title: String, detail: String)]
    private var accessory: UIView?
    private var accessoryHeight: ((CGFloat) -> CGFloat)?

    init(theme: ShinTheme, rows: [(String, String)]) {
        self.theme = theme
        self.rows = rows.map { (title: $0.0, detail: $0.1) }
        super.init(nibName: nil, bundle: nil)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = theme.groupedListBackground.uiColor
        scrollView.frame = view.bounds
        scrollView.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        scrollView.contentInsetAdjustmentBehavior = .never
        view.addSubview(scrollView)
        content.axis = .vertical
        content.spacing = 8
        content.translatesAutoresizingMaskIntoConstraints = false
        scrollView.addSubview(content)
        let pad = CGFloat(ShinSpacing.lg)
        NSLayoutConstraint.activate([
            content.topAnchor.constraint(equalTo: scrollView.contentLayoutGuide.topAnchor),
            content.bottomAnchor.constraint(equalTo: scrollView.contentLayoutGuide.bottomAnchor),
            content.leadingAnchor.constraint(equalTo: scrollView.frameLayoutGuide.leadingAnchor, constant: pad),
            content.trailingAnchor.constraint(equalTo: scrollView.frameLayoutGuide.trailingAnchor, constant: -pad),
        ])
        content.addArrangedSubview(label("Computers", role: .headline, color: theme.text))
        let card = UIStackView()
        card.axis = .vertical
        card.spacing = 2
        card.isLayoutMarginsRelativeArrangement = true
        card.layoutMargins = UIEdgeInsets(top: 12, left: pad, bottom: 12, right: pad)
        let surface = UIView()
        surface.backgroundColor = theme.raised.uiColor
        surface.layer.cornerRadius = ShinRadius.cardContinuous
        surface.layer.cornerCurve = .continuous
        surface.translatesAutoresizingMaskIntoConstraints = false
        card.insertSubview(surface, at: 0)
        NSLayoutConstraint.activate([
            surface.topAnchor.constraint(equalTo: card.topAnchor), surface.bottomAnchor.constraint(equalTo: card.bottomAnchor),
            surface.leadingAnchor.constraint(equalTo: card.leadingAnchor), surface.trailingAnchor.constraint(equalTo: card.trailingAnchor),
        ])
        for row in rows {
            card.addArrangedSubview(label(row.title, role: .headline, color: theme.text))
            card.addArrangedSubview(label(row.detail, role: .secondary, color: theme.textSecondary))
        }
        content.addArrangedSubview(card)
    }

    private func label(_ text: String, role: ShinTextRole, color: ShinColor) -> UILabel {
        let label = UILabel()
        label.text = text
        label.numberOfLines = 0
        label.textColor = color.uiColor
        label.font = ShinTypography.font(for: role, category: traitCollection.preferredContentSizeCategory)
        return label
    }

    func setTopAccessory(_ accessory: UIView, height: @escaping (CGFloat) -> CGFloat) {
        self.accessory = accessory
        accessoryHeight = height
        loadViewIfNeeded()
        accessory.translatesAutoresizingMaskIntoConstraints = true
        accessory.autoresizingMask = []
        scrollView.addSubview(accessory)
        view.setNeedsLayout()
    }

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        guard let accessory else { return }
        let width = scrollView.bounds.width
        let height = max(0, ceil(accessoryHeight?(width) ?? 0))
        let frame = CGRect(x: 0, y: -height, width: width, height: height)
        if accessory.frame != frame { accessory.frame = frame }
        if scrollView.contentInset.top != height {
            scrollView.contentInset.top = height
            scrollView.contentOffset.y = -height
        }
    }
}
#endif
