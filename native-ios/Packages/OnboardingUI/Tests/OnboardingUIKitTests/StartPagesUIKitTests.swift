import Foundation
#if canImport(UIKit)
import HostRender
import ShinDesign
import ShinModels
import UIKit
import XCTest
@testable import OnboardingUI

@MainActor
final class StartPagesUIKitTests: XCTestCase {
    private let now = Date(timeIntervalSince1970: 1_795_000_000)

    private func theme(_ render: HostRender.Theme) -> ShinTheme {
        render == .dark ? .appDark : .appLight
    }

    private func store(trialEndsAt: Date? = nil) -> TrialCommerceState {
        TrialCommerceState(purchasesEnabled: true, hasPro: false, legacyUser: false,
                           trialAvailable: trialEndsAt == nil, trialEndsAt: trialEndsAt)
    }

    /// Home's onboarding model on fresh (or given) prefs, launched a minute ago.
    private func model(computers: Int, prefs: MemoryOnboardingPrefs = MemoryOnboardingPrefs(),
                       store: TrialCommerceState? = nil, aha: Bool = false) -> OnboardingStartModel {
        let now = self.now
        let commerce = store ?? self.store()
        let m = OnboardingStartModel(prefs: prefs, computers: computers, clock: { now }, commerce: { commerce })
        m.moments.markLaunch(now.addingTimeInterval(-60))
        if aha { m.aha() } else { m.refresh() }
        return m
    }

    private func nav(_ vc: UIViewController) -> UINavigationController {
        let nav = UINavigationController(rootViewController: vc)
        nav.navigationBar.prefersLargeTitles = false
        return nav
    }

    private func layOut(_ nav: UINavigationController, size: CGSize, theme: HostRender.Theme,
                        category: UIContentSizeCategory = .large) {
        _ = HostRender.host(nav, size: size, theme: theme, contentSizeCategory: category)
        nav.beginAppearanceTransition(true, animated: false)
        nav.endAppearanceTransition()
        nav.view.layoutIfNeeded()
    }

    private func find<T: UIView>(_ id: String, in root: UIView, as _: T.Type = UIView.self) -> T? {
        var stack: [UIView] = [root]
        while let v = stack.popLast() {
            if v.accessibilityIdentifier == id, let match = v as? T { return match }
            stack.append(contentsOf: v.subviews)
        }
        return nil
    }

    private func labels(in root: UIView) -> [UILabel] {
        var out: [UILabel] = []
        var stack: [UIView] = [root]
        while let v = stack.popLast() {
            if let l = v as? UILabel, !l.isHidden, l.window != nil || l.superview != nil { out.append(l) }
            stack.append(contentsOf: v.subviews)
        }
        return out
    }

    // MARK: - Scenes (criterion 4)

    private func scenes(_ render: HostRender.Theme) -> [(String, UIViewController)] {
        let th = theme(render)
        let empty = OnboardingStartViewController(theme: th, model: model(computers: 0), callbacks: .init())
        let progressPrefs = MemoryOnboardingPrefs(["gettingStarted.done.connect": true])
        let started = OnboardingStartViewController(theme: th, model: model(computers: 1, prefs: progressPrefs),
                                                    callbacks: .init())
        let sheet = ConnectedSheetViewController(theme: th, primary: .turnOnNotifications, liveActivities: true,
                                                 onClose: { _ in })
        let offer = OnboardingStartViewController(theme: th, model: model(computers: 1, prefs: MemoryOnboardingPrefs(progressPrefs.values), aha: true),
                                                  callbacks: .init())
        let ending = OnboardingStartViewController(
            theme: th, model: model(computers: 1, prefs: MemoryOnboardingPrefs(progressPrefs.values),
                                    store: store(trialEndsAt: now.addingTimeInterval(40 * 3600))),
            callbacks: .init())
        ending.localizedPrice = "$9.99"
        let importPage = OpenSshImportViewController(theme: th, existing: [], onImport: { _ in }, onCancel: {})
        return [("empty-home", empty), ("next-step", started), ("first-pairing-sheet", sheet),
                ("trial-offer", offer), ("trial-2-days-left", ending), ("ssh-import", importPage)]
    }

    func testStartScenesRenderDarkAndLightInANavigationController() throws {
        let size = HostRender.Device.iPhone.size
        for render in HostRender.Theme.allCases {
            for (name, vc) in scenes(render) {
                let host = nav(vc)
                layOut(host, size: size, theme: render)
                XCTAssertFalse(vc.view.hasAmbiguousLayout, "\(name) \(render.rawValue)")
                XCTAssertFalse((vc.title ?? "").isEmpty && !(vc is ConnectedSheetViewController), name)
                for (id, g) in HostRender.geometry(of: vc.view) where g.frame.width > 0 {
                    XCTAssertLessThanOrEqual(g.frame.maxX, size.width + 0.5, "\(name) \(id)")
                }
                if let dir = HostRender.outputDirectory {
                    let png = try HostRender.png(of: host, size: size, theme: render)
                    _ = try HostRender.write(png, name: "\(name)-\(render.rawValue)", to: dir)
                }
            }
        }
    }

    func testEmptyHomeAt320AX3StaysInBoundsAndWrapsWholeWords() throws {
        let vc = OnboardingStartViewController(theme: .appDark, model: model(computers: 0), callbacks: .init())
        let host = nav(vc)
        let size = CGSize(width: 320, height: 2400) // tall enough to review the whole page at once
        layOut(host, size: size, theme: .dark, category: .accessibilityExtraExtraExtraLarge)
        XCTAssertFalse(vc.view.hasAmbiguousLayout)
        // R6 (#699): glass button labels grow with the trait up to accessibilityMedium (headline when prominent).
        let button = try XCTUnwrap(vc.hero?.pairButton)
        let role: ShinTextRole = button.prominent ? .headline : .body
        let capped = ShinTypography.font(for: role, category: ShinGlassButton.maximumContentSizeCategory).pointSize
        XCTAssertGreaterThan(button.buttonFont().pointSize, ShinTypography.font(for: role, category: .large).pointSize,
                             "button text grows with the trait")
        XCTAssertEqual(button.buttonFont().pointSize, capped, accuracy: 0.5, "and stops at accessibilityMedium")
        for (id, g) in HostRender.geometry(of: vc.view) where g.frame.width > 0 {
            XCTAssertLessThanOrEqual(g.frame.maxX, size.width + 0.5, id)
            XCTAssertGreaterThanOrEqual(g.frame.minX, -0.5, id)
        }
        for label in labels(in: vc.view) where !(label.text ?? "").isEmpty {
            let fits = label.sizeThatFits(CGSize(width: label.bounds.width, height: .greatestFiniteMagnitude))
            XCTAssertLessThanOrEqual(fits.height, label.bounds.height + 1, "clipped: \(label.text ?? "")")
            // Whole words: no line starts inside a word that fits on a line.
            for word in (label.text ?? "").split(separator: " ") {
                let w = (String(word) as NSString).size(withAttributes: [.font: label.font as Any]).width
                if w <= label.bounds.width { continue }
                XCTFail("a word wider than its label: \(word) in \(label.text ?? "")")
            }
        }
        XCTAssertEqual(vc.hero.flatMap { find("home.hero.pair", in: $0) }?.isHidden, false)
        if let dir = HostRender.outputDirectory {
            let png = try HostRender.png(of: host, size: size, theme: .dark, contentSizeCategory: .accessibilityExtraExtraExtraLarge)
            _ = try HostRender.write(png, name: "empty-home-320-ax3-dark", to: dir)
        }
    }

    // MARK: - Ported widget cases

    // D5: empty Home hero — Pair a Computer, Connect with SSH instead, How it works.
    func testEmptyHomeHeroPairComputerSSHAndWebsiteGuide() {
        var paired = 0, ssh = 0
        var docs: [URL] = []
        let hero = EmptyHomeHeroView(theme: .appDark, onPairComputer: { paired += 1 }, onConnectSSH: { ssh += 1 },
                                     onOpenDocs: { docs.append($0) })
        hero.pairButton.tapForTesting()
        hero.connectSSHButton.tapForTesting()
        hero.howItWorksButton.tapForTesting()
        XCTAssertEqual(paired, 1)
        XCTAssertEqual(ssh, 1)
        XCTAssertEqual(docs.map(\.absoluteString), ["https://shinphony.app/docs/install-hook/"])
        XCTAssertEqual(hero.howItWorksButton.accessibilityLabel, "How it works, opens the website")
    }

    // Dart (first_launch_test): '${platform.name}: clean install can add its first server'
    func testCleanInstallCanAddItsFirstComputer() throws {
        var added = 0, steps: [String] = []
        let start = model(computers: 0)
        let vc = OnboardingStartViewController(theme: .appDark, model: start,
                                               callbacks: .init(onAddComputer: { added += 1 }, onStep: { steps.append($0) }))
        layOut(nav(vc), size: HostRender.Device.iPhone.size, theme: .dark)
        XCTAssertTrue(start.showsHero)
        XCTAssertNil(find("trialCard", in: vc.view), "no trial card on an empty Home")
        XCTAssertNil(find("gettingStarted", in: vc.view), "D5: no 5-bullet Getting started list")
        XCTAssertEqual(find("home.hero.title", in: vc.view, as: UILabel.self)?.text, "Every computer, in your pocket")
        try XCTUnwrap(vc.hero).pairButton.tapForTesting()
        XCTAssertEqual(added, 1)
        XCTAssertEqual(steps, [])
        XCTAssertTrue(start.prefs is MemoryOnboardingPrefs)
        XCTAssertNil(start.prefs.bool(OnboardingMoments.connectedSheetKey), "nothing is used up by looking")
    }


    // Dart (onboarding_test): 'setup already asked for: same rows, Done, no setup button'
    func testSetupAlreadyAskedForSameRowsDoneNoSetupButton() throws {
        var closed: [Bool] = []
        let sheet = ConnectedSheetViewController(theme: .appDark, primary: .done, liveActivities: true,
                                                 onClose: { closed.append($0) })
        layOut(nav(sheet), size: HostRender.Device.iPhone.size, theme: .dark)
        XCTAssertEqual(sheet.rows.map(\.title), ["Needs you", "Live Activity", "Every session"])
        XCTAssertEqual(find("connectedSheet.title", in: sheet.view, as: UILabel.self)?.text, "You’re connected")
        XCTAssertNil(find("connectedSheet.notifications", in: sheet.view))
        XCTAssertNil(find("connectedSheet.later", in: sheet.view))
        try XCTUnwrap(sheet.buttons["done"]).tapForTesting()
        XCTAssertEqual(closed, [false])
    }

    func testConnectedSheetTurnOnAndLater() throws {
        var closed: [Bool] = []
        let sheet = ConnectedSheetViewController(theme: .appDark, primary: .turnOnNotifications, liveActivities: false,
                                                 onClose: { closed.append($0) })
        sheet.loadViewIfNeeded()
        XCTAssertEqual(sheet.rows.map(\.title), ["Needs you", "Every session"])
        try XCTUnwrap(sheet.buttons["notifications"]).tapForTesting()
        // F3: a sheet answers once; Later is asked of a second sheet.
        let second = ConnectedSheetViewController(theme: .appDark, primary: .turnOnNotifications, liveActivities: false,
                                                  onClose: { closed.append($0) })
        second.loadViewIfNeeded()
        try XCTUnwrap(second.buttons["later"]).tapForTesting()
        XCTAssertEqual(closed, [true, false])
        XCTAssertTrue(sheet.isModalInPresentation, "answered with its buttons only")
    }

    func testStartSectionNeverShowsRetiredTrialCard() throws {
        var started = 0
        let start = model(computers: 1, aha: true)
        let vc = OnboardingStartViewController(theme: .appDark, model: start, callbacks: .init(onStartTrial: { started += 1 }))
        layOut(nav(vc), size: HostRender.Device.iPhone.size, theme: .dark)
        XCTAssertNil(find("trialCard", in: vc.view))
        XCTAssertEqual(start.trial.state.offerOpen, false)
        XCTAssertEqual(started, 0)
    }

    func testImportSheetImportsTheSampleAndDisablesImportWhenEmpty() throws {
        var plans: [OpenSshImportPlan] = []
        // F3: the page starts empty (the sample is its placeholder); the sample is passed in here.
        let vc = OpenSshImportViewController(theme: .appDark, existing: [], text: OpenSshImport.sampleConfig,
                                             onImport: { plans.append($0) }, onCancel: {})
        layOut(nav(vc), size: HostRender.Device.iPhone.size, theme: .dark)
        XCTAssertEqual(find("sshImport.config.header", in: vc.view, as: UILabel.self)?.text, "OpenSSH config")
        XCTAssertTrue(vc.textView.text.contains("Host prod"))
        XCTAssertEqual(vc.importButton?.isEnabled, true)
        XCTAssertEqual(find("sshImport.status", in: vc.view, as: UILabel.self)?.text, "1 computer to import")
        vc.importForTesting()
        XCTAssertEqual(plans.first?.profiles.map(\.name), ["prod"])
        vc.textView.text = "# nothing yet"
        vc.refresh()
        XCTAssertEqual(vc.importButton?.isEnabled, false)
        vc.importForTesting()
        XCTAssertEqual(plans.count, 1)
    }

    // MARK: - Round 2 (Astra review)

    func testImportSheetActionsLiveInTheNavigationBar() throws {
        var cancelled = 0
        let vc = OpenSshImportViewController(theme: .appDark, existing: [], text: OpenSshImport.sampleConfig,
                                             onImport: { _ in }, onCancel: { cancelled += 1 })
        let host = nav(vc)
        layOut(host, size: HostRender.Device.iPhone.size, theme: .dark)
        let item = try XCTUnwrap(host.navigationBar.topItem)
        XCTAssertTrue(item === vc.navigationItem)
        XCTAssertEqual(vc.title, "Import SSH Config")
        let importItem = try XCTUnwrap(item.rightBarButtonItem, "Import is trailing")
        XCTAssertEqual(importItem.title, "Import")
        XCTAssertEqual(importItem.style, .done, "Import is bold")
        XCTAssertTrue(importItem.isEnabled)
        let cancelItem = try XCTUnwrap(item.leftBarButtonItem, "Cancel is leading")
        XCTAssertEqual(cancelItem.accessibilityIdentifier, "sshImport.cancel")
        XCTAssertEqual(importItem.accessibilityIdentifier, "sshImport.import")
        XCTAssertNotNil(cancelItem.primaryAction)
        vc.cancelForTesting()
        XCTAssertEqual(cancelled, 1)
        vc.textView.text = ""
        vc.refresh()
        XCTAssertFalse(importItem.isEnabled, "disabled while 0 computers")
        // The count reads as the text view's footer: directly under it, secondary.
        let status = try XCTUnwrap(find("sshImport.status", in: vc.view, as: UILabel.self))
        let gap = status.convert(status.bounds, to: vc.view).minY - vc.textView.convert(vc.textView.bounds, to: vc.view).maxY
        // F3: the count is the grouped section's footer (footnote), under the card that holds the field.
        XCTAssertLessThanOrEqual(gap, CGFloat(ShinSpacing.xl) + 0.5)
        XCTAssertGreaterThanOrEqual(gap, 0)
        XCTAssertEqual(status.font.pointSize, ShinTypography.font(for: .footnote, category: .large).pointSize, accuracy: 0.5)
    }

    func testHeroSymbolScalesWithTheTitleUpTo120() throws {
        func side(_ category: UIContentSizeCategory) throws -> CGFloat {
            let vc = OnboardingStartViewController(theme: .appDark, model: model(computers: 0), callbacks: .init())
            layOut(nav(vc), size: CGSize(width: 320, height: 2400), theme: .dark, category: category)
            return try XCTUnwrap(find("home.hero.symbol", in: vc.view)).bounds.width
        }
        let large = try side(.large), ax3 = try side(.accessibilityExtraExtraExtraLarge)
        let titleScale = ShinTypography.font(for: .title1, category: .accessibilityExtraExtraExtraLarge).pointSize
            / ShinTypography.font(for: .title1, category: .large).pointSize
        XCTAssertEqual(large, 96, accuracy: 0.5)
        XCTAssertEqual(ax3, min(120, 96 * titleScale), accuracy: 0.5)
        XCTAssertGreaterThan(ax3, large)
    }
}
#endif
