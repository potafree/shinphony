import Foundation
#if canImport(UIKit)
import HostRender
import Inventory
import ShinDesign
import ShinModels
import UIKit
import XCTest
@testable import HomeUI

/// #748 (TF 228): expansion is the person's state, owned by the list. Every render (a read, a connect state, a
/// live update) used to reset it, so a computer collapsed by hand popped open again and the list jumped. These
/// tests drive the controller the way the coordinator does: `render()` builds a fresh input with no expansion.
@MainActor
final class HomeListExpansionTests: XCTestCase {
    static let now = Date(timeIntervalSince1970: 1_763_200_000)

    private func conversation(_ id: String, helpers: [TreeConversation] = []) -> TreeConversation {
        TreeConversation(id: id, title: id, activity: "working", helpers: helpers)
    }

    private func machine(_ id: String, conversationId: String? = nil, helpers: [TreeConversation] = []) -> TreeMachine {
        let conversationId = conversationId ?? "\(id)-t1"
        return TreeMachine(
            server: ServerProfile(id: id, name: id, host: "\(id).local", port: 22, username: "me"),
            connected: true, stateLabel: "Connected",
            groups: [TreeGroup(id: "\(id)-g", label: "shinphony", kind: .hcSpace,
                               conversations: [conversation(conversationId, helpers: helpers)])])
    }

    private func makeTree(_ ids: [String] = ["s1", "s2"]) -> ConversationTree {
        ConversationTree(machines: ids.map { machine($0) })
    }

    /// What the coordinator hands the list on a render: the machines and nothing about expansion (#748).
    private func render(tree: ConversationTree? = nil) -> HomeListInput {
        HomeListInput(tree: tree ?? makeTree(), now: Self.now)
    }

    /// The coordinator on the first render of a fresh install: every saved computer passed expanded.
    private func firstRender(_ ids: [String] = ["s1", "s2"]) -> HomeListInput {
        HomeListInput(tree: makeTree(ids), now: Self.now, expandedMachines: Set(ids))
    }

    private func select(_ vc: HomeListViewController, _ itemId: String) {
        guard let section = vc.snapshot.sections.firstIndex(where: { $0.items.contains { $0.id == itemId } }),
              let item = vc.snapshot.sections[section].items.lastIndex(where: { $0.id == itemId }) else {
            return XCTFail("no row \(itemId) in \(vc.snapshot.itemIds)")
        }
        vc.selectItem(atSection: section, item: item)
    }

    func testCollapsedComputerStaysCollapsedAcrossApply() {
        let vc = HomeListViewController(theme: .shinphonyDark)
        vc.apply(firstRender())
        select(vc, "computer:s1")
        XCTAssertEqual(vc.currentInput.expandedMachines, ["s2"])
        for _ in 0..<10 { vc.apply(render()) }
        XCTAssertEqual(vc.currentInput.expandedMachines, ["s2"], "collapse must survive every render")
        XCTAssertFalse(vc.snapshot.itemIds.contains { $0.hasPrefix("tree:s1/") })
        XCTAssertTrue(vc.snapshot.itemIds.contains { $0.hasPrefix("tree:s2/") })
    }

    func testCollapsedGroupStaysCollapsedAcrossApply() {
        let vc = HomeListViewController(theme: .shinphonyDark)
        vc.apply(firstRender())
        select(vc, "group:s1/s1-g")
        XCTAssertTrue(vc.currentInput.collapsedGroups.contains("s1-g"))
        for _ in 0..<10 { vc.apply(render()) }
        XCTAssertTrue(vc.currentInput.collapsedGroups.contains("s1-g"), "group collapse must survive every render")
        XCTAssertFalse(vc.snapshot.itemIds.contains("tree:s1/s1-g/s1-t1"))
    }

    func testExpandedHelpersSurviveApply() {
        let machine = machine("s1", helpers: [TreeConversation(id: "h1", title: "helper", activity: "working")])
        let tree = ConversationTree(machines: [machine])
        let vc = HomeListViewController(theme: .shinphonyDark)
        vc.apply(HomeListInput(tree: tree, now: Self.now, expandedMachines: ["s1"]))
        select(vc, "tree:s1/s1-g/helpers:s1-t1")
        XCTAssertEqual(vc.currentInput.expandedHelpers, ["s1-t1"])
        for _ in 0..<10 { vc.apply(render(tree: tree)) }
        XCTAssertEqual(vc.currentInput.expandedHelpers, ["s1-t1"], "helpers must survive every render")
        XCTAssertTrue(vc.snapshot.itemIds.contains("tree:s1/s1-g/helper:h1"))
    }

    func testNewComputerAppearsExpanded() {
        let vc = HomeListViewController(theme: .shinphonyDark)
        vc.apply(firstRender(["s1"]))
        XCTAssertEqual(vc.currentInput.expandedMachines, ["s1"])
        vc.apply(render())   // s2 arrives
        XCTAssertEqual(vc.currentInput.expandedMachines, ["s1", "s2"], "a computer the list has never seen starts expanded")
    }

    func testRemovedComputerIsForgotten() {
        let vc = HomeListViewController(theme: .shinphonyDark)
        vc.apply(firstRender())
        select(vc, "computer:s2")
        XCTAssertEqual(vc.currentInput.expandedMachines, ["s1"])
        vc.apply(render(tree: makeTree(["s1"])))
        XCTAssertEqual(vc.currentInput.expandedMachines, ["s1"], "a removed computer drops out")
        vc.apply(render())
        XCTAssertEqual(vc.currentInput.expandedMachines, ["s1", "s2"], "a computer that comes back is new again")
    }

    func testCollapseReportsTheCollapsedSet() {
        let vc = HomeListViewController(theme: .shinphonyDark)
        var reported: [Set<String>] = []
        vc.onCollapsedMachinesChanged = { reported.append($0) }
        vc.apply(firstRender())
        select(vc, "computer:s1")
        XCTAssertEqual(reported.last, ["s1"])
        select(vc, "computer:s2")
        XCTAssertEqual(reported.last, ["s1", "s2"])
    }

    /// After migration the app reads the Dart value and hands it in on the first apply; a computer the stored
    /// value omits starts folded, and that state then sticks.
    func testDartSeedIsUsedOnFirstLaunch() {
        let vc = HomeListViewController(theme: .shinphonyDark)
        vc.apply(HomeListInput(tree: makeTree(), now: Self.now, expandedMachines: ["s1"]))
        XCTAssertEqual(vc.currentInput.expandedMachines, ["s1"])
        XCTAssertFalse(vc.snapshot.itemIds.contains { $0.hasPrefix("tree:s2/") })
        for _ in 0..<10 { vc.apply(render()) }
        XCTAssertEqual(vc.currentInput.expandedMachines, ["s1"])
    }
}

/// #748 Tier A: the iPhone list, dark and light, with one computer expanded and one collapsed.
@MainActor
final class HomeListExpansionRenderTests: XCTestCase {
    private static let now = Date(timeIntervalSince1970: 1_763_200_000)

    private func tree() -> ConversationTree {
        func machine(_ id: String, name: String) -> TreeMachine {
            TreeMachine(
                server: ServerProfile(id: id, name: name, host: "\(id).local", port: 22, username: "me"),
                connected: true, stateLabel: "Connected",
                groups: [TreeGroup(id: "\(id)-g", label: "shinphony", kind: .hcSpace, conversations: [
                    TreeConversation(id: "\(id)-t1", title: "Wait for the release notes", activity: "working")])])
        }
        return ConversationTree(machines: [machine("s1", name: "Mac mini"), machine("s2", name: "Studio")])
    }

    func testHostRendersOneCollapsedOneExpanded() throws {
        var written = 0
        for (name, theme, hostTheme) in [("dark", ShinTheme.shinphonyDark, HostRender.Theme.dark),
                                         ("light", ShinTheme.solarizedLight, HostRender.Theme.light)] {
            let vc = HomeListViewController(theme: theme)
            vc.apply(HomeListInput(tree: tree(), now: Self.now, expandedMachines: ["s1"]))
            let data = try HostRender.png(of: vc, size: HostRender.Device.iPhone.size, theme: hostTheme,
                                          contentSizeCategory: .large)
            XCTAssertGreaterThan(data.count, 3000, name)
            if let directory = HostRender.outputDirectory {
                try HostRender.write(data, name: "748-home-expansion-iphone-\(name)", to: directory)
                written += 1
            }
        }
        if HostRender.outputDirectory != nil { XCTAssertEqual(written, 2) }
    }
}
#endif
