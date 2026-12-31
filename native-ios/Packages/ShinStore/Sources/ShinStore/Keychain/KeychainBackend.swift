import Foundation
import Security

/// Raw generic-password access. Deleting needs a `KeychainDeletion`, which only explicit user actions create.
public protocol KeychainBackend: Sendable {
    func data(for id: KeychainItemID) async throws -> Data?
    func add(_ data: Data, for id: KeychainItemID, accessibility: KeychainAccessibility) async throws
    func update(_ data: Data, for id: KeychainItemID) async throws
    func delete(_ id: KeychainItemID, _ deletion: KeychainDeletion) async throws
}

/// The dictionaries handed to `SecItem*`. Matching queries carry no accessibility condition, so an item is found
/// whichever accessibility it was written with (K1–K7); updates change only the data, so the original
/// accessibility stays.
enum KeychainQuery {
    static func match(_ id: KeychainItemID, groups: KeychainAccessGroups?) -> [String: Any] {
        var query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: id.service,
            kSecAttrAccount as String: id.account,
        ]
        if let group = groups?.attribute(for: id.group) {
            query[kSecAttrAccessGroup as String] = group
        }
        return query
    }

    static func read(_ id: KeychainItemID, groups: KeychainAccessGroups?) -> [String: Any] {
        var query = match(id, groups: groups)
        query[kSecReturnData as String] = true
        query[kSecMatchLimit as String] = kSecMatchLimitOne
        return query
    }

    static func add(_ data: Data, _ id: KeychainItemID, _ accessibility: KeychainAccessibility, groups: KeychainAccessGroups?) -> [String: Any] {
        var query = match(id, groups: groups)
        query[kSecValueData as String] = data
        query[kSecAttrAccessible as String] = accessibility.secValue
        return query
    }

    static func updateAttributes(_ data: Data) -> [String: Any] {
        [kSecValueData as String: data]
    }
}

/// The system keychain through `SecItem*`.
public actor SecurityKeychainBackend: KeychainBackend {
    private let groups: KeychainAccessGroups?
    #if os(macOS)
    private let searchKeychain: SecKeychain?
    #endif

    /// `groups` nil: no explicit group on shared items (hosts and builds without the entitlement).
    public init(groups: KeychainAccessGroups?) {
        self.groups = groups
        #if os(macOS)
        searchKeychain = nil
        #endif
    }

    #if os(macOS)
    /// Confines every query to one file keychain, for host tests.
    public init(searchKeychain: SecKeychain) {
        groups = nil
        self.searchKeychain = searchKeychain
    }
    #endif

    private func scoped(_ query: [String: Any], adding: Bool = false) -> [String: Any] {
        var query = query
        #if os(macOS)
        if let searchKeychain {
            query.removeValue(forKey: kSecAttrAccessGroup as String)
            if adding {
                query[kSecUseKeychain as String] = searchKeychain
            } else {
                query[kSecMatchSearchList as String] = [searchKeychain]
            }
        }
        #endif
        return query
    }

    public func data(for id: KeychainItemID) async throws -> Data? {
        var result: CFTypeRef?
        let status = SecItemCopyMatching(scoped(KeychainQuery.read(id, groups: groups)) as CFDictionary, &result)
        if status == errSecItemNotFound { return nil }
        guard status == errSecSuccess else { throw KeychainError.status(status) }
        guard let data = result as? Data else { throw KeychainError.status(errSecDecode) }
        return data
    }

    public func add(_ data: Data, for id: KeychainItemID, accessibility: KeychainAccessibility) async throws {
        let query = scoped(KeychainQuery.add(data, id, accessibility, groups: groups), adding: true)
        let status = SecItemAdd(query as CFDictionary, nil)
        guard status == errSecSuccess else { throw KeychainError.status(status) }
    }

    public func update(_ data: Data, for id: KeychainItemID) async throws {
        let status = SecItemUpdate(
            scoped(KeychainQuery.match(id, groups: groups)) as CFDictionary,
            KeychainQuery.updateAttributes(data) as CFDictionary
        )
        guard status == errSecSuccess else { throw KeychainError.status(status) }
    }

    public func delete(_ id: KeychainItemID, _ deletion: KeychainDeletion) async throws {
        let status = SecItemDelete(scoped(KeychainQuery.match(id, groups: groups)) as CFDictionary)
        guard status == errSecSuccess || status == errSecItemNotFound else { throw KeychainError.status(status) }
    }
}

/// An in-memory keychain that records accessibility and every operation, for tests and previews.
public actor InMemoryKeychainBackend: KeychainBackend {
    public struct Item: Equatable, Sendable {
        public var data: Data
        public var accessibility: KeychainAccessibility
    }

    public enum Operation: Equatable, Sendable {
        case read(KeychainItemID)
        case add(KeychainItemID)
        case update(KeychainItemID)
        case delete(KeychainItemID, KeychainDeletion.Reason)
    }

    private var items: [KeychainItemID: Item]
    public private(set) var operations: [Operation] = []

    public init(items: [KeychainItemID: Item] = [:]) {
        self.items = items
    }

    public func item(_ id: KeychainItemID) -> Item? {
        items[id]
    }

    public var mutationCount: Int {
        operations.filter { if case .read = $0 { return false } else { return true } }.count
    }

    public func data(for id: KeychainItemID) -> Data? {
        operations.append(.read(id))
        return items[id]?.data
    }

    public func add(_ data: Data, for id: KeychainItemID, accessibility: KeychainAccessibility) throws {
        operations.append(.add(id))
        guard items[id] == nil else { throw KeychainError.status(errSecDuplicateItem) }
        items[id] = Item(data: data, accessibility: accessibility)
    }

    public func update(_ data: Data, for id: KeychainItemID) throws {
        operations.append(.update(id))
        guard items[id] != nil else { throw KeychainError.status(errSecItemNotFound) }
        items[id]?.data = data
    }

    public func delete(_ id: KeychainItemID, _ deletion: KeychainDeletion) {
        operations.append(.delete(id, deletion.reason))
        items.removeValue(forKey: id)
    }
}
