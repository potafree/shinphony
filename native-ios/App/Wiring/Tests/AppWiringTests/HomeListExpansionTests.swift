import Foundation
import AppCore
import AppWiring
import HomeUI
import Inventory
import ShinModels
import ShinStore
import XCTest

/// #748: the app persists Home's collapsed computers in the Dart u27 key `conversationTree.collapsedGroups` as
/// `machine:<id>` entries and seeds the list from it on the first apply. The live state is the list's
/// (`HomeExpansion`); this is the stored copy. `conversationTree.expandedMachines` is never written.
@MainActor
final class HomeListExpansionTests: XCTestCase {
    private let studio = ServerProfile(id: "s1", name: "Studio", host: "studio.example", port: 22, username: "me")
    private let lab = ServerProfile(id: "s2", name: "Lab", host: "lab.example", port: 22, username: "me")

    private func tree() -> ConversationTree {
        HomeTree.build(servers: [studio, lab], snapshot: RegistrySnapshot(), discovered: [:])
    }

    private func store(_ backend: any DefaultsBackend) -> DefaultsCollapsedGroupsStore {
        DefaultsCollapsedGroupsStore(store: DefaultsStore(backend: backend))
    }

    func testCollapsePersistsAsMachineEntryInCollapsedGroups() async {
        XCTAssertEqual(DefaultsKeys.collapsedGroups.name, "conversationTree.collapsedGroups")
        let backend = InMemoryDefaultsBackend()
        let model = HomeExpansionModel(store: store(backend))
        await model.load()
        model.update(["s2"])   // the person collapsed s2
        await model.flush()
        let stored = await backend.value(forKey: "flutter.conversationTree.collapsedGroups")
        XCTAssertEqual(stored, .stringList(["machine:s2"]))
        let expandedMachines = await backend.value(forKey: "flutter.conversationTree.expandedMachines")
        XCTAssertNil(expandedMachines, "expandedMachines belongs to the switcher, not this change")

        let reloaded = HomeExpansionModel(store: store(backend))
        await reloaded.load()
        XCTAssertEqual(reloaded.collapsedMachines, ["s2"])
        XCTAssertEqual(reloaded.seed(serverIds: ["s1", "s2"]), ["s1"])
    }

    func testDartMachineCollapseSeedsFirstLaunch() async {
        let backend = InMemoryDefaultsBackend(values: [
            "flutter.conversationTree.collapsedGroups": .stringList(["machine:s1"]),
        ])
        let model = HomeExpansionModel(store: store(backend))
        await model.load()
        XCTAssertEqual(model.collapsedMachines, ["s1"])
        XCTAssertEqual(model.seed(serverIds: ["s1", "s2"]), ["s2"], "machine:s1 is folded, s2 (unlisted) is expanded")
    }

    func testOtherCollapsedGroupEntriesArePreserved() async {
        let backend = InMemoryDefaultsBackend(values: [
            "flutter.conversationTree.collapsedGroups": .stringList(["g1", "machine:s1", "g2"]),
        ])
        let model = HomeExpansionModel(store: store(backend))
        await model.load()
        model.update(["s2"])   // s1 re-expanded, s2 collapsed
        await model.flush()
        let stored = await backend.value(forKey: "flutter.conversationTree.collapsedGroups")
        XCTAssertEqual(stored, .stringList(["g1", "g2", "machine:s2"]),
                       "the group entries keep their bytes and order; only machine: entries change")
    }

    func testAbsentKeyMeansAllExpanded() async {
        let model = HomeExpansionModel(store: store(InMemoryDefaultsBackend()))
        await model.load()
        XCTAssertEqual(model.collapsedMachines, [])
        XCTAssertEqual(model.seed(serverIds: ["s1", "s2"]), ["s1", "s2"])
    }

    /// The coordinator builds one input per render and hands the list the same seed each time; the list keeps the
    /// person's state, so two renders after a collapse leave it collapsed.
    func testRenderTwiceAfterToggleKeepsTheToggle() {
        var expansion = HomeExpansion()
        let seed: Set<String> = ["s1", "s2"]
        expansion.merge(HomeListInput(tree: tree(), now: Date(timeIntervalSince1970: 1_763_200_000), expandedMachines: seed))
        expansion.setExpanded("s1", false)
        XCTAssertEqual(expansion.expandedMachines, ["s2"])
        XCTAssertEqual(expansion.collapsedMachines, ["s1"])
        for _ in 0..<2 {
            expansion.merge(HomeListInput(tree: tree(), now: Date(timeIntervalSince1970: 1_763_200_000), expandedMachines: seed))
        }
        XCTAssertEqual(expansion.expandedMachines, ["s2"], "render() must not re-expand")
    }
}
