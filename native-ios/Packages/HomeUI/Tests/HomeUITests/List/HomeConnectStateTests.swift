import Foundation
import Inventory
import ShinModels
import XCTest
@testable import HomeUI

/// #740 point 1: Home says that a computer is connecting, and when it cannot be reached, which computer and why.
final class HomeConnectStateModelTests: XCTestCase {
    private let dns = TreeConnectNote(status: "Can't find mini.local", detail: "Are you on its network or VPN?")

    private func machine(_ connect: TreeConnectState?, connected: Bool = false) -> TreeMachine {
        var machine = HomeTestSupport.treeMachine("s1", "Mac mini", groups: [], connected: connected,
                                                  stateLabel: connected ? "1 tab · Connected" : "Not connected")
        machine.connect = connect
        return machine
    }

    private func dashboard(_ machine: TreeMachine) -> HomeListSnapshot {
        var input = HomeTestSupport.input(tree: ConversationTree(machines: [machine]))
        input.presentation = .dashboard
        input.cardMetrics = .dashboard(width: 1024)
        return HomeListSnapshot.build(input)
    }

    private func list(_ machine: TreeMachine) -> [HomeListItem] {
        HomeListSnapshot.build(HomeTestSupport.input(tree: ConversationTree(machines: [machine]))).allItems
    }

    func testComputerCardShowsConnecting() throws {
        let card = try XCTUnwrap(dashboard(machine(.connecting(nil))).allItems.first)
        XCTAssertEqual(card.kind, .computerCard)
        XCTAssertEqual(card.computer?.statusWord, HomeComputerHeaderData.connectingWord)
        XCTAssertEqual(card.computer?.isConnecting, true)
        XCTAssertEqual(card.computer?.detail, "")
        XCTAssertEqual(card.subtitle, "", "no action word while the connect runs")
        // A tap while it runs joins the same connect.
        XCTAssertEqual(card.selection, "connect:s1")
    }

    func testComputerCardNamesTheCauseWhileItRetries() throws {
        let card = try XCTUnwrap(dashboard(machine(.connecting(dns))).allItems.first)
        XCTAssertEqual(card.computer?.statusWord, "Can't find mini.local")
        XCTAssertEqual(card.computer?.detail, HomeComputerHeaderData.retryingWord)
        XCTAssertEqual(card.computer?.isConnecting, true)
        XCTAssertEqual(card.subtitle, "")
    }

    func testComputerCardNamesCauseAndOffersRetry() throws {
        let card = try XCTUnwrap(dashboard(machine(.failed(dns))).allItems.first)
        XCTAssertEqual(card.computer?.statusWord, "Can't find mini.local")
        XCTAssertEqual(card.computer?.detail, "Are you on its network or VPN?")
        XCTAssertEqual(card.computer?.tone, .danger)
        XCTAssertEqual(card.computer?.isConnecting, false)
        XCTAssertEqual(card.subtitle, "Retry")
        XCTAssertEqual(card.selection, "connect:s1")
    }

    func testAConnectedComputerIgnoresAnOldConnectState() {
        let header = homeComputerHeader(machine(.failed(dns), connected: true))
        XCTAssertEqual(header.statusWord, "1 tab · Connected")
        XCTAssertEqual(header.tone, .success)
        XCTAssertEqual(header.detail, "")
    }

    func testListHeaderShowsConnectingAndHasNoReconnectRow() throws {
        let items = list(machine(.connecting(nil)))
        let header = try XCTUnwrap(items.first { $0.id == "computer:s1" })
        XCTAssertEqual(header.subtitle, HomeComputerHeaderData.connectingWord)
        XCTAssertTrue(header.asksToConnect, "a tap joins the connect in flight")
        XCTAssertNil(items.first { $0.kind == .reconnect })
        XCTAssertNil(items.first { $0.id == "connect-note:s1" })
    }

    func testListHeaderNamesTheCauseWhileItRetries() throws {
        let items = list(machine(.connecting(dns)))
        XCTAssertEqual(items.first { $0.id == "computer:s1" }?.subtitle, "Can't find mini.local")
        XCTAssertEqual(items.first { $0.id == "connect-note:s1" }?.title, HomeComputerHeaderData.retryingWord)
        XCTAssertNil(items.first { $0.kind == .reconnect })
    }

    func testFailedListHeaderNamesCauseAndOffersRetry() throws {
        let items = list(machine(.failed(dns)))
        let header = try XCTUnwrap(items.first { $0.id == "computer:s1" })
        XCTAssertEqual(header.subtitle, "Can't find mini.local")
        XCTAssertEqual(header.computer?.tone, .danger)
        XCTAssertTrue(header.asksToConnect, "the header itself retries")
        XCTAssertEqual(items.first { $0.id == "connect-note:s1" }?.title, "Are you on its network or VPN?")
        XCTAssertEqual(items.first { $0.kind == .reconnect }?.title, "Retry")
        XCTAssertEqual(items.map(\.id).prefix(3), ["computer:s1", "connect-note:s1", "reconnect:s1"])
    }

    func testAComputerWithoutAConnectStateIsUnchanged() {
        let items = list(machine(nil))
        XCTAssertEqual(items.first { $0.id == "computer:s1" }?.subtitle, "Not connected")
        XCTAssertEqual(items.first { $0.kind == .reconnect }?.title, "Reconnect")
        XCTAssertNil(items.first { $0.id == "connect-note:s1" })
    }

    func testTreeMarksConnectStatesOnlyOnComputersThatAreNotConnected() {
        let offline = machine(nil)
        var online = HomeTestSupport.treeMachine("s2", "Studio", groups: [])
        online.connect = nil
        let tree = ConversationTree(machines: [offline, online])
            .markingConnect(["s1": .connecting(nil), "s2": .failed(dns)])
        XCTAssertEqual(tree.machines[0].connect, .connecting(nil))
        XCTAssertNil(tree.machines[1].connect)
    }
}
