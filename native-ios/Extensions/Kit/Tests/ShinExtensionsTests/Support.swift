import Foundation
import ShinModels
import ShinNotify
import XCTest
@testable import ShinExtensions

/// A value shared between a test and the closures it hands out.
final class Locked<Value>: @unchecked Sendable {
    private let lock = NSLock()
    private var stored: Value

    init(_ value: Value) { stored = value }

    var value: Value {
        get { lock.withLock { stored } }
        set { lock.withLock { stored = newValue } }
    }

    func mutate<T>(_ body: (inout Value) throws -> T) rethrows -> T {
        lock.lock()
        defer { lock.unlock() }
        return try body(&stored)
    }
}

/// The Dart tests' MemoryNotificationStore, holding a configured owner.
final class OwnerStore: NotificationCredentialStore, @unchecked Sendable {
    private let stored = Locked<String?>(String(repeating: "o", count: 43))
    func read() async throws -> String? { stored.value }
    func write(_ owner: String) async throws { stored.value = owner }
    func delete() async throws { stored.value = nil }
}

/// One relay call as the Dart tests record it: method, path and the body's fields.
struct Call: Equatable, CustomStringConvertible {
    var method: String
    var path: String
    var body: [String: JSONValue]

    var line: String { "\(method) \(path)" }
    var description: String { "\(line) \(body)" }
}

/// A relay that records every call, answers like the real one, and can make each answer wait a few scheduler
/// turns (`slow`), as a phone's network does. It also records how many calls were ever in flight at once.
final class FakeRelay: RelayTransport, @unchecked Sendable {
    let calls = Locked<[Call]>([])
    let slow = Locked(false)
    let fail = Locked<(@Sendable (RelayRequest) -> Bool)?>(nil)
    private let flight = Locked((now: 0, peak: 0))

    var peakInFlight: Int { flight.value.peak }

    func send(_ request: RelayRequest) async throws -> [String: JSONValue] {
        flight.mutate { $0.now += 1; $0.peak = max($0.peak, $0.now) }
        defer { flight.mutate { $0.now -= 1 } }
        if let fail = fail.value, fail(request) { throw RelayError("network") }
        calls.mutate { $0.append(Call(method: request.method, path: request.path, body: request.body ?? [:])) }
        if slow.value {
            for _ in 0..<20 { await Task.yield() }
        }
        return request.path == "/v1/live-activity"
            ? ["registrationToken": .string(String(repeating: "t", count: 43))]
            : ["ok": .bool(true)]
    }

    var lines: [String] { calls.value.map(\.line) }
}

func makeClient(_ relay: FakeRelay, lane: NotificationLane = .testflight) -> TaskNotificationClient {
    TaskNotificationClient(
        lane: lane, freeTier: false, hasPro: { true }, purchaseProof: { "proof" },
        store: OwnerStore(), transport: relay
    )
}

/// Native as the Dart tests' `_Bridge` / `_Native` model it: the build, the start token and the activity on
/// screen. `foreground == false` is a launch in the background, where ActivityKit refuses to start an activity.
final class FakeNative: LiveActivityBridge, @unchecked Sendable {
    struct State {
        var build = "152"
        var token: String? = String(repeating: "c", count: 64)
        var phase = "off"
        var hostId: String?
        var activityId: String?
        var enabled = true
        var foreground = true
        var failStart = false
        var starts = 0, binds = 0, stops = 0, reads = 0
    }

    let state: Locked<State>

    init(build: String = "152", token: String? = "c", phase: String = "off", hostId: String? = nil,
         activityId: String? = nil) {
        var initial = State()
        initial.build = build
        initial.token = token.map { String(repeating: $0, count: 64) }
        initial.phase = phase
        initial.hostId = hostId
        initial.activityId = activityId
        state = Locked(initial)
    }

    var starts: Int { state.value.starts }
    var binds: Int { state.value.binds }
    var stops: Int { state.value.stops }
    var reads: Int { state.value.reads }
    var phase: String { state.value.phase }

    func status() async throws -> LiveActivityStatus {
        state.mutate { s in
            s.reads += 1
            return LiveActivityStatus(
                supported: true, enabled: s.enabled, activityId: s.phase == "off" ? nil : s.activityId,
                hostId: s.hostId, phase: s.phase, pushToStart: true, startToken: s.token, build: s.build
            )
        }
    }

    func start(hostId: String, name: String) async throws -> String {
        try state.mutate { s in
            if !s.foreground { throw StartRefused() }
            if s.failStart { throw StartRefused() }
            s.starts += 1
            s.phase = "starting"
            s.hostId = hostId
            s.activityId = "activity-\(s.starts)"
            return "activity-\(s.starts)"
        }
    }

    func bind(activityId: String, ticket: String, prefix: String) async throws {
        state.mutate { s in
            s.binds += 1
            s.phase = "ready"
        }
    }

    func stop(activityId: String) async throws {
        state.mutate { s in
            s.stops += 1
            s.phase = "off"
            s.hostId = nil
            s.activityId = nil
        }
    }

    struct StartRefused: Error {}
}

/// A status-only native for the start-sync tests (the Dart `_Bridge(value)` with a read counter).
func statusOnly(token: String?) -> FakeNative {
    FakeNative(build: "", token: token)
}

extension String {
    static func times(_ character: Character, _ count: Int) -> String { String(repeating: character, count: count) }
}

extension MemoryExtensionPreferences {
    /// The Dart tests' `SharedPreferences.setMockInitialValues`, in the Flutter key names.
    func seed(auto: [String] = [], sentToken: String? = nil, followed: String? = nil) async {
        for hostId in auto { try? await set(true, for: LiveActivityKeys.auto(hostId)) }
        if let sentToken { try? await set(sentToken, for: LiveActivityKeys.sentToken) }
        if let followed { try? await set(followed, for: LiveActivityKeys.followed) }
    }
}
