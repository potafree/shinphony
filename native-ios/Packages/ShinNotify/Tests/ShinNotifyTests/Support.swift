import Foundation
import ShinModels
@testable import ShinNotify

/// A value shared between a test and the closures it hands to the client.
final class Locked<Value>: @unchecked Sendable {
    private let lock = NSLock()
    private var stored: Value

    init(_ value: Value) { stored = value }

    var value: Value {
        get { lock.withLock { stored } }
        set { lock.withLock { stored = newValue } }
    }

    func mutate<T>(_ body: (inout Value) -> T) -> T { lock.withLock { body(&stored) } }
}

/// The Dart tests' MemoryNotificationStore.
final class MemoryNotificationStore: NotificationCredentialStore, @unchecked Sendable {
    struct KeychainLocked: Error {}
    private let state = Locked<(value: String?, failWrite: Bool)>((nil, false))

    var value: String? {
        get { state.value.value }
        set { state.mutate { $0.value = newValue } }
    }

    var failWrite: Bool {
        get { state.value.failWrite }
        set { state.mutate { $0.failWrite = newValue } }
    }

    func read() async throws -> String? { value }

    func write(_ owner: String) async throws {
        if failWrite { throw KeychainLocked() }
        value = owner
    }

    func delete() async throws { value = nil }
}

/// A transport that runs a closure; the Dart tests' `transport:` callback.
struct ClosureTransport: RelayTransport {
    let handler: @Sendable (RelayRequest) async throws -> [String: JSONValue]

    init(_ handler: @escaping @Sendable (RelayRequest) async throws -> [String: JSONValue]) {
        self.handler = handler
    }

    func send(_ request: RelayRequest) async throws -> [String: JSONValue] {
        try await handler(request)
    }
}

extension String {
    static func times(_ character: Character, _ count: Int) -> String { String(repeating: character, count: count) }
}

/// Asserts that `body` throws an error matching `match`.
func assertThrows(
    _ body: () async throws -> Void,
    _ message: String = "",
    file: StaticString = #filePath,
    line: UInt = #line,
    where match: (Error) -> Bool
) async {
    do {
        try await body()
        XCTFail("expected an error \(message)", file: file, line: line)
    } catch {
        if !match(error) { XCTFail("unexpected error \(error) \(message)", file: file, line: line) }
    }
}

func isRelay(_ code: String? = nil) -> (Error) -> Bool {
    { error in
        guard let relay = error as? RelayError else { return false }
        return code == nil || relay.code == code
    }
}

func isProRequired(_ error: Error) -> Bool { error is ProRequiredError }

import XCTest

extension JSONValue: @retroactive ExpressibleByStringLiteral, @retroactive ExpressibleByBooleanLiteral,
    @retroactive ExpressibleByIntegerLiteral {
    public init(stringLiteral value: String) { self = .string(value) }
    public init(booleanLiteral value: Bool) { self = .bool(value) }
    public init(integerLiteral value: Int) { self = .int(value) }
}
