import Foundation
import ShinModels
import XCTest
@testable import ShinStore

final class ShintermLegacyDefaultsTests: XCTestCase {
    private func setUp(_ values: [String: DefaultsValue]) async -> (ShintermLegacyDefaults, InMemoryDefaultsBackend, MigrationReceipt, DefaultsStore) {
        let backend = InMemoryDefaultsBackend(values: values)
        let store = DefaultsStore(backend: backend)
        let receipt = await store.migrationRead().receipt
        return (ShintermLegacyDefaults(store: store, backend: backend), backend, receipt, store)
    }

    private func data(_ json: String) -> DefaultsValue {
        .data(Data(json.utf8))
    }

    static let legacyProfiles = """
    [{"id":"legacy-target","name":"Legacy Target","host":"target.example","port":2200,"username":"deploy",\
    "authMethod":"sshKey","identityFile":"~/.ssh/id_ed25519","identityKeyID":"stored-key","workspacePath":"/srv/app",\
    "tmuxPrefix":"ctrl+a","moshSettings":{"udpHost":"udp.example","portRangeStart":60010,"portRangeEnd":60020},\
    "jumpChain":[{"id":"legacy-jump","name":"Bastion","host":"jump.example","port":2222,"username":"ops",\
    "identityFile":"~/.ssh/jump","identityKeyID":"jump-key"}]}]
    """

    func testServerProfileStoreMigratesOriginalServerProfileData() async throws {
        let (legacy, backend, receipt, store) = await setUp(["shinterm.serverProfiles.v1": data(Self.legacyProfiles)])

        let migrated = try await legacy.serverProfiles(receipt: receipt)

        let target = try XCTUnwrap(migrated.value?.first)
        XCTAssertEqual(migrated.value?.count, 1)
        XCTAssertEqual(target.id, "legacy-target")
        XCTAssertEqual(target.name, "Legacy Target")
        XCTAssertEqual(target.host, "target.example")
        XCTAssertEqual(target.port, 2200)
        XCTAssertEqual(target.username, "deploy")
        XCTAssertEqual(target.authMethod, .sshKey)
        XCTAssertEqual(target.identityFile, "~/.ssh/id_ed25519")
        XCTAssertEqual(target.identityKeyId, "stored-key")
        XCTAssertEqual(target.workspacePath, "/srv/app")
        XCTAssertEqual(target.tmuxPrefix, "ctrl+a")
        XCTAssertEqual(target.moshSettings?.udpHost, "udp.example")
        XCTAssertEqual(target.moshSettings?.portRangeStart, 60010)
        XCTAssertEqual(target.moshSettings?.portRangeEnd, 60020)
        XCTAssertEqual(target.jumpChain.first?.id, "legacy-jump")
        XCTAssertEqual(target.jumpChain.first?.identityKeyId, "jump-key")
        let copied = await backend.value(forKey: DefaultsKeys.serverProfiles.storedName)
        XCTAssertNotNil(copied)

        await backend.set(data("[]"), forKey: "shinterm.serverProfiles.v1", receipt: receipt)
        let second = try await legacy.serverProfiles(receipt: receipt)
        XCTAssertEqual(second.value?.first?.identityKeyId, "stored-key")
        let direct = await store.read(DefaultsKeys.serverProfiles)
        XCTAssertEqual(direct.value?.first?.id, "legacy-target")
    }

    func testTheLegacyDefaultsKeyIsNeverDeleted() async throws {
        let (legacy, backend, receipt, _) = await setUp([
            "shinterm.serverProfiles.v1": data(Self.legacyProfiles),
            "shinterm.sshKeys.v1": data(#"[{"id":"legacy-key","name":"Legacy Key","createdAt":86400.0}]"#),
        ])

        _ = try await legacy.serverProfiles(receipt: receipt)
        _ = try await legacy.sshKeys(receipt: receipt)
        _ = try await legacy.serverProfiles(receipt: receipt)

        let profiles = await backend.value(forKey: "shinterm.serverProfiles.v1")
        let keys = await backend.value(forKey: "shinterm.sshKeys.v1")
        XCTAssertEqual(profiles, data(Self.legacyProfiles))
        XCTAssertEqual(keys, data(#"[{"id":"legacy-key","name":"Legacy Key","createdAt":86400.0}]"#))
        let snapshot = await backend.snapshot()
        XCTAssertEqual(Set(snapshot.keys), [
            "shinterm.serverProfiles.v1", "shinterm.sshKeys.v1",
            DefaultsKeys.serverProfiles.storedName, DefaultsKeys.sshKeys.storedName,
        ])
    }

    func testSshKeyMetadataStoreMigratesOriginalSshKeyMetadata() async throws {
        let (legacy, backend, receipt, _) = await setUp([
            "shinterm.sshKeys.v1": data(#"[{"id":"legacy-key","name":"Legacy Key","createdAt":86400.0,"comment":"prod"}]"#),
        ])

        let keys = try await legacy.sshKeys(receipt: receipt)

        let key = try XCTUnwrap(keys.value?.first)
        XCTAssertEqual(keys.value?.count, 1)
        XCTAssertEqual(key.id, "legacy-key")
        XCTAssertEqual(key.name, "Legacy Key")
        XCTAssertEqual(key.comment, "prod")
        XCTAssertEqual(key.createdAt, Date(timeIntervalSinceReferenceDate: 86_400))
        let copied = await backend.value(forKey: DefaultsKeys.sshKeys.storedName)
        XCTAssertNotNil(copied)
    }

    func testSshKeyCreatedAtFractionalReferenceSecondsMigrateWithoutWorkaround() async throws {
        // FU-391: the fractional Shinterm number must reach StoredSshKey as a reference
        // date through the lexical parser, with no ShintermDates text adaptation.
        let (legacy, _, receipt, _) = await setUp([
            "shinterm.sshKeys.v1": data(#"[{"id":"legacy-key","name":"Legacy Key","createdAt":725000000.5}]"#),
        ])

        let keys = try await legacy.sshKeys(receipt: receipt)

        let key = try XCTUnwrap(keys.value?.first)
        XCTAssertEqual(key.createdAt.timeIntervalSince1970, 978307200 + 725000000.5, accuracy: 0.001)
    }

    func testMalformedLegacySshKeysAreUnreadableAndNotCopied() async throws {
        let (legacy, backend, receipt, _) = await setUp([
            "shinterm.sshKeys.v1": data(#"[{"id":"legacy-key","createdAt":}]"#),
        ])

        let keys = try await legacy.sshKeys(receipt: receipt)

        XCTAssertEqual(keys.status, .unreadable)
        let copied = await backend.value(forKey: DefaultsKeys.sshKeys.storedName)
        XCTAssertNil(copied)
    }

    func testBackgroundKeepAliveSettingsMigrateOriginalKeys() async throws {
        let (legacy, backend, receipt, _) = await setUp([
            "shinterm.backgroundTerminalStrategy": .string("readAndDiscard"),
            "shinterm.backgroundKeepAliveScope": .string("all"),
            "shinterm.backgroundKeepAliveNotification": .bool(true),
        ])

        let settings = try await legacy.backgroundKeepAlive(receipt: receipt)

        XCTAssertEqual(settings.value?.strategy, .readAndDiscard)
        XCTAssertEqual(settings.value?.scope, .all)
        XCTAssertEqual(settings.value?.notificationsEnabled, true)
        guard case let .string(stored)? = await backend.value(forKey: DefaultsKeys.backgroundKeepAliveSettings.storedName) else {
            return XCTFail("settings were not copied to the new key")
        }
        let object = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(stored.utf8)) as? NSDictionary)
        XCTAssertEqual(object, [
            "strategy": "readAndDiscard",
            "scope": "all",
            "notificationsEnabled": true,
            "reconnectOnReturn": true,
        ] as NSDictionary)
    }

    func testTerminalStoresMigrateOriginalQuickKeys() async throws {
        let quickKeys = #"""
        [{"id":"tmux","label":"tmux","action":{"sequence":{"_0":"\u0002["}}},
         {"id":"ctrl-c","label":"Ctrl+C","action":{"control":{"_0":"C"}}},
         {"id":"paste","label":"Paste","action":{"paste":{}}},
         {"id":"deploy","label":"Deploy","action":{"text":{"_0":"make deploy"}}},
         {"id":"search","label":"Search","action":{"control":{"_0":"R"}}}]
        """#
        let (legacy, _, receipt, _) = await setUp(["shinterm.quickKeys.v1": .string(quickKeys)])

        let actions = try await legacy.accessoryActions(receipt: receipt)
        let custom = try await legacy.customActions(receipt: receipt)

        let active = try XCTUnwrap(actions)
        for action in [TerminalAccessoryAction.tmux, .pageUp, .pageDown, .ctrlC, .paste] {
            XCTAssertTrue(active.contains(action), "\(action)")
        }
        let customActions = try XCTUnwrap(custom)
        XCTAssertEqual(customActions.count, 2)
        XCTAssertEqual(customActions.first?.label, "Deploy")
        XCTAssertEqual(customActions.first?.inputText, "make deploy")
        XCTAssertEqual(customActions.last?.label, "Search")
        XCTAssertEqual(customActions.last?.kind, .shortcut)
        XCTAssertEqual(customActions.last?.inputText, "\u{12}")
    }

    func testTerminalStoresMigrateOriginalAccessoryProfile() async throws {
        let profile = """
        {"activeItems":[{"system":{"_0":"escape"}},{"system":{"_0":"ctrlD"}},{"system":{"_0":"commandModifier"}},\
        {"custom":{"_0":"deploy"}},{"custom":{"_0":"reverse"}}],
        "customActions":[
        {"id":"reverse","title":"Reverse Search","kind":"shortcut","commandContent":"","commandSendMode":"insert",\
        "shortcutKey":"r","shortcutModifiers":{"control":true,"alternate":false,"command":false,"shift":false},"updatedAt":100.0},
        {"id":"deleted","title":"Deleted","kind":"command","commandContent":"rm -rf build","commandSendMode":"insert",\
        "shortcutKey":"a","shortcutModifiers":{},"updatedAt":300.0,"deletedAt":301.0},
        {"id":"hidden","title":"Hidden","kind":"command","commandContent":"echo hidden","commandSendMode":"insert",\
        "shortcutKey":"a","shortcutModifiers":{},"updatedAt":400.0},
        {"id":"deploy","title":"Deploy","kind":"command","commandContent":"make deploy","commandSendMode":"insertAndEnter",\
        "shortcutKey":"a","shortcutModifiers":{},"updatedAt":200.0}]}
        """
        let (legacy, backend, receipt, _) = await setUp(["shinterm.terminalAccessoryProfile.v1": data(profile)])

        let actions = try await legacy.accessoryActions(receipt: receipt)
        let custom = try await legacy.customActions(receipt: receipt)

        XCTAssertEqual(actions, [.escape, .ctrlD, .commandModifier])
        let customActions = try XCTUnwrap(custom)
        XCTAssertEqual(customActions.count, 2)
        XCTAssertEqual(customActions.first?.label, "Deploy")
        XCTAssertEqual(customActions.first?.inputText, "make deploy\r")
        XCTAssertEqual(customActions.last?.label, "Reverse Search")
        XCTAssertEqual(customActions.last?.kind, .shortcut)
        XCTAssertEqual(customActions.last?.inputText, "\u{12}")
        XCTAssertFalse(customActions.map(\.label).contains("Hidden"))
        let stored = await backend.value(forKey: DefaultsKeys.terminalAccessoryActions.storedName)
        XCTAssertEqual(stored, .stringList(["escape", "ctrlD", "commandModifier"]))
        let legacyProfile = await backend.value(forKey: "shinterm.terminalAccessoryProfile.v1")
        XCTAssertEqual(legacyProfile, data(profile))
    }

    func testANewKeyThatIsPresentIgnoresTheLegacyKey() async throws {
        let current = #"[{"id":"current","name":"Current","host":"192.0.2.10","port":22,"username":"alex"}]"#
        let (legacy, _, receipt, _) = await setUp([
            DefaultsKeys.serverProfiles.storedName: .string(current),
            "shinterm.serverProfiles.v1": data(Self.legacyProfiles),
        ])

        let read = try await legacy.serverProfiles(receipt: receipt)

        XCTAssertEqual(read.value?.map(\.id), ["current"])
    }
}
