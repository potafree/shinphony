#if canImport(UIKit)
import Foundation
import HostRender
import ShinDesign
import ShinModels
import ShinPairing
import UIKit
import XCTest
@testable import OnboardingUI

private struct R2bFakePairingService: PairingServicing {
    let candidate: PairingCandidate
    func begin(_ invitation: SshPairInvitation) async throws -> PairingCandidate { candidate }
    func confirm(_ candidate: PairingCandidate, review: PairingReviewValues) async throws -> ConnectedComputer {
        ConnectedComputer(id: "saved-1", name: review.name, username: review.username, address: review.address, port: review.port)
    }
}

/// Wave R2b (D5) tests: Welcome Hero, 2-step pairing sheet, inline regular-width start,
/// Next Step pill, and round-2 review fixes.
@MainActor
final class OnboardingR2bUIKitTests: XCTestCase {
    private let now = Date(timeIntervalSince1970: 1_795_000_000)
    private let opaqueFallback = ShinGlassEnvironment(glassAvailable: false, reduceTransparency: false, increaseContrast: false)
    private let candidate = PairingCandidate(
        name: "Studio", username: "yuki", address: "studio.local", port: 22,
        pins: ["SHA256:0123456789abcdef0123456789abcdef0123456789abcdef0123456789abcdef"], sasCode: "749286")

    private func model(computers: Int, prefs: MemoryOnboardingPrefs = MemoryOnboardingPrefs(),
                       store: TrialCommerceState? = nil) -> OnboardingStartModel {
        let now = self.now
        let m = OnboardingStartModel(prefs: prefs, computers: computers, clock: { now }, commerce: { store })
        m.moments.markLaunch(now.addingTimeInterval(-60))
        m.refresh()
        return m
    }

    private func shinTheme(_ render: HostRender.Theme) -> ShinTheme {
        render == .dark ? .appDark : .appLight
    }

    private func find<T: UIView>(_ id: String, in root: UIView, as _: T.Type = UIView.self) -> T? {
        var stack: [UIView] = [root]
        while let v = stack.popLast() {
            if v.accessibilityIdentifier == id, let match = v as? T { return match }
            stack.append(contentsOf: v.subviews)
        }
        return nil
    }

    private func allViews(in root: UIView) -> [UIView] {
        var out: [UIView] = []
        var stack: [UIView] = [root]
        while let v = stack.popLast() {
            out.append(v)
            stack.append(contentsOf: v.subviews)
        }
        return out
    }

    private func labels(in root: UIView) -> [UILabel] {
        allViews(in: root).compactMap { $0 as? UILabel }.filter { !$0.isHidden && ($0.text ?? "").isEmpty == false }
    }

    // MARK: - Empty Home Welcome Hero (D5 item 1)

    func testEmptyHomeShowsWelcomeHeroTitleOnePrimaryTwoLinksAndNoGettingStartedList() throws {
        var paired = 0, ssh = 0
        var docs: [URL] = []
        let vc = OnboardingStartViewController(
            theme: .appDark, model: model(computers: 0),
            callbacks: .init(onAddComputer: { paired += 1 }, onOpenDocs: { docs.append($0) },
                             onConnectSSH: { ssh += 1 }))
        vc.glassEnvironment = opaqueFallback
        _ = HostRender.host(vc, size: HostRender.Device.iPhone.size, theme: .dark)

        let hero = try XCTUnwrap(find("home.hero", in: vc.view))
        let symbol = try XCTUnwrap(find("home.hero.symbol", in: hero))
        XCTAssertEqual(symbol.bounds.width, 96, accuracy: 0.5, "hero symbol ~96 pt at Large")
        let title = try XCTUnwrap(find("home.hero.title", in: hero, as: UILabel.self))
        XCTAssertEqual(title.text, "Every computer, in your pocket")
        XCTAssertEqual(title.font.pointSize, ShinTypography.font(for: .title1, category: .large).pointSize, accuracy: 0.5)
        let body = try XCTUnwrap(find("home.hero.body", in: hero, as: UILabel.self))
        XCTAssertFalse((body.text ?? "").isEmpty)
        XCTAssertEqual(body.font.pointSize, ShinTypography.font(for: .callout, category: .large).pointSize, accuracy: 0.5)

        let pair = try XCTUnwrap(find("home.hero.pair", in: hero, as: ShinGlassButton.self))
        XCTAssertTrue(pair.prominent)
        XCTAssertEqual(pair.configuration?.title, "Pair a Computer")
        XCTAssertEqual(pair.bounds.width, hero.bounds.width, accuracy: 1, "full-width primary")

        let sshLink = try XCTUnwrap(find("home.hero.ssh", in: hero, as: ShinTextAction.self))
        let docsLink = try XCTUnwrap(find("home.hero.howItWorks", in: hero, as: ShinTextAction.self))
        XCTAssertEqual(sshLink.configuration?.title, "Connect with SSH instead")
        XCTAssertEqual(docsLink.configuration?.title, "How it works")
        XCTAssertTrue(sshLink.accessibilityTraits.contains(.link))
        XCTAssertTrue(docsLink.accessibilityTraits.contains(.link))

        let primaries = allViews(in: hero).compactMap { $0 as? ShinGlassButton }.filter(\.prominent)
        XCTAssertEqual(primaries.count, 1, "exactly one primary button")
        XCTAssertEqual(allViews(in: hero).compactMap { $0 as? ShinTextAction }.count, 2, "two quiet links")
        XCTAssertNil(find("home.inline", in: vc.view), "compact width keeps the single-column hero")
        XCTAssertFalse(allViews(in: vc.view).contains { ($0.accessibilityIdentifier ?? "").contains("gettingStarted") },
                       "no 5-bullet Getting started list on empty Home")

        pair.tapForTesting()
        sshLink.tapForTesting()
        docsLink.tapForTesting()
        XCTAssertEqual(paired, 1)
        XCTAssertEqual(ssh, 1)
        XCTAssertEqual(docs.map(\.absoluteString), ["https://shinphony.app/docs/install-hook/"])
    }

    func testEmptyHomeOnIPadUsesTwoCenteredColumnsWithInlinePairing() throws {
        let previous = UIPasteboard.general.string
        defer { UIPasteboard.general.string = previous }
        for size in [CGSize(width: 1366, height: 1024), CGSize(width: 834, height: 1194)] {
            var scan = 0, paste = 0
            let vc = OnboardingStartViewController(
                theme: .appLight, model: model(computers: 0),
                callbacks: .init(onScanCode: { scan += 1 }, onPasteLink: { paste += 1 }))
            vc.glassEnvironment = opaqueFallback
            _ = HostRender.host(vc, size: size, theme: .light)
            let hero = try XCTUnwrap(find("home.hero", in: vc.view))
            let inline = try XCTUnwrap(find("home.inline", in: vc.view))
            let hf = hero.convert(hero.bounds, to: vc.view)
            let inf = inline.convert(inline.bounds, to: vc.view)
            XCTAssertLessThanOrEqual(hf.width, 640 + 0.5, "hero column keeps readable width on iPad")
            XCTAssertLessThan(hf.maxX, inf.minX, "hero left, pairing cards right")
            XCTAssertEqual(hf.midY, inf.midY, accuracy: 3, "both columns share a vertical center")
            XCTAssertEqual(hf.midY, size.height / 2, accuracy: 4, "columns vertically centred in the available area")
            XCTAssertEqual((hf.minX + inf.maxX) / 2, size.width / 2, accuracy: 3, "content group centred horizontally")
            XCTAssertLessThanOrEqual(inf.maxX - hf.minX, 1100 + 0.5, "max content width 1100")

            XCTAssertNotNil(find("home.inline.step1", in: inline))
            let platform = try XCTUnwrap(find("home.inline.step1.platform", in: inline, as: UISegmentedControl.self))
            XCTAssertEqual(platform.numberOfSegments, 2)
            let command = try XCTUnwrap(find("home.inline.step1.command", in: inline, as: UILabel.self))
            XCTAssertEqual(command.numberOfLines, 1, "one-line command")
            let copy = try XCTUnwrap(find("home.inline.step1.copy", in: inline, as: ShinIconButton.self))
            copy.tapForTesting()
            XCTAssertEqual(UIPasteboard.general.string, PairingFlowModel.posixInstallCommand)
            XCTAssertEqual(find("home.inline.step1.copied", in: inline, as: UILabel.self)?.isHidden, false)
            platform.selectedSegmentIndex = 1
            platform.sendActions(for: .valueChanged)
            XCTAssertTrue(command.text?.contains("pair.ps1") == true)

            XCTAssertNotNil(find("home.inline.step2", in: inline))
            let scanButton = try XCTUnwrap(find("home.inline.scan", in: inline, as: ShinGlassButton.self))
            let pasteButton = try XCTUnwrap(find("home.inline.paste", in: inline, as: ShinGlassButton.self))
            XCTAssertEqual(scanButton.configuration?.title, "Scan code")
            XCTAssertEqual(pasteButton.configuration?.title, "Paste link")
            XCTAssertFalse(scanButton.prominent, "hero keeps the screen's one primary button")
            XCTAssertFalse(pasteButton.prominent)
            scanButton.tapForTesting()
            pasteButton.tapForTesting()
            XCTAssertEqual(scan, 1)
            XCTAssertEqual(paste, 1)
        }
    }

    func testEmptyHomeUsesInlinePairingOnlyAtWidth700OrMore() throws {
        let narrow = OnboardingStartViewController(theme: .appDark, model: model(computers: 0), callbacks: .init())
        narrow.glassEnvironment = opaqueFallback
        _ = HostRender.host(narrow, size: CGSize(width: 699, height: 1000), theme: .dark)
        XCTAssertNil(find("home.inline", in: narrow.view))

        let wide = OnboardingStartViewController(theme: .appDark, model: model(computers: 0), callbacks: .init())
        wide.glassEnvironment = opaqueFallback
        _ = HostRender.host(wide, size: CGSize(width: 700, height: 1000), theme: .dark)
        XCTAssertNotNil(find("home.inline", in: wide.view))
    }

    func testEmptyHomeOnIPadAX3ScrollsWithoutClipping() throws {
        for size in [CGSize(width: 1366, height: 1024), CGSize(width: 834, height: 1194)] {
            let vc = OnboardingStartViewController(theme: .appDark, model: model(computers: 0), callbacks: .init())
            vc.glassEnvironment = opaqueFallback
            _ = HostRender.host(vc, size: size, theme: .dark,
                                contentSizeCategory: .accessibilityExtraExtraExtraLarge)
            XCTAssertFalse(vc.view.hasAmbiguousLayout)
            let scroll = try XCTUnwrap(find("home.start.scroll", in: vc.view, as: UIScrollView.self))
            XCTAssertGreaterThan(scroll.contentSize.height, scroll.bounds.height + 1, "iPad AX3 content scrolls")
            for (id, g) in HostRender.geometry(of: vc.view)
                where g.frame.width > 0 && id != "home.inline.step1.command" && id != "home.inline.step1.copied" {
                XCTAssertLessThanOrEqual(g.frame.maxX, size.width + 0.5, id)
                XCTAssertGreaterThanOrEqual(g.frame.minX, -0.5, id)
            }
        }
    }

    func testEmptyHomeOnIPadAX3FallsBackToSingleColumn() throws {
        for size in [CGSize(width: 1366, height: 1024), CGSize(width: 834, height: 1194)] {
            let vc = OnboardingStartViewController(theme: .appDark, model: model(computers: 0), callbacks: .init())
            vc.glassEnvironment = opaqueFallback
            _ = HostRender.host(vc, size: size, theme: .dark,
                                contentSizeCategory: .accessibilityExtraExtraExtraLarge)
            let hero = try XCTUnwrap(find("home.hero", in: vc.view))
            let inline = try XCTUnwrap(find("home.inline", in: vc.view))
            let hf = hero.convert(hero.bounds, to: vc.view)
            let inf = inline.convert(inline.bounds, to: vc.view)
            XCTAssertLessThanOrEqual(hf.maxY, inf.minY + 0.5, "hero then inline cards, one column")
            XCTAssertEqual(hf.midX, inf.midX, accuracy: 1, "single centred column")
            XCTAssertLessThanOrEqual(hf.width, 640 + 0.5)
            let step1 = try XCTUnwrap(find("home.inline.step1", in: vc.view))
            let step2 = try XCTUnwrap(find("home.inline.step2", in: vc.view))
            XCTAssertLessThanOrEqual(step1.convert(step1.bounds, to: vc.view).maxY,
                                     step2.convert(step2.bounds, to: vc.view).minY + 0.5,
                                     "Step 1 above Step 2")
            let scroll = try XCTUnwrap(find("home.start.scroll", in: vc.view, as: UIScrollView.self))
            XCTAssertGreaterThan(scroll.contentSize.height, scroll.bounds.height + 1, "single column scrolls")
        }
    }

    func testSegmentedControlTitlesScaleWithDynamicTypeInPairSheetAndInlineCard() throws {
        func font(_ control: UISegmentedControl) -> UIFont? {
            control.titleTextAttributes(for: .normal)?[.font] as? UIFont
        }
        let largeSheet = PairingInstallViewController(theme: .appDark, model: PairingFlowModel(), onNext: {})
        _ = HostRender.host(largeSheet, size: HostRender.Device.iPhone.size, theme: .dark)
        let largeSheetFont = try XCTUnwrap(font(largeSheet.platformSegmented))
        let axSheet = PairingInstallViewController(theme: .appDark, model: PairingFlowModel(), onNext: {})
        _ = HostRender.host(axSheet, size: HostRender.Device.iPhone.size, theme: .dark,
                            contentSizeCategory: .accessibilityExtraExtraExtraLarge)
        let axSheetFont = try XCTUnwrap(font(axSheet.platformSegmented))
        XCTAssertGreaterThan(axSheetFont.pointSize, largeSheetFont.pointSize)
        XCTAssertEqual(largeSheetFont.pointSize,
                       ShinTypography.font(for: .subheadline, category: .large).pointSize, accuracy: 0.5)
        XCTAssertEqual(axSheetFont.pointSize,
                       ShinTypography.font(for: .subheadline, category: .accessibilityExtraExtraExtraLarge).pointSize,
                       accuracy: 0.5)

        let inlineVC = OnboardingStartViewController(theme: .appDark, model: model(computers: 0), callbacks: .init())
        inlineVC.glassEnvironment = opaqueFallback
        _ = HostRender.host(inlineVC, size: CGSize(width: 834, height: 1194), theme: .dark,
                            contentSizeCategory: .accessibilityExtraExtraExtraLarge)
        let inlinePlatform = try XCTUnwrap(find("home.inline.step1.platform", in: inlineVC.view,
                                                 as: UISegmentedControl.self))
        let inlineFont = try XCTUnwrap(font(inlinePlatform))
        XCTAssertGreaterThan(inlineFont.pointSize, largeSheetFont.pointSize)
        XCTAssertEqual(inlineFont.pointSize, axSheetFont.pointSize, accuracy: 0.5)
        // F3 (A8④): the button follows Dynamic Type as a glass button does everywhere else: headline for the
        // primary, growing up to the R6 cap (it used to be forced to uncapped body, 53 pt at AX3).
        XCTAssertEqual(try XCTUnwrap(axSheet.nextButton.titleLabel).font.pointSize,
                       ShinTypography.font(for: .headline, category: ShinGlassButton.maximumContentSizeCategory).pointSize,
                       accuracy: 0.5, "pair-sheet button titles scale at AX3, up to the glass button cap")
        XCTAssertGreaterThan(try XCTUnwrap(axSheet.nextButton.titleLabel).font.pointSize,
                             try XCTUnwrap(largeSheet.nextButton.titleLabel).font.pointSize)
    }

    func testEmptyHomeHeroAX3ScrollsWithoutClippingAt320() throws {
        let size = CGSize(width: 320, height: 568)
        let vc = OnboardingStartViewController(theme: .appDark, model: model(computers: 0), callbacks: .init())
        vc.glassEnvironment = opaqueFallback
        _ = HostRender.host(vc, size: size, theme: .dark, contentSizeCategory: .accessibilityExtraExtraExtraLarge)
        XCTAssertFalse(vc.view.hasAmbiguousLayout)
        let scroll = try XCTUnwrap(allViews(in: vc.view).compactMap { $0 as? UIScrollView }.first)
        XCTAssertTrue(scroll.alwaysBounceVertical)
        XCTAssertGreaterThan(scroll.contentSize.height, scroll.bounds.height + 1, "AX3 content scrolls")
        for (id, g) in HostRender.geometry(of: vc.view) where g.frame.width > 0 {
            XCTAssertLessThanOrEqual(g.frame.maxX, size.width + 0.5, id)
            XCTAssertGreaterThanOrEqual(g.frame.minX, -0.5, id)
        }
        for label in labels(in: vc.view) {
            let fits = label.sizeThatFits(CGSize(width: label.bounds.width, height: .greatestFiniteMagnitude))
            XCTAssertLessThanOrEqual(fits.height, label.bounds.height + 1, "clipped: \(label.text ?? "")")
            for word in (label.text ?? "").split(separator: " ") {
                let w = (String(word) as NSString).size(withAttributes: [.font: label.font as Any]).width
                if w <= label.bounds.width { continue }
                XCTFail("a word wider than its label: \(word) in \(label.text ?? "")")
            }
        }
    }

    // MARK: - Pairing sheet (D5 item 2 + round 2)

    func testPairFlowPresentsAsSheetWithTwoDetentsAndGrabber() throws {
        let flow = PairingFlowViewController(
            theme: .appDark, model: PairingFlowModel(),
            service: R2bFakePairingService(candidate: candidate),
            onOpenSettings: { _ in }, onFinish: { _ in })
        XCTAssertEqual(flow.modalPresentationStyle, .formSheet)
        XCTAssertEqual(flow.preferredContentSize, CGSize(width: 540, height: 640))
        let sheet = try XCTUnwrap(flow.sheetPresentationController)
        XCTAssertEqual(sheet.detents.count, 2)
        XCTAssertEqual(sheet.detents[0].identifier, .medium)
        XCTAssertEqual(sheet.detents[1].identifier, .large)
        XCTAssertTrue(sheet.prefersGrabberVisible)
        XCTAssertTrue(sheet.prefersScrollingExpandsWhenScrolledToEdge)
    }

    func testPairInstallCopyIconInsideCardPutsCommandOnPasteboardShowsCopiedAndFiresSuccessFeedback() throws {
        let previous = UIPasteboard.general.string
        defer { UIPasteboard.general.string = previous }
        UIPasteboard.general.string = "before"
        let vc = PairingInstallViewController(theme: .appDark, model: PairingFlowModel(), onNext: {})
        XCTAssertEqual(vc.copiedDuration, 1.5, accuracy: 0.001, "Copied state lasts 1.5 s")
        var feedback = 0
        vc.feedback = { feedback += 1 }
        vc.copiedDuration = 0.05
        _ = HostRender.host(vc, size: HostRender.Device.iPhone.size, theme: .dark)

        let card = try XCTUnwrap(find("pairing.install.card", in: vc.view))
        let copy = try XCTUnwrap(find("pairing.install.copy", in: vc.view, as: ShinIconButton.self))
        let copyFrame = copy.convert(copy.bounds, to: card)
        XCTAssertGreaterThanOrEqual(copyFrame.width, 44, "44 pt copy icon hit target")
        XCTAssertGreaterThanOrEqual(copyFrame.minX, -0.5, "copy button is inside the command card")
        XCTAssertLessThanOrEqual(copyFrame.maxX, card.bounds.width + 0.5, "copy button is inside the command card")
        XCTAssertEqual(copy.accessibilityLabel, "Copy command")
        let copied = try XCTUnwrap(find("pairing.install.copied", in: vc.view, as: UILabel.self))
        XCTAssertEqual(copied.text, "Copied")
        XCTAssertTrue(copied.isHidden)

        copy.tapForTesting()
        XCTAssertEqual(UIPasteboard.general.string, PairingFlowModel.posixInstallCommand)
        XCTAssertEqual(feedback, 1, "success haptic fires on copy")
        XCTAssertFalse(copied.isHidden, "Copied state shows")
        XCTAssertEqual(copy.accessibilityLabel, "Copied")
        RunLoop.current.run(until: Date().addingTimeInterval(0.2))
        XCTAssertTrue(copied.isHidden, "Copied resets")
        XCTAssertEqual(copy.accessibilityLabel, "Copy command")
    }

    func testPairInstallCommandIsOneLineHorizontalScrollWithNativeSegmentedAndOnePrimaryNext() throws {
        var nextCount = 0
        let vc = PairingInstallViewController(theme: .appDark, model: PairingFlowModel(), onNext: { nextCount += 1 })
        _ = HostRender.host(vc, size: CGSize(width: 320, height: 640), theme: .dark,
                            contentSizeCategory: .accessibilityExtraExtraExtraLarge)
        let label = try XCTUnwrap(find("pairing.install.command", in: vc.view, as: UILabel.self))
        XCTAssertEqual(label.numberOfLines, 1, "command stays on one line")
        let scroll = try XCTUnwrap(find("pairing.install.scroll", in: vc.view, as: UIScrollView.self))
        XCTAssertGreaterThan(scroll.contentSize.width, scroll.bounds.width + 1, "AX3 command scrolls horizontally")
        XCTAssertFalse(vc.view.hasAmbiguousLayout)

        let segmented = try XCTUnwrap(find("pairing.install.platform", in: vc.view, as: UISegmentedControl.self))
        XCTAssertEqual(segmented.numberOfSegments, 2)
        XCTAssertEqual(segmented.titleForSegment(at: 0), "macOS / Linux")
        XCTAssertEqual(segmented.titleForSegment(at: 1), "Windows")
        segmented.selectedSegmentIndex = 1
        segmented.sendActions(for: .valueChanged)
        XCTAssertTrue(label.text?.contains("pair.ps1") == true)
        XCTAssertEqual(vc.platformSegmented.selectedSegmentIndex, 1)

        let next = try XCTUnwrap(find("pairing.install.next", in: vc.view, as: ShinGlassButton.self))
        XCTAssertEqual(next.configuration?.title, "Next")
        XCTAssertTrue(next.prominent)
        let primaries = allViews(in: vc.view).compactMap { $0 as? ShinGlassButton }.filter(\.prominent)
        XCTAssertEqual(primaries.count, 1, "one primary action on step 1")
        XCTAssertNil(find("pairing.install.otherWays", in: vc.view), "step 1 has one action, not a stack of equal buttons")
        let ssh = try XCTUnwrap(find("pairing.install.manualSSH", in: vc.view, as: ShinTextAction.self))
        XCTAssertTrue(ssh.accessibilityTraits.contains(.link))
        next.tapForTesting()
        XCTAssertEqual(nextCount, 1)
    }

    func testPairStepTwoOffersScanPhotoPickerAndPasteLink() throws {
        let previous = UIPasteboard.general.string
        defer { UIPasteboard.general.string = previous }
        var picked = 0
        var submitted: String?
        let vc = PairingScanViewController(
            theme: .appDark, model: PairingFlowModel(),
            onResult: { _ in }, onOpenSettings: {},
            onPickImage: { picked += 1 }, onSubmitLink: { submitted = $0 })
        _ = HostRender.host(vc, size: HostRender.Device.iPhone.size, theme: .dark)
        XCTAssertTrue((find("pairing.scan.step2", in: vc.view, as: UILabel.self)?.text ?? "").contains("Step 2 of 2"))
        let scan = try XCTUnwrap(find("pairing.scan.action", in: vc.view, as: ShinGlassButton.self))
        XCTAssertEqual(scan.configuration?.title, "Scan code")
        XCTAssertTrue(scan.prominent)
        let pick = try XCTUnwrap(find("pairing.scan.pickImage", in: vc.view, as: ShinGlassButton.self))
        XCTAssertEqual(pick.configuration?.title, "Choose photo")
        let paste = try XCTUnwrap(find("pairing.scan.paste", in: vc.view, as: ShinGlassButton.self))
        XCTAssertEqual(paste.configuration?.title, "Paste link")
        let primaries = allViews(in: vc.view).compactMap { $0 as? ShinGlassButton }.filter(\.prominent)
        XCTAssertEqual(primaries.count, 1, "one primary action on step 2")
        pick.tapForTesting()
        XCTAssertEqual(picked, 1)
        UIPasteboard.general.string = "shinphony://ssh-pair#abc"
        paste.tapForTesting()
        XCTAssertEqual(submitted, "shinphony://ssh-pair#abc")
    }

    // MARK: - Next Step pill (D5 item 3)

    func testNextStepPillVisibleAfterOneComputerHiddenAfterActionDismissAndAtFourOfFour() throws {
        var steps: [String] = []
        let prefs = MemoryOnboardingPrefs()
        let vc = OnboardingStartViewController(theme: .appDark, model: model(computers: 1, prefs: prefs),
                                               callbacks: .init(onStep: { steps.append($0) }))
        vc.glassEnvironment = opaqueFallback
        _ = HostRender.host(vc, size: HostRender.Device.iPhone.size, theme: .dark)
        let pill = try XCTUnwrap(find("nextStep.pill", in: vc.view) as? NextStepPillView)
        XCTAssertEqual(find("nextStep.count", in: pill, as: UILabel.self)?.text, "1/4")
        XCTAssertEqual(vc.nextStepPill?.actionButton.configuration?.title, "Connect")
        XCTAssertTrue(ShinGlass.isOpaqueFallback(pill.glassView), "uses ShinGlass opaque fallback")
        XCTAssertNotNil(find("nextStep.close", in: pill))
        vc.nextStepPill?.actionButton.tapForTesting()
        XCTAssertEqual(steps, ["connect"])
        vc.nextStepPill?.closeButton.tapForTesting()
        XCTAssertNil(find("nextStep.pill", in: vc.view))
        XCTAssertEqual(prefs.bool(GettingStartedProgress.dismissedKey), true)

        let allDone = MemoryOnboardingPrefs([
            "gettingStarted.done.server": true, "gettingStarted.done.connect": true,
            "gettingStarted.done.session": true, "gettingStarted.done.notifications": true,
        ])
        let doneVC = OnboardingStartViewController(theme: .appDark, model: model(computers: 1, prefs: allDone), callbacks: .init())
        _ = HostRender.host(doneVC, size: HostRender.Device.iPhone.size, theme: .dark)
        XCTAssertNil(find("nextStep.pill", in: doneVC.view), "hidden after 4/4")
    }

    func testNextStepPillDismissPersistsAcrossOnboardingReload() throws {
        let prefs = MemoryOnboardingPrefs()
        let first = OnboardingStartViewController(theme: .appDark, model: model(computers: 1, prefs: prefs), callbacks: .init())
        first.glassEnvironment = opaqueFallback
        _ = HostRender.host(first, size: HostRender.Device.iPhone.size, theme: .dark)
        first.nextStepPill?.closeButton.tapForTesting()
        XCTAssertNil(find("nextStep.pill", in: first.view))

        let second = OnboardingStartViewController(theme: .appDark, model: model(computers: 1, prefs: prefs), callbacks: .init())
        second.glassEnvironment = opaqueFallback
        _ = HostRender.host(second, size: HostRender.Device.iPhone.size, theme: .dark)
        XCTAssertNil(second.nextStepPill)
        XCTAssertNil(find("nextStep.pill", in: second.view), "dismiss persisted")
    }

    // MARK: - Tier A host renders (round 2 criterion)

    func testR2bHostRenders() throws {
        guard let dir = HostRender.outputDirectory else { return }
        let pairGlass = PairingPageSupport.glassEnvironment
        defer { PairingPageSupport.glassEnvironment = pairGlass }
        PairingPageSupport.glassEnvironment = opaqueFallback

        // Hero: iPhone + iPad 1366 landscape + iPad 834 portrait × appLight/appDark × default/AX3.
        let devices: [(String, CGSize)] = [
            ("iphone", HostRender.Device.iPhone.size),
            ("ipad-landscape-1366x1024", CGSize(width: 1366, height: 1024)),
            ("ipad-portrait-834x1194", CGSize(width: 834, height: 1194)),
        ]
        for render in HostRender.Theme.allCases {
            for (deviceName, size) in devices {
                for (categoryName, category) in [("default", UIContentSizeCategory.large),
                                                 ("ax3", UIContentSizeCategory.accessibilityExtraExtraExtraLarge)] {
                    let vc = OnboardingStartViewController(
                        theme: shinTheme(render), model: model(computers: 0), callbacks: .init())
                    vc.glassEnvironment = opaqueFallback
                    let png = try HostRender.png(of: vc, size: size, theme: render, contentSizeCategory: category)
                    _ = try HostRender.write(
                        png, name: "hero-\(deviceName)-\(render == .dark ? "appDark" : "appLight")-\(categoryName)", to: dir)
                }
            }
        }

        // Sheet step 1 and step 2 (appDark, appLight) at default and AX3.
        for render in HostRender.Theme.allCases {
            let label = render == .dark ? "appDark" : "appLight"
            for (categoryName, category) in [("", UIContentSizeCategory.large),
                                             ("-ax3", UIContentSizeCategory.accessibilityExtraExtraExtraLarge)] {
                let step1Flow = PairingFlowViewController(
                    theme: shinTheme(render), model: PairingFlowModel(),
                    service: R2bFakePairingService(candidate: candidate),
                    onOpenSettings: { _ in }, onFinish: { _ in })
                let png1 = try HostRender.png(of: step1Flow, size: HostRender.Device.iPhone.size, theme: render,
                                              contentSizeCategory: category)
                _ = try HostRender.write(png1, name: "pair-sheet-step1-\(label)\(categoryName)", to: dir)

                let step2Flow = PairingFlowViewController(
                    theme: shinTheme(render), model: PairingFlowModel(),
                    service: R2bFakePairingService(candidate: candidate),
                    onOpenSettings: { _ in }, onFinish: { _ in })
                step2Flow.showScanForTesting()
                let png2 = try HostRender.png(of: step2Flow, size: HostRender.Device.iPhone.size, theme: render,
                                              contentSizeCategory: category)
                _ = try HostRender.write(png2, name: "pair-sheet-step2-\(label)\(categoryName)", to: dir)
            }
        }

        // Next Step pill.
        for render in HostRender.Theme.allCases {
            let label = render == .dark ? "appDark" : "appLight"
            let vc = OnboardingStartViewController(
                theme: shinTheme(render), model: model(computers: 1), callbacks: .init())
            vc.glassEnvironment = opaqueFallback
            let png = try HostRender.png(of: vc, size: HostRender.Device.iPhone.size, theme: render)
            _ = try HostRender.write(png, name: "next-step-pill-\(label)", to: dir)
        }
    }
}
#endif
