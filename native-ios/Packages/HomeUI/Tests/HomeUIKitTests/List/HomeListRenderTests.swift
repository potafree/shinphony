import Foundation
#if canImport(UIKit)
import HostRender
import Inventory
import ShinDesign
import ShinModels
import UIKit
import XCTest
@testable import HomeUI

@MainActor
final class HomeListRenderTests: XCTestCase {

    func testNameFirstHomeRenders() throws {
        guard let output = HostRender.outputDirectory else { return }
        let targets: [RemoteSessionTarget] = [
            .init(manager: .hc, name: "t1", agent: "Codex", activity: "working", hcCoreId: "core", hcCreatedMs: 1, hcSpace: "Work", hcName: "Project"),
            .init(manager: .hc, name: "t2", agent: "Codex", activity: "blocked", hcCoreId: "core", hcCreatedMs: 2, hcSpace: "Work", hcName: "Project"),
            .init(manager: .hc, name: "t3", agent: "pi", activity: "done", hcCoreId: "core", hcCreatedMs: 3, hcSpace: "Work", hcName: "Remote"),
            .init(manager: .hc, name: "peer/t4", agent: "agy", activity: "working", hcCoreId: "core", hcCreatedMs: 4)
        ]
        let server = ServerProfile(id: "s", name: "Studio", host: "studio.example", port: 22, username: "dev")
        let tree = ConversationTree.build([.init(server: server, connected: true,
            open: [.init(id: "manual", title: "Pi — 研发", target: targets[2], hasCustomTitle: true)], discovered: targets)])
        for appearance in HostRender.Theme.allCases {
            let theme: ShinTheme = appearance == .dark ? .appDark : .appLight
            for (type, category) in [("default", UIContentSizeCategory.large), ("ax3", .accessibilityExtraLarge), ("ax5", .accessibilityExtraExtraExtraLarge)] {
                let vc = HomeListViewController(theme: theme)
                vc.apply(HomeListInput(tree: tree, now: Date(timeIntervalSince1970: 1_763_250_000), expandedMachines: ["s"]))
                let data = try HostRender.png(of: vc, size: HostRender.Device.iPhone.size, theme: appearance, contentSizeCategory: category)
                try HostRender.write(data, name: "pr2-home-\(appearance.rawValue)-\(type)", to: output)
            }
        }
    }


    private static var repoRoot: URL {
        var url = URL(fileURLWithPath: #filePath)
        while url.pathComponents.count > 1 {
            url.deleteLastPathComponent()
            if FileManager.default.fileExists(atPath: url.appendingPathComponent("fixtures/inventory").path) {
                return url
            }
        }
        return url
    }

    private func fixtureEntries() -> [AgentEntry] {
        let path = Self.repoRoot.appendingPathComponent("fixtures/inventory/all-states.json").path
        let data = try! Data(contentsOf: URL(fileURLWithPath: path))
        let inventory = AgentInventory.parse(data, hostId: "fixture-host")!
        return inventory.conversations.map {
            AgentEntry(conversation: $0, hostId: "fixture-host", hostName: "Mac mini", asOf: inventory.generatedAt)
        }
    }

    private func makeVC(theme: ShinTheme, entries: [AgentEntry], empty: Bool = false, single: Bool = false) -> HomeListViewController {
        let vc = HomeListViewController(theme: theme)
        if empty {
            vc.apply(HomeListInput(now: Date(timeIntervalSince1970: 1_763_250_000)))
        } else if single {
            vc.apply(HomeListInput(entries: Array(entries.prefix(3)), now: Date(timeIntervalSince1970: 1_763_250_000)))
        } else {
            let second = entries.prefix(3).map {
                AgentEntry(conversation: $0.conversation, hostId: "devbox", hostName: "devbox", asOf: $0.asOf)
            }
            vc.apply(HomeListInput(entries: entries + Array(second), now: Date(timeIntervalSince1970: 1_763_250_000), expandedMachines: ["fixture-host"]))
        }
        return vc
    }

    func testHostRenders12Combinations() throws {
        let entries = fixtureEntries()
        XCTAssertGreaterThan(entries.count, 5)
        let themes: [(String, ShinTheme, HostRender.Theme)] = [
            ("dark", .shinphonyDark, .dark),
            ("light", .solarizedLight, .light)
        ]
        var written = 0
        for (themeName, theme, hostTheme) in themes {
            for (label, category) in [("regular", UIContentSizeCategory.large), ("ax3", UIContentSizeCategory.accessibilityExtraExtraLarge)] {
                for device in [HostRender.Device.iPhone, HostRender.Device.iPad] {
                    let name = "nr45-home-\(device.name)-\(themeName)-\(label)"
                    let data = try HostRender.png(of: makeVC(theme: theme, entries: entries), size: device.size, theme: hostTheme, contentSizeCategory: category)
                    XCTAssertGreaterThan(data.count, 5000, name)
                    if let directory = HostRender.outputDirectory { try HostRender.write(data, name: name, to: directory); written += 1 }
                }
            }
            for (label, empty, single) in [("empty", true, false), ("single", false, true)] {
                let name = "nr45-home-\(label)-\(themeName)"
                let data = try HostRender.png(of: makeVC(theme: theme, entries: entries, empty: empty, single: single), size: HostRender.Device.iPhone.size, theme: hostTheme, contentSizeCategory: .large)
                XCTAssertGreaterThan(data.count, 3000, name)
                if let directory = HostRender.outputDirectory { try HostRender.write(data, name: name, to: directory); written += 1 }
            }
        }
        if HostRender.outputDirectory != nil { XCTAssertEqual(written, 12) }
    }

    /// NR-98c: a just-saved computer whose host key is not trusted yet, alone and beside a connected one.
    func testHostRendersTapToConnectComputer() throws {
        let fresh = MachineTreeInput(
            server: ServerProfile(id: "m3", name: "M3 Host", host: "127.0.0.1", port: 22, username: "bench"), connected: false)
        let studio = MachineTreeInput(
            server: ServerProfile(id: "studio", name: "Studio", host: "studio.local", port: 22, username: "me"),
            connected: true, open: [OpenConversation(id: "o1", title: "api")],
            discovered: [RemoteSessionTarget(manager: .tmux, name: "api", sessionId: "$1"),
                         RemoteSessionTarget(manager: .tmux, name: "logs", sessionId: "$2")])
        var written = 0
        for (themeName, theme, hostTheme) in [("dark", ShinTheme.shinphonyDark, HostRender.Theme.dark),
                                              ("light", ShinTheme.solarizedLight, HostRender.Theme.light)] {
            for (label, inputs) in [("alone", [fresh]), ("beside", [studio, fresh])] {
                let tree = ConversationTree.build(inputs).markingNeedsUser(["m3"])
                let vc = HomeListViewController(theme: theme)
                vc.apply(HomeListInput(tree: tree, now: Date(timeIntervalSince1970: 1_763_250_000),
                                       expandedMachines: Set(inputs.map(\.server.id))))
                let name = "nr98c-home-tap-to-connect-\(label)-\(themeName)"
                let data = try HostRender.png(of: vc, size: HostRender.Device.iPhone.size, theme: hostTheme, contentSizeCategory: .large)
                XCTAssertGreaterThan(data.count, 3000, name)
                if let directory = HostRender.outputDirectory { try HostRender.write(data, name: name, to: directory); written += 1 }
            }
        }
        if HostRender.outputDirectory != nil { XCTAssertEqual(written, 4) }
    }
}
#endif
