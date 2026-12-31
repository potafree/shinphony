import Foundation
#if canImport(UIKit)
import HostRender
import Inventory
import ShinDesign
import ShinModels
import UIKit
import XCTest
@testable import HomeUI

/// #740 point 1: Home shows a connect in flight and names the computer and the cause when it cannot be reached.
/// Tier A renders: iPhone list and iPad dashboard cards, App Dark and Light.
@MainActor
final class HomeConnectStateUIKitTests: XCTestCase {
    nonisolated static let longHost = "build-agent-07.internal.engineering.corp.example-company.co.uk"

    nonisolated static func note(_ kind: String, host: String = "mini.local") -> TreeConnectNote {
        switch kind {
        case "dns": TreeConnectNote(status: "Can't find \(host)", detail: "Are you on its network or VPN?")
        case "unreachable": TreeConnectNote(status: "Can't reach \(host)", detail: "Are you on its network or VPN?")
        default: TreeConnectNote(status: "\(host) refused the connection", detail: "Is SSH running on port 22?")
        }
    }

    nonisolated static func machine(_ id: String, _ name: String, _ connect: TreeConnectState?) -> TreeMachine {
        var machine = HomeTestSupport.treeMachine(id, name, groups: [], connected: false, stateLabel: "Not connected")
        machine.connect = connect
        return machine
    }

    /// Every state at once: connecting, retrying after dns, failed dns, failed unreachable, failed refused, long host.
    nonisolated static func allStates() -> HomeListInput {
        var input = HomeTestSupport.input(tree: ConversationTree(machines: [
            machine("s1", "Mac mini", .connecting(nil)),
            machine("s2", "Studio", .connecting(note("dns", host: "studio.tailnet.example"))),
            machine("s3", "Home server", .failed(note("dns"))),
            machine("s4", "NAS", .failed(note("unreachable", host: "192.0.2.20"))),
            machine("s5", "Lab", .failed(note("refused", host: "lab.example.com"))),
            machine("s6", "Build agent", .failed(note("dns", host: longHost))),
        ]))
        input.layout = .cards
        return input
    }

    private func phone(_ input: HomeListInput, theme: ShinTheme = .appDark, host: HostRender.Theme = .dark,
                       category: UIContentSizeCategory = .large) -> HomeListViewController {
        let vc = HomeListViewController(theme: theme)
        vc.apply(input)
        _ = HostRender.host(vc, size: CGSize(width: 393, height: 852), theme: host, contentSizeCategory: category)
        vc.collectionView.layoutIfNeeded()
        return vc
    }

    private func dashboard(_ input: HomeListInput, theme: ShinTheme = .appDark, host: HostRender.Theme = .dark,
                           category: UIContentSizeCategory = .large) -> HomeListViewController {
        let vc = HomeListViewController(theme: theme, presentation: .dashboard)
        vc.title = "Home"
        vc.apply(input)
        _ = HostRender.host(vc, size: CGSize(width: 1046, height: 1000), theme: host, contentSizeCategory: category)
        vc.collectionView.layoutIfNeeded()
        return vc
    }

    private func card(_ vc: HomeListViewController, _ id: String) throws -> HomeSessionCardCell {
        let path = try XCTUnwrap(vc.indexPath(ofItemId: "connect:\(id)"))
        return try XCTUnwrap(vc.collectionView.cellForItem(at: path) as? HomeSessionCardCell)
    }

    func testFailedComputerHeaderTapRetries() throws {
        let vc = phone(Self.allStates())
        var connected: [String] = []
        vc.onConnectComputer = { connected.append($0) }
        vc.collectionView(vc.collectionView, didSelectItemAt: try XCTUnwrap(vc.indexPath(ofItemId: "computer:s3")))
        XCTAssertEqual(connected, ["s3"])
        // The Retry row under it does the same.
        vc.collectionView(vc.collectionView, didSelectItemAt: try XCTUnwrap(vc.indexPath(ofItemId: "reconnect:s3")))
        XCTAssertEqual(connected, ["s3", "s3"])
        // A tap on a computer that is connecting reports it too: the app joins the connect in flight.
        vc.collectionView(vc.collectionView, didSelectItemAt: try XCTUnwrap(vc.indexPath(ofItemId: "computer:s1")))
        XCTAssertEqual(connected, ["s3", "s3", "s1"])
    }

    func testListRowsSayTheStateAndTheRetryRowIsCalledRetry() throws {
        let vc = phone(Self.allStates())
        let header = try XCTUnwrap(vc.collectionView.cellForItem(at: try XCTUnwrap(vc.indexPath(ofItemId: "computer:s3"))) as? HomeListCell)
        XCTAssertEqual(header.accessibilityLabel, "Home server, Can't find mini.local")
        let retry = try XCTUnwrap(vc.collectionView.cellForItem(at: try XCTUnwrap(vc.indexPath(ofItemId: "reconnect:s3"))) as? HomeListCell)
        XCTAssertEqual(retry.accessibilityLabel, "Retry")
        XCTAssertGreaterThanOrEqual(retry.bounds.height, 44)
        XCTAssertNil(vc.indexPath(ofItemId: "reconnect:s1"), "nothing to retry while it connects")
    }

    private func header(_ vc: HomeListViewController, _ id: String) throws -> HomeListCell {
        let path = try XCTUnwrap(vc.indexPath(ofItemId: "computer:\(id)"))
        return try XCTUnwrap(vc.collectionView.cellForItem(at: path) as? HomeListCell)
    }

    /// Review round 1: the list header (the iPhone's surface) has the same indicator as the card, where the dot goes.
    func testConnectingListHeaderShowsTheActivityIndicatorInPlaceOfTheDot() throws {
        let vc = phone(Self.allStates())
        for id in ["s1", "s2"] {
            let cell = try header(vc, id)
            cell.layoutIfNeeded()
            XCTAssertFalse(cell.statusSpinner.isHidden, id)
            XCTAssertTrue(cell.statusSpinner.isAnimating, id)
            let status = cell.statusLineFrame
            XCTAssertEqual(cell.statusSpinner.frame.minX, status.minX, accuracy: 4, id)
            XCTAssertEqual(cell.statusSpinner.frame.midY, status.minY + cell.statusLineHeight / 2, accuracy: 3, id)
        }
        let failed = try header(vc, "s3")
        XCTAssertTrue(failed.statusSpinner.isHidden)
        XCTAssertFalse(failed.statusSpinner.isAnimating)
    }

    /// Review round 1: the ellipsis never stands on a line of its own, at the largest text size either.
    func testConnectingKeepsItsEllipsisOnTheSameLineAtEverySize() throws {
        XCTAssertEqual(HomeComputerHeaderData.connectingWord, "Connecting\u{2060}…")
        XCTAssertEqual(HomeComputerHeaderData.retryingWord, "Retrying\u{2060}…")
        for category in [UIContentSizeCategory.large, .accessibilityExtraExtraExtraLarge] {
            let list = phone(Self.allStates(), category: category)
            let cell = try header(list, "s1")
            cell.layoutIfNeeded()
            XCTAssertLessThan(cell.statusLineFrame.height, cell.statusLineHeight * 1.5, "one line at \(category.rawValue)")
            let cards = dashboard(Self.allStates(), category: category)
            let connecting = try card(cards, "s1")
            XCTAssertLessThan(connecting.statusLabel.bounds.height, connecting.statusLabel.font.lineHeight * 1.5,
                              "one line at \(category.rawValue)")
        }
    }

    func testConnectingCardShowsTheActivityIndicatorInPlaceOfTheDot() throws {
        let vc = dashboard(Self.allStates())
        let connecting = try card(vc, "s1")
        XCTAssertFalse(connecting.spinner.isHidden)
        XCTAssertTrue(connecting.spinner.isAnimating)
        XCTAssertTrue(connecting.statusDot.isHidden)
        XCTAssertEqual(connecting.accessibilityLabel, "Mac mini, Connecting…", "spoken without the invisible joiner")
        let retrying = try card(vc, "s2")
        XCTAssertTrue(retrying.spinner.isAnimating)
        XCTAssertEqual(retrying.accessibilityLabel, "Studio, Can't find studio.tailnet.example, Retrying…")
        let failed = try card(vc, "s3")
        XCTAssertTrue(failed.spinner.isHidden)
        XCTAssertFalse(failed.statusDot.isHidden)
        XCTAssertEqual(failed.accessibilityLabel, "Home server, Can't find mini.local, Are you on its network or VPN?, Retry")
    }

    func testFailedCardKeepsEveryLineWholeAtEverySize() throws {
        for category in [UIContentSizeCategory.large, .accessibilityExtraExtraExtraLarge] {
            let vc = dashboard(Self.allStates(), category: category)
            var connected: [String] = []
            vc.onConnectComputer = { connected.append($0) }
            let cell = try card(vc, "s6")
            XCTAssertGreaterThanOrEqual(cell.bounds.height, 44)
            for label in [cell.statusLabel, cell.detailLabel] {
                XCTAssertFalse(label.isHidden)
                let needed = label.sizeThatFits(CGSize(width: label.bounds.width, height: .greatestFiniteMagnitude)).height
                XCTAssertGreaterThanOrEqual(label.bounds.height + 0.5, needed, "\(label.text ?? "") is cut at \(category.rawValue)")
                XCTAssertLessThanOrEqual(label.frame.maxY, cell.contentView.bounds.maxY + 0.5)
                XCTAssertEqual(label.numberOfLines, 0)
            }
            XCTAssertEqual(cell.statusLabel.text, "Can't find \(Self.longHost)")
            vc.collectionView(vc.collectionView, didSelectItemAt: try XCTUnwrap(vc.indexPath(ofItemId: "connect:s6")))
            XCTAssertEqual(connected, ["s6"])
        }
    }

    func testConnectStateRenders() throws {
        for (themeName, theme, hostTheme) in [("dark", ShinTheme.appDark, HostRender.Theme.dark), ("light", .appLight, .light)] {
            for (sizeName, category) in [("", UIContentSizeCategory.large), ("-ax3", .accessibilityExtraExtraExtraLarge)] {
                let list = phone(Self.allStates(), theme: theme, host: hostTheme, category: category)
                let size = CGSize(width: 393, height: 852)
                let listPNG = try HostRender.png(of: list, size: size, theme: hostTheme, contentSizeCategory: category)
                XCTAssertGreaterThan(listPNG.count, 5000)
                let cards = dashboard(Self.allStates(), theme: theme, host: hostTheme, category: category)
                let padSize = CGSize(width: 1046, height: 1000)
                let cardsPNG = try HostRender.png(of: cards, size: padSize, theme: hostTheme, contentSizeCategory: category)
                XCTAssertGreaterThan(cardsPNG.count, 5000)
                if let directory = HostRender.outputDirectory {
                    try HostRender.write(listPNG, name: "fb740-home-connect-iphone-\(themeName)\(sizeName)", to: directory)
                    try HostRender.write(cardsPNG, name: "fb740-home-connect-ipad-cards-\(themeName)\(sizeName)", to: directory)
                }
            }
        }
    }
}
#endif
