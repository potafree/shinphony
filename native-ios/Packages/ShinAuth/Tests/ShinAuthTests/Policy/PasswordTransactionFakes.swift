import Foundation
import ShinAuth
import ShinKit
import ShinModels
import ShinKitTesting

struct InjectedFailure: Error {}

actor MemoryProtectedPasswords: ProtectedPasswordStore {
    private(set) var values: [String: String] = [:]
    private(set) var reads = 0
    var saveAnswer: AuthOutcome<Bool> = .success(true)
    var failDelete = false
    var failRead = false

    func save(_ password: String, for key: ProtectedPasswordKey) -> AuthOutcome<Bool> {
        values[key.id] = password
        return saveAnswer
    }

    func read(_ key: ProtectedPasswordKey) -> AuthOutcome<String> {
        reads += 1
        if failRead { return .cancelled(reason: "user_cancelled") }
        guard let value = values[key.id] else { return .failed(AuthFailure(.missing, reason: "item_read")) }
        return .success(value)
    }

    func delete(_ key: ProtectedPasswordKey) -> AuthOutcome<Bool> {
        if failDelete { return .failed(AuthFailure(.storage, reason: "injected_delete")) }
        return .success(values.removeValue(forKey: key.id) != nil)
    }

    func put(_ id: String, _ value: String) { values[id] = value }
    func setSaveAnswer(_ answer: AuthOutcome<Bool>) { saveAnswer = answer }
    func setFailDelete(_ value: Bool) { failDelete = value }
    func setFailRead(_ value: Bool) { failRead = value }
}

actor MemoryOrdinaryPasswords: OrdinaryPasswordStore {
    private(set) var values: [String: String] = [:]

    func password(owner: String) -> String { values[owner] ?? "" }
    func save(_ password: String, owner: String) { values[owner] = password }
    func delete(owner: String) { values.removeValue(forKey: owner) }
    func put(_ owner: String, _ value: String) { values[owner] = value }
}

actor MemoryRouteStore: CredentialRouteStore {
    private(set) var values: [ServerProfile] = []
    private var failReadback = false
    private var readFailure = false

    func load() throws -> [ServerProfile] {
        if readFailure {
            readFailure = false
            throw InjectedFailure()
        }
        return values
    }

    func save(_ routes: [ServerProfile]) {
        values = routes
        if failReadback {
            failReadback = false
            readFailure = true
        }
    }

    func put(_ routes: [ServerProfile]) { values = routes }
    func failNextReadback() { failReadback = true }
}

actor MemoryJournal: PasswordJournalStore {
    private var records: [String: PasswordJournalRecord] = [:]
    private(set) var writes = 0
    private var failingWrite: Int?

    func load() -> [String: PasswordJournalRecord] { records }

    func save(_ id: String, _ record: PasswordJournalRecord?) throws {
        writes += 1
        if writes == failingWrite { throw InjectedFailure() }
        records[id] = record
    }

    func failOnWrite(_ number: Int) { failingWrite = number }
    var isEmpty: Bool { records.isEmpty }
    var encoded: String {
        String(decoding: (try? JSONEncoder().encode(records)) ?? Data(), as: UTF8.self)
    }
}

actor FixtureProof: LoginProof {
    let accepted = "correct-password"
    private(set) var verifications = 0

    func trustedHostKeys(for route: ServerProfile) -> [String] { ["fixture-trusted-host-key"] }

    func verifyPassword(_ password: String, for route: ServerProfile, operation: PasswordOperation) async throws {
        verifications += 1
        try await operation.check()
        if password != accepted { throw InjectedFailure() }
    }

    func verifyKey(_ keyID: String, for route: ServerProfile) {}
}

actor FixtureDeviceKeyLogin: DeviceKeyLogin {
    private(set) var installed: [String] = []
    private(set) var completed: [String] = []
    private(set) var revoked = 0
    var upstreamOnly = false

    func install(_ keyID: String, on route: ServerProfile) { installed.append(keyID) }

    func proveUse(_ keyID: String, on route: ServerProfile) throws {
        if upstreamOnly { throw InjectedFailure() }
    }

    func complete(_ keyID: String, routeID: String) { completed.append(routeID) }
    func isComplete(_ keyID: String, routeID: String) -> Bool { completed.contains(routeID) }
    func setUpstreamOnly(_ value: Bool) { upstreamOnly = value }
}

struct PasswordRig {
    static let keyID = "se-p256:55555555-5555-5555-5555-555555555555"
    static let server = ServerProfile(id: "target", name: "Target", host: "target.invalid", port: 22,
                                        username: "user")

    let protected = MemoryProtectedPasswords()
    let ordinary = MemoryOrdinaryPasswords()
    let routes = MemoryRouteStore()
    let journal = MemoryJournal()
    let proof = FixtureProof()
    let login = FixtureDeviceKeyLogin()
    let lifecycle = ManualLifecyclePhaseSource(.active)
    let coordinator: ProtectedPasswordCoordinator

    init() {
        coordinator = ProtectedPasswordCoordinator(routes: routes, ordinary: ordinary, protected: protected,
                                                   journal: journal, proof: proof, lifecycle: lifecycle)
    }

    func start(_ extra: [ServerProfile] = []) async throws -> PasswordRig {
        await ordinary.put("target", "correct-password")
        await routes.put([Self.server] + extra)
        try await coordinator.load()
        return self
    }

    func enroll(_ choice: SavedPasswordChoice?) async throws {
        try await coordinator.adoptDeviceKey("target", keyID: Self.keyID, choice: choice, login: login)
    }

    func route(_ id: String = "target") async -> ServerProfile? {
        await coordinator.current.first { $0.id == id }
    }

    func requireRoute(_ id: String = "target") async throws -> ServerProfile {
        guard let found = await route(id) else { throw InjectedFailure() }
        return found
    }

    func durableTarget() async throws -> ServerProfile {
        guard let found = await routes.values.first(where: { $0.id == "target" }) else { throw InjectedFailure() }
        return found
    }

    func reloadFromDurable() async {
        await coordinator.replaceCurrent(await routes.values)
    }
}
