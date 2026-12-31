import Foundation
import ShinModels
import XCTest
@testable import ShinStore

final class StoresPortTests: XCTestCase {
    func testNewInstallationsStartWithNoServers() async throws {
        let backend = InMemoryDefaultsBackend()
        let store = DefaultsStore(backend: backend)
        let read = await store.read(DefaultsKeys.serverProfiles)
        let report = await store.migrationRead()
        let keys = await backend.storedKeys()
        XCTAssertEqual(read, .absent)
        XCTAssertEqual(report.result(for: .u01).status, .absent)
        XCTAssertTrue(keys.isEmpty)
    }

    func testLoadingNeverRewritesAUserOwnedLegacyLookingServer() async throws {
        let backend = InMemoryDefaultsBackend()
        let store = DefaultsStore(backend: backend)
        let receipt = await store.migrationRead().receipt
        let oldDefault = ServerProfile(
            id: "old-default", name: "Local Test SSH", host: "127.0.0.1", port: 22222, username: "",
            authMethod: .sshKey, identityFile: "/tmp/old_key", workspacePath: "/tmp/old_workspace"
        )
        let custom = ServerProfile(id: "custom", name: "Custom", host: "custom.example", port: 2200, username: "deploy")
        try await store.write([oldDefault, custom], to: DefaultsKeys.serverProfiles, receipt: receipt)
        let stored = await backend.value(forKey: DefaultsKeys.serverProfiles.storedName)
        let writes = await backend.mutationCount

        let loadedRead = await store.read(DefaultsKeys.serverProfiles).value
        let loaded = try XCTUnwrap(loadedRead)
        let reloadedRead = await DefaultsStore(backend: backend).read(DefaultsKeys.serverProfiles).value
        let reloaded = try XCTUnwrap(reloadedRead)

        XCTAssertEqual(loaded.map(\.id), ["old-default", "custom"])
        XCTAssertEqual(loaded.first, oldDefault)
        XCTAssertEqual(loaded.last?.name, "Custom")
        XCTAssertEqual(reloaded.first, oldDefault)
        let writesAfter = await backend.mutationCount
        let storedAfter = await backend.value(forKey: DefaultsKeys.serverProfiles.storedName)
        XCTAssertEqual(writesAfter, writes)
        XCTAssertEqual(storedAfter, stored)
    }

    func testDamagedProfileDataIsReportedAndRetained() async throws {
        for damaged in ["{broken", "{}", "[null]", "[{\"id\":\"ok\"},42]"] {
            let backend = InMemoryDefaultsBackend(values: [DefaultsKeys.serverProfiles.storedName: .string(damaged)])
            let store = DefaultsStore(backend: backend)
            let read = await store.read(DefaultsKeys.serverProfiles)
            let report = await store.migrationRead()
            XCTAssertEqual(read.status, .unreadable, damaged)
            XCTAssertEqual(report.result(for: .u01).status, .unreadable, damaged)
            let stored = await backend.value(forKey: DefaultsKeys.serverProfiles.storedName)
            XCTAssertEqual(stored, .string(damaged))
        }
    }

    func testKnownHostsLoadTheOriginalFingerprintField() async throws {
        let legacy = #"[{"host":"example.com","port":2222,"fingerprintSHA256":"SHA256:abc123","trustedAt":"2026-05-28T00:00:00.000Z"}]"#
        let store = DefaultsStore(backend: InMemoryDefaultsBackend(values: [DefaultsKeys.knownHosts.storedName: .string(legacy)]))
        let entriesRead = await store.read(DefaultsKeys.knownHosts).value
        let entries = try XCTUnwrap(entriesRead)
        XCTAssertEqual(entries.count, 1)
        XCTAssertEqual(entries.first?.host, "example.com")
        XCTAssertEqual(entries.first?.port, 2222)
        XCTAssertEqual(entries.first?.fingerprint, "SHA256:abc123")
        XCTAssertEqual(entries.first?.trustedAt, "2026-05-28T00:00:00.000Z")
    }

    func testCustomActionsPersistAllRunnableActionKinds() async throws {
        let store = DefaultsStore(backend: InMemoryDefaultsBackend())
        let receipt = await store.migrationRead().receipt
        let macro = TerminalCustomAction(id: "macro", label: "Deploy", text: "make deploy", appendEnter: true)
        let shortcut = TerminalCustomAction(
            id: "shortcut", label: "Reverse search", kind: .shortcut,
            shortcutKey: .r, shortcutModifiers: TerminalShortcutModifiers(control: true)
        )
        let paste = TerminalCustomAction(id: "paste", label: "Paste token", kind: .paste)
        let emptyMacro = TerminalCustomAction(label: "Empty", text: "")
        try await store.write([macro, shortcut, paste, emptyMacro], to: DefaultsKeys.terminalCustomActions, receipt: receipt)
        let loaded = await store.read(DefaultsKeys.terminalCustomActions)
        XCTAssertEqual(loaded, .ok([macro, shortcut, paste]))
    }

    func testCustomActionsCapToTheOriginalLimit() async throws {
        let store = DefaultsStore(backend: InMemoryDefaultsBackend())
        let receipt = await store.migrationRead().receipt
        let actions = (0..<(TerminalCustomAction.maxCustomActions + 5)).map {
            TerminalCustomAction(label: "Macro \($0)", text: "echo \($0)")
        }
        try await store.write(actions, to: DefaultsKeys.terminalCustomActions, receipt: receipt)
        let loadedRead = await store.read(DefaultsKeys.terminalCustomActions).value
        let loaded = try XCTUnwrap(loadedRead)
        XCTAssertEqual(loaded.count, TerminalCustomAction.maxCustomActions)
    }

    func testFilesRootHistoryPreservesWhitespaceIdentitiesAndBoundsRoots() async throws {
        let store = DefaultsStore(backend: InMemoryDefaultsBackend())
        let receipt = await store.migrationRead().receipt
        let history = FilesRootHistory(rootsByServer: [
            "server-a": [" /srv/current/ ", "/srv/current", ".", "/srv/one/", "/srv/two", "/srv/three", "/srv/four", "/srv/five"],
            "server-b": [#"C:\Users\tester\repo\"#, #"C:\Users\tester\repo"#],
            "": ["/ignored"],
        ])
        try await store.write(history, to: DefaultsKeys.filesRootHistory, receipt: receipt)
        let loadedRead = await store.read(DefaultsKeys.filesRootHistory).value
        let loaded = try XCTUnwrap(loadedRead)
        XCTAssertEqual(loaded.rootsByServer, [
            "server-a": [" /srv/current/ ", "/srv/current", ".", "/srv/one", "/srv/two", "/srv/three"],
            "server-b": [#"C:\Users\tester\repo"#],
        ])
    }

    func testFilesRootHistoryMalformedDataIsUnreadableAndKept() async throws {
        let backend = InMemoryDefaultsBackend(values: [DefaultsKeys.filesRootHistory.storedName: .string("{not valid json")])
        let read = await DefaultsStore(backend: backend).read(DefaultsKeys.filesRootHistory)
        XCTAssertEqual(read.status, .unreadable)
        XCTAssertNil(read.value)
        let stored = await backend.value(forKey: DefaultsKeys.filesRootHistory.storedName)
        XCTAssertEqual(stored, .string("{not valid json"))
    }
}
