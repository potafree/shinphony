import Foundation
import ShinModels
import ShinStore
import XCTest
@testable import ShinPairing

let publishedHelperHash = String(repeating: "a", count: 64)

/// The Hook trust side (NR-60) as the Dart recovery fixture models it: a helper already verified on this phone runs
/// without the CDN; anything else needs the signed catalog, which `cdnOffline` takes away. An unsafe helper is never
/// run on a receipt alone.
actor FakeHookPreparer: VerifiedHookPreparer {
    private(set) var ledger: Set<String> = []
    private(set) var downloads = 0
    private(set) var prepared = 0
    var cdnOffline = false
    var safe = true

    func setCdnOffline(_ value: Bool) { cdnOffline = value }
    func setSafe(_ value: Bool) { safe = value }
    func trust(_ hash: String) { ledger.insert(hash) }

    func knowsVerifiedHelperHash(_ hash: String) -> Bool { ledger.contains(hash) }

    func prepare(_ connection: any DeviceKeyRouteConnection, previouslyVerifiedHash: String?) throws -> VerifiedHook {
        prepared += 1
        if let previouslyVerifiedHash, safe {
            return VerifiedHook(runner: connection.hook, helperHash: previouslyVerifiedHash)
        }
        if cdnOffline { throw URLError(.notConnectedToInternet) }
        downloads += 1
        ledger.insert(publishedHelperHash)
        safe = true
        return VerifiedHook(runner: connection.hook, helperHash: publishedHelperHash)
    }
}

/// The ShinNotify relay client behind `RelayHostRevoking`.
actor FakeRelay: RelayHostRevoking {
    private(set) var revoked: [String] = []
    private(set) var calls = 0
    var fail = false
    private var held: [CheckedContinuation<Void, Never>] = []
    private var holding = false

    func setFail(_ value: Bool) { fail = value }
    func hold() { holding = true }
    func release() {
        holding = false
        held.forEach { $0.resume() }
        held.removeAll()
    }

    func revoke(_ hostId: String) async throws {
        calls += 1
        if holding { await withCheckedContinuation { held.append($0) } }
        if fail { throw URLError(.notConnectedToInternet) }
        revoked.append(hostId)
    }
}

/// A defaults store seeded with a migration read, for the `notification.*` records.
func relayDefaults(_ values: [String: DefaultsValueSeed] = [:]) async -> (DefaultsStore, MigrationReceipt) {
    let stored = Dictionary(uniqueKeysWithValues: values.map { (DefaultsKey<String>.storagePrefix + $0.key, $0.value.value) })
    let backend = InMemoryDefaultsBackend(values: stored)
    let store = DefaultsStore(backend: backend)
    return (store, await store.migrationRead().receipt)
}

struct DefaultsValueSeed {
    let value: DefaultsValue
    static func json(_ text: String) -> DefaultsValueSeed { DefaultsValueSeed(value: .string(text)) }
}
