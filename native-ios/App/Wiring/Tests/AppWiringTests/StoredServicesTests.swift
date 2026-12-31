import AppCore
import AppWiring
import ShinKit
import ShinModels
import ShinStore
import XCTest

final class StoredServicesTests: XCTestCase {
    private let server = ServerProfile(id: "s1", name: "Studio", host: "studio.example", port: 22, username: "me")

    private func store(_ values: [String: DefaultsValue] = [:]) -> DefaultsStore {
        DefaultsStore(backend: InMemoryDefaultsBackend(values: values))
    }

    func testSavedServersAreReadFromTheStore() async throws {
        let store = store()
        let receipt = await store.migrationRead().receipt
        try await store.write([server], to: DefaultsKeys.serverProfiles, receipt: receipt)
        let servers = await StoredServerCatalog(store: store).servers()
        XCTAssertEqual(servers?.map(\.id), ["s1"])
    }

    func testNoSavedServersIsAnEmptyListNotUnknown() async {
        let servers = await StoredServerCatalog(store: store()).servers()
        XCTAssertEqual(servers?.count, 0)
    }

    func testUnreadableServersAreUnknownToTheRegistry() async {
        let store = store(["flutter.shinphony.serverProfiles.v1": .int(7)])
        let servers = await StoredServerCatalog(store: store).servers()
        XCTAssertNil(servers)
    }

    func testLoadExitsTheStartupSpinnerWhenASettingsStoreFails() async {
        let store = store(["flutter.shinphony.serverProfiles.v1": .int(7)])
        let home = await StoredServerCatalog(store: store).homeRead()
        XCTAssertEqual(home, .unreadable)
        XCTAssertFalse(home.isLoading)
    }

    func testTheWorkspaceRoundTrips() async {
        let store = store()
        let receipt = await store.migrationRead().receipt
        let workspace = StoredWorkspace(store: store, receipt: receipt)
        let before = await workspace.loadWorkspace()
        XCTAssertNil(before)
        await workspace.saveWorkspace(TerminalWorkspaceLayout(activeSessionId: "a"))
        let after = await workspace.loadWorkspace()
        XCTAssertEqual(after?.activeSessionId, "a")
    }

    func testBackgroundSettingsFallBackToTheDefaults() async {
        let settings = await StoredBackgroundSettings(store: store()).backgroundSettings()
        XCTAssertEqual(settings, BackgroundKeepAliveSettings())
    }

    func testMultiplexerAccessAnswersItsFixedValueFirst() async {
        let access = FixedMultiplexerAccess(.yes)
        let current = await access.current()
        XCTAssertEqual(current, .yes)
        var iterator = await access.changes().makeAsyncIterator()
        let first = await iterator.next()
        XCTAssertEqual(first, .yes)
    }
}
