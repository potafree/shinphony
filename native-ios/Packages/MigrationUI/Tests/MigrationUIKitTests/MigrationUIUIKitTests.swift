import AppCore
import Foundation
#if canImport(UIKit)
import HostRender
import MigrationUI
import ShinDesign
import UIKit
import XCTest
@testable import MigrationUI

private final class Flag: @unchecked Sendable {
    var count = 0
    var diagnostic: MigrationDiagnosticRecord?
    var items: [MigrationRecoveryItem] = []
}

@MainActor
final class MigrationUIUIKitTests: XCTestCase {
    private func findViews(in root: UIView, identifier: String) -> [UIView] {
        var found: [UIView] = []
        if root.accessibilityIdentifier == identifier { found.append(root) }
        for subview in root.subviews { found += findViews(in: subview, identifier: identifier) }
        return found
    }

    private func firstView(in root: UIView, identifier: String) throws -> UIView {
        try XCTUnwrap(findViews(in: root, identifier: identifier).first, identifier)
    }

    private func label(in root: UIView, identifier: String) throws -> UILabel {
        try XCTUnwrap(firstView(in: root, identifier: identifier) as? UILabel, identifier)
    }

    private func labels(in root: UIView) -> [UILabel] {
        var found: [UILabel] = []
        if let label = root as? UILabel, !(label.text ?? "").isEmpty { found.append(label) }
        for subview in root.subviews { found += labels(in: subview) }
        return found
    }

    private func buttons(in root: UIView) -> [UIButton] {
        var found: [UIButton] = []
        if let button = root as? UIButton { found.append(button) }
        for subview in root.subviews { found += buttons(in: subview) }
        return found
    }

    private func diagnostic() -> MigrationDiagnosticRecord {
        MigrationDiagnosticRecord(statuses: [
            .serverProfiles: .unreadable(reason: "malformed"),
            .knownHosts: .unreadable(reason: "malformed"),
            .faceIDPolicy: .ok(count: 6),
        ])
    }

    private func allRecoveryItems() -> [MigrationRecoveryItem] {
        MigrationRecoveryItem.Kind.allCases.map { MigrationRecoveryItem(kind: $0) }
    }

    func testUnreadablePageShowsCopyAndWiresBothActions() throws {
        let flags = Flag()
        let record = diagnostic()
        let vc = MigrationUnreadableViewController(
            theme: .shinphonyDark,
            diagnostic: record,
            onSendDiagnostics: { flags.diagnostic = $0; flags.count += 1 },
            onAddComputer: { flags.count += 10 })
        HostRender.host(vc, size: HostRender.Device.iPhone.size, theme: .dark)
        vc.view.layoutIfNeeded()

        let title = try label(in: vc.view, identifier: "migration.unreadable.title")
        let message = try label(in: vc.view, identifier: "migration.unreadable.message")
        XCTAssertEqual(title.text, MigrationRecoveryScreen.unreadableTitle)
        XCTAssertTrue(message.text?.contains(MigrationRecoveryScreen.unreadableMessage) == true)
        XCTAssertEqual(title.numberOfLines, 0)
        XCTAssertEqual(message.numberOfLines, 0)

        let buttons = buttons(in: vc.view)
        XCTAssertEqual(Set(buttons.map(\.accessibilityLabel)), ["Send diagnostics", "Add a computer"])
        let add = try XCTUnwrap(firstView(in: vc.view, identifier: "migration.unreadable.add-computer") as? ShinButtonBase)
        let send = try XCTUnwrap(firstView(in: vc.view, identifier: "migration.unreadable.send-diagnostics") as? ShinButtonBase)
        add.tapForTesting()
        send.tapForTesting()
        XCTAssertEqual(flags.count, 11)
        XCTAssertEqual(flags.diagnostic, record)
        XCTAssertTrue(vc.view.subviews.first is UIScrollView)
    }

    func testUnreadablePageButtonsAreAtLeast44PointsAndInsideTheView() throws {
        let vc = MigrationUnreadableViewController(theme: .shinphonyDark, diagnostic: diagnostic())
        HostRender.host(vc, size: HostRender.Device.iPhone.size, theme: .dark)
        vc.view.layoutIfNeeded()
        let geometry = HostRender.geometry(of: vc.view)
        for id in ["migration.unreadable.add-computer", "migration.unreadable.send-diagnostics"] {
            let frame = try XCTUnwrap(geometry[id]?.frame, id)
            XCTAssertGreaterThanOrEqual(frame.width, ShinHitSize.touch, id)
            XCTAssertGreaterThanOrEqual(frame.height, ShinHitSize.touch, id)
            XCTAssertGreaterThanOrEqual(frame.minX, 0, id)
            XCTAssertLessThanOrEqual(frame.maxX, HostRender.Device.iPhone.size.width + 0.5, id)
            let button = try firstView(in: vc.view, identifier: id)
            let center = vc.view.convert(CGPoint(x: button.bounds.midX, y: button.bounds.midY), from: button)
            XCTAssertTrue(vc.view.hitTest(center, with: nil) === button || vc.view.hitTest(center, with: nil)?.superview === button, id)
        }
    }

    func testUnreadablePageFits320ptAX3WithoutAmbiguousLayoutOrClipping() throws {
        let vc = MigrationUnreadableViewController(theme: .shinphonyDark, diagnostic: diagnostic())
        let size = CGSize(width: 320, height: 1600)
        HostRender.host(vc, size: size, theme: .dark, contentSizeCategory: .accessibilityExtraExtraLarge)
        vc.view.layoutIfNeeded()
        XCTAssertFalse(vc.view.hasAmbiguousLayout)
        let scroll = try XCTUnwrap(vc.view.subviews.first as? UIScrollView)
        XCTAssertFalse(scroll.hasAmbiguousLayout)
        let geometry = HostRender.geometry(of: vc.view)
        let title = try XCTUnwrap(geometry["migration.unreadable.title"]?.frame)
        let message = try XCTUnwrap(geometry["migration.unreadable.message"]?.frame)
        let add = try XCTUnwrap(geometry["migration.unreadable.add-computer"]?.frame)
        let send = try XCTUnwrap(geometry["migration.unreadable.send-diagnostics"]?.frame)
        for frame in [title, message, add, send] {
            XCTAssertGreaterThanOrEqual(frame.minX, 0)
            XCTAssertLessThanOrEqual(frame.maxX, size.width + 0.5)
            XCTAssertGreaterThan(frame.width, 0)
            XCTAssertGreaterThan(frame.height, 0)
        }
        XCTAssertLessThanOrEqual(title.maxY, message.minY + 0.5)
        XCTAssertLessThanOrEqual(message.maxY, add.minY + 0.5)
        XCTAssertLessThanOrEqual(add.maxY, send.minY + 0.5)
        let largeLabel = try label(in: vc.view, identifier: "migration.unreadable.title")
        let largeSize = largeLabel.font.pointSize
        let normalVC = MigrationUnreadableViewController(theme: .shinphonyDark, diagnostic: diagnostic())
        HostRender.host(normalVC, size: size, theme: .dark, contentSizeCategory: .large)
        let normalLabel = try label(in: normalVC.view, identifier: "migration.unreadable.title")
        XCTAssertGreaterThan(largeSize, normalLabel.font.pointSize)
    }

    func testNoticeBannerShowsWrappedCopyThemeTintedIconAndTap() throws {
        let item = MigrationRecoveryItem(kind: .deviceKeyNeedsPairing)
        var tapped = 0
        let banner = MigrationNoticeBanner(theme: .shinphonyDark, item: item, onTap: { tapped += 1 })
        let host = UIViewController()
        host.view.addSubview(banner)
        NSLayoutConstraint.activate([
            banner.leadingAnchor.constraint(equalTo: host.view.leadingAnchor, constant: 16),
            banner.trailingAnchor.constraint(equalTo: host.view.trailingAnchor, constant: -16),
            banner.topAnchor.constraint(equalTo: host.view.topAnchor, constant: 40),
        ])
        HostRender.host(host, size: HostRender.Device.iPhone.size, theme: .dark)
        host.view.layoutIfNeeded()

        XCTAssertEqual(banner.accessibilityIdentifier, "migration.notice.deviceKeyNeedsPairing")
        XCTAssertTrue(banner.accessibilityLabel?.contains(item.title) == true)
        XCTAssertTrue(banner.accessibilityTraits.contains(.button))
        let texts = labels(in: banner).compactMap(\.text)
        XCTAssertTrue(texts.contains(item.title))
        XCTAssertTrue(texts.contains(item.message))
        XCTAssertFalse(texts.joined(separator: " ").lowercased().contains("rejected"))
        for label in labels(in: banner) {
            XCTAssertEqual(label.numberOfLines, 0)
            XCTAssertEqual(label.lineBreakMode, .byWordWrapping)
        }
        let icon = try XCTUnwrap(banner.subviews.compactMap { $0 as? UIImageView }.first)
        XCTAssertEqual(icon.tintColor, ShinTheme.shinphonyDark.warning.uiColor)
        XCTAssertGreaterThanOrEqual(banner.frame.height, ShinHitSize.touch)
        banner.sendActions(for: .touchUpInside)
        XCTAssertEqual(tapped, 1)

        let staticBanner = MigrationNoticeBanner(theme: .shinphonyDark, item: item, onTap: nil)
        XCTAssertFalse(staticBanner.accessibilityTraits.contains(.button))
    }

    func testRecoveryListShowsEveryBannerAndSelectsTheTappedItem() throws {
        let flags = Flag()
        let items = allRecoveryItems()
        let vc = MigrationRecoveryListViewController(
            theme: .shinphonyDark, items: items, onSelect: { flags.items.append($0) })
        HostRender.host(vc, size: HostRender.Device.iPhone.size, theme: .dark)
        vc.view.layoutIfNeeded()

        XCTAssertEqual(vc.title, MigrationRecoveryScreen.recoveryListTitle)
        XCTAssertEqual(vc.banners.count, items.count)
        XCTAssertEqual(vc.banners.map(\.accessibilityIdentifier), items.map { "migration.notice.\($0.kind.rawValue)" })
        let last = try XCTUnwrap(vc.banners.last)
        last.sendActions(for: .touchUpInside)
        XCTAssertEqual(flags.items, [items.last])
    }

    func testRecoveryListFits320ptAX3WithoutOverlapOrAmbiguousLayout() throws {
        let items = allRecoveryItems()
        let vc = MigrationRecoveryListViewController(theme: .shinphonyDark, items: items, onSelect: { _ in })
        // F3: the list is a table, which builds only the rows on screen, so the page is tall enough for all of them.
        let size = CGSize(width: 320, height: 9000)
        HostRender.host(vc, size: size, theme: .dark, contentSizeCategory: .accessibilityExtraExtraLarge)
        vc.view.layoutIfNeeded()
        XCTAssertFalse(vc.view.hasAmbiguousLayout)
        let scroll = try XCTUnwrap(vc.view.subviews.first as? UIScrollView)
        XCTAssertFalse(scroll.hasAmbiguousLayout)
        let geometry = HostRender.geometry(of: vc.view)
        var frames: [CGRect] = []
        for item in items {
            let frame = try XCTUnwrap(geometry["migration.notice.\(item.kind.rawValue)"]?.frame, item.kind.rawValue)
            XCTAssertGreaterThanOrEqual(frame.minX, 0)
            XCTAssertLessThanOrEqual(frame.maxX, size.width + 0.5)
            XCTAssertGreaterThanOrEqual(frame.height, ShinHitSize.touch)
            frames.append(frame)
        }
        let ordered = frames.sorted { $0.minY < $1.minY }
        for index in ordered.indices.dropFirst() {
            XCTAssertGreaterThanOrEqual(ordered[index].minY, ordered[index - 1].maxY - 0.5, "banners overlap")
        }
        for label in labels(in: vc.view) {
            XCTAssertEqual(label.numberOfLines, 0)
            XCTAssertEqual(label.lineBreakMode, .byWordWrapping)
        }
    }

    func testViewControllersDeallocateAfterButtonsAreTapped() throws {
        weak var unreadable: MigrationUnreadableViewController?
        weak var list: MigrationRecoveryListViewController?
        autoreleasepool {
            let flags = Flag()
            let vc = MigrationUnreadableViewController(
                theme: .shinphonyDark, diagnostic: diagnostic(),
                onSendDiagnostics: { flags.diagnostic = $0 },
                onAddComputer: { flags.count += 1 })
            HostRender.host(vc, size: HostRender.Device.iPhone.size, theme: .dark)
            for button in buttons(in: vc.view) { (button as? ShinButtonBase)?.tapForTesting() }
            unreadable = vc
            let listVC = MigrationRecoveryListViewController(
                theme: .shinphonyDark, items: allRecoveryItems(), onSelect: { _ in flags.count += 1 })
            HostRender.host(listVC, size: HostRender.Device.iPhone.size, theme: .dark)
            for banner in listVC.banners { banner.sendActions(for: .touchUpInside) }
            list = listVC
        }
        XCTAssertNil(unreadable)
        XCTAssertNil(list)
    }

    func testRecoveryScenesRenderDarkAndLight() throws {
        var written = 0
        let items = allRecoveryItems()
        for (name, theme, hostTheme) in [
            ("dark", ShinTheme.shinphonyDark, HostRender.Theme.dark),
            ("light", ShinTheme.solarizedLight, HostRender.Theme.light),
        ] {
            let unreadable = MigrationUnreadableViewController(theme: theme, diagnostic: diagnostic())
            let unreadablePNG = try HostRender.png(
                of: unreadable, size: HostRender.Device.iPhone.size, theme: hostTheme, contentSizeCategory: .large)
            XCTAssertGreaterThan(unreadablePNG.count, 1000, name)
            if let directory = HostRender.outputDirectory {
                try HostRender.write(unreadablePNG, name: "nr79-unreadable-\(name)", to: directory)
                written += 1
            }
            let list = MigrationRecoveryListViewController(theme: theme, items: items, onSelect: { _ in })
            let listSize = CGSize(width: HostRender.Device.iPhone.size.width, height: 1200)
            let listPNG = try HostRender.png(
                of: list, size: listSize, theme: hostTheme, contentSizeCategory: .large)
            XCTAssertGreaterThan(listPNG.count, 1000, name)
            let listGeometry = HostRender.geometry(of: list.view)
            for item in items {
                let frame = try XCTUnwrap(listGeometry["migration.notice.\(item.kind.rawValue)"]?.frame, item.kind.rawValue)
                XCTAssertLessThanOrEqual(frame.maxY, listSize.height, "\(item.kind.rawValue) is clipped")
            }
            if let directory = HostRender.outputDirectory {
                try HostRender.write(listPNG, name: "nr79-recovery-\(name)", to: directory)
                written += 1
            }
        }
        if HostRender.outputDirectory != nil {
            XCTAssertEqual(written, 4)
        }
    }
}
#endif
