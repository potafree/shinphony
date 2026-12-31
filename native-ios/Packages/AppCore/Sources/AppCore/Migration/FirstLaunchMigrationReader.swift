import Foundation
import ShinModels
import ShinStore

/// The first-launch migration read (data_migration.md §5): inspect every critical store once, keep every raw value
/// untouched, fail Face ID closed to the strictest policy, and unlock destructive actions only at the end (M91, M93).
public actor FirstLaunchMigrationReader {
    private let backend: any DefaultsBackend
    private let store: DefaultsStore
    private let keychain: any MigrationKeychainChecking
    private let notificationLanes: [String]

    public private(set) var destructiveActionsAllowed = false

    public init(
        backend: any DefaultsBackend,
        keychain: any MigrationKeychainChecking,
        notificationLanes: [String] = ["sandbox", "testflight", "production"]
    ) {
        self.backend = backend
        self.store = DefaultsStore(backend: backend)
        self.keychain = keychain
        self.notificationLanes = notificationLanes
    }

    public func read() async -> MigrationAudit {
        destructiveActionsAllowed = false
        _ = await store.migrationRead()
        var statuses: [MigrationCategory: MigrationCategoryStatus] = [:]

        let profileRead = await readServerProfiles()
        statuses[.serverProfiles] = profileRead.status
        let profiles = profileRead.entries.compactMap(\.profile)

        let sshKeysResult = await store.read(DefaultsKeys.sshKeys)
        let sshKeys: [StoredSshKey]
        switch sshKeysResult {
        case let .ok(keys):
            statuses[.sshKeyMetadata] = .ok(count: keys.count)
            sshKeys = keys
        case let .unreadable(problem):
            statuses[.sshKeyMetadata] = .unreadable(reason: Self.reason(problem))
            sshKeys = []
        case .absent:
            statuses[.sshKeyMetadata] = .absent
            sshKeys = []
        }

        let knownHostsResult = await store.read(DefaultsKeys.knownHosts)
        statuses[.knownHosts] = countStatus(knownHostsResult) { $0.count }

        let workspaceResult = await store.read(DefaultsKeys.terminalWorkspace)
        statuses[.terminalWorkspace] = countStatus(workspaceResult) { $0.tabs.count }

        statuses[.faceIDPolicy] = await readFaceIDStatus()
        let faceIDPolicy = await store.readBiometricPolicy()

        let deviceKeysWithoutFaceID = await store.read(DefaultsKeys.deviceKeysWithoutFaceId)
        statuses[.deviceKeyFaceID] = countStatus(deviceKeysWithoutFaceID) { $0.count }

        let journalsResult = await store.read(DefaultsKeys.hardwareMigration)
        let journalValues = okValues(journalsResult)
        let journalUnreadable = firstUnreadable(journalsResult)
        if let journalUnreadable {
            statuses[.hardwareMigrationJournal] = .unreadable(reason: journalUnreadable)
        } else if journalValues.isEmpty {
            statuses[.hardwareMigrationJournal] = .absent
        } else {
            statuses[.hardwareMigrationJournal] = .ok(count: journalValues.count)
        }

        let routeSecretsResult = await store.read(DefaultsKeys.hardwareRouteSecrets)
        let routeSecrets = okValues(routeSecretsResult)
        if let reason = firstUnreadable(routeSecretsResult) {
            statuses[.hardwareRouteSecrets] = .unreadable(reason: reason)
        } else if routeSecrets.isEmpty {
            statuses[.hardwareRouteSecrets] = .absent
        } else {
            statuses[.hardwareRouteSecrets] = .ok(count: routeSecrets.count)
        }

        let protectedTransactions = await store.read(DefaultsKeys.protectedPasswordTransactions)
        statuses[.protectedPasswordJournal] = countStatus(protectedTransactions) { value in
            if case let .object(fields) = value { return fields.count }
            return 1
        }

        statuses[.revocationJournal] = await readRevocationStatus(journalValues: journalValues, journalUnreadable: journalUnreadable)

        var passwordResults: [KeychainSeamHealth] = []
        for id in profiles.map(\.id).filter({ !$0.isEmpty }) {
            passwordResults.append(await keychain.password(serverId: id))
        }
        statuses[.serverPasswords] = aggregateKeychain(passwordResults)

        var privateKeyResults: [KeychainSeamHealth] = []
        for id in sshKeys.filter({ !$0.hardwareBacked }).map(\.id).filter({ !$0.isEmpty }) {
            privateKeyResults.append(await keychain.privateKey(keyId: id))
        }
        statuses[.privateKeys] = aggregateKeychain(privateKeyResults)

        var ownerResults: [KeychainSeamHealth] = []
        for lane in notificationLanes {
            ownerResults.append(await keychain.notificationOwner(lane: lane))
        }
        statuses[.notificationOwnerCredentials] = aggregateKeychain(ownerResults)

        let phoneTag = await keychain.phoneTagSecret()
        statuses[.phoneTagSecret] = aggregateKeychain([phoneTag])

        var protectedResults: [KeychainSeamHealth] = []
        for slot in protectedPasswordSlots(in: profiles) {
            protectedResults.append(await keychain.protectedPassword(id: slot.id, binding: slot.binding))
        }
        statuses[.protectedPasswords] = aggregateKeychain(protectedResults)

        var notificationResults: [KeychainSeamHealth] = []
        for id in profiles.map(\.id).filter({ !$0.isEmpty }) {
            notificationResults.append(await keychain.notificationKey(hostId: id))
        }
        statuses[.notificationE2EKeys] = aggregateKeychain(notificationResults)

        let deviceKeyIds = sshKeys.filter(\.hardwareBacked).map(\.id).filter { !$0.isEmpty }
        if deviceKeyIds.isEmpty {
            statuses[.deviceKeys] = .absent
        } else {
            var deviceKeyResults: [KeychainSeamHealth] = []
            for id in deviceKeyIds {
                deviceKeyResults.append(await keychain.deviceKey(keyId: id))
            }
            statuses[.deviceKeys] = aggregateKeychain(deviceKeyResults, missingIsUnreadable: true)
        }

        destructiveActionsAllowed = true
        return MigrationAudit(
            statuses: statuses,
            serverProfiles: profileRead.entries,
            faceIDPolicy: faceIDPolicy,
            destructiveActionsAllowed: true
        )
    }

    private func readServerProfiles() async -> (status: MigrationCategoryStatus, entries: [MigratedServerProfileEntry]) {
        guard let stored = await backend.value(forKey: DefaultsKeys.serverProfiles.storedName) else {
            return (.absent, [])
        }
        guard case let .string(text) = stored else {
            return (.unreadable(reason: "wrong type"), [])
        }
        guard !text.isEmpty else {
            return (.unreadable(reason: "empty"), [])
        }
        guard let parsed = try? JSONValue(parsingJSON: text), case let .array(items) = parsed else {
            return (.unreadable(reason: "malformed"), [])
        }
        var entries: [MigratedServerProfileEntry] = []
        var valid = 0
        for (index, item) in items.enumerated() {
            if let profile = Self.decodeProfile(item),
               !profile.id.isEmpty, !profile.name.isEmpty, !profile.host.isEmpty, !profile.username.isEmpty {
                entries.append(.ok(profile))
                valid += 1
            } else {
                entries.append(.unreadable(index: index, reason: "malformed"))
            }
        }
        if !items.isEmpty && valid == 0 {
            return (.unreadable(reason: "malformed"), entries)
        }
        return (.ok(count: valid), entries)
    }

    private static func decodeProfile(_ item: JSONValue) -> ServerProfile? {
        guard case .object = item else { return nil }
        guard let text = try? item.jsonString(), let data = text.data(using: .utf8) else { return nil }
        return try? JSONDecoder().decode(ServerProfile.self, from: data)
    }

    private func readFaceIDStatus() async -> MigrationCategoryStatus {
        var present = 0
        var unreadable: String?
        func record(_ read: MigrationRead<some Sendable>) {
            switch read {
            case .ok:
                present += 1
            case let .unreadable(problem):
                if unreadable == nil { unreadable = Self.reason(problem) }
            case .absent:
                break
            }
        }
        record(await store.read(DefaultsKeys.biometricKeys))
        record(await store.read(DefaultsKeys.biometricPolicy))
        record(await store.read(DefaultsKeys.biometricWindowMinutes))
        record(await store.read(DefaultsKeys.biometricAlwaysAsk))
        record(await store.read(DefaultsKeys.biometricKeepOpenHours))
        record(await store.read(DefaultsKeys.biometricChangedNoteSeen))
        if let unreadable { return .unreadable(reason: unreadable) }
        return present > 0 ? .ok(count: present) : .absent
    }

    private func readRevocationStatus(
        journalValues: [String: JSONValue],
        journalUnreadable: String?
    ) async -> MigrationCategoryStatus {
        let pending = await store.read(DefaultsKeys.notificationRevokePending)
        var count = 0
        switch pending {
        case let .ok(value):
            if case let .array(items) = value { count += items.count }
        case let .unreadable(problem):
            return .unreadable(reason: Self.reason(problem))
        case .absent:
            break
        }
        if let journalUnreadable { return .unreadable(reason: journalUnreadable) }
        for value in journalValues.values {
            guard case let .object(object) = value, let phase = object["revocationPhase"] else { continue }
            switch phase {
            case let .string(text) where ["remotePending", "remoteRevoked", "localKeyRemoved"].contains(text):
                count += 1
            default:
                return .unreadable(reason: "malformed")
            }
        }
        return count > 0 ? .ok(count: count) : .absent
    }

    private func protectedPasswordSlots(in profiles: [ServerProfile]) -> [(id: String, binding: String)] {
        var slots: [(id: String, binding: String)] = []
        for profile in profiles {
            if let ref = profile.protectedPasswordRef, !ref.isEmpty {
                slots.append((ref, profile.protectedPasswordBinding ?? ""))
            }
            for hop in profile.jumpChain {
                if let ref = hop.protectedPasswordRef, !ref.isEmpty {
                    slots.append((ref, hop.protectedPasswordBinding ?? ""))
                }
            }
        }
        return slots
    }

    private func aggregateKeychain(
        _ results: [KeychainSeamHealth],
        missingIsUnreadable: Bool = false
    ) -> MigrationCategoryStatus {
        var present = 0
        for result in results {
            switch result {
            case let .unreadable(reason):
                return .unreadable(reason: reason)
            case .absent:
                if missingIsUnreadable { return .unreadable(reason: "missing") }
            case .present:
                present += 1
            }
        }
        return present > 0 ? .ok(count: present) : .absent
    }

    private func countStatus<Value: Sendable>(
        _ read: MigrationRead<Value>,
        count: (Value) -> Int
    ) -> MigrationCategoryStatus {
        switch read {
        case let .ok(value):
            return .ok(count: count(value))
        case let .unreadable(problem):
            return .unreadable(reason: Self.reason(problem))
        case .absent:
            return .absent
        }
    }

    private func okValues<Value: Sendable>(_ reads: [String: MigrationRead<Value>]) -> [String: Value] {
        var values: [String: Value] = [:]
        for (suffix, read) in reads {
            if case let .ok(value) = read { values[suffix] = value }
        }
        return values
    }

    private func firstUnreadable<Value: Sendable>(_ reads: [String: MigrationRead<Value>]) -> String? {
        for suffix in reads.keys.sorted() {
            if case let .unreadable(problem) = reads[suffix] {
                return Self.reason(problem)
            }
        }
        return nil
    }

    private static func reason(_ problem: MigrationProblem) -> String {
        switch problem {
        case .wrongType:
            return "wrong type"
        case .empty:
            return "empty"
        case .malformed:
            return "malformed"
        }
    }
}

