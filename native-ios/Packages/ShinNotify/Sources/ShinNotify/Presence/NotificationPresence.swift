import Foundation
import ShinModels
import ShinStore

enum PresenceTimeout {
    struct TimedOut: Error {}

    static func race<T: Sendable>(_ seconds: TimeInterval, _ work: @escaping @Sendable () async throws -> T) async throws -> T {
        try await withThrowingTaskGroup(of: T.self) { group in
            group.addTask { try await work() }
            group.addTask {
                try await Task.sleep(nanoseconds: UInt64(seconds * 1_000_000_000))
                throw TimedOut()
            }
            let first = try await group.next()
            group.cancelAll()
            guard let first else { throw TimedOut() }
            return first
        }
    }
}

/// The Flutter `NotificationHook.command` for presence: select the known
/// immutable binary by hash, never a guessed path.
enum PresenceHookCommand {
    static func isHash(_ value: String) -> Bool { PresencePattern.matches(value, "[a-f0-9]{64}") }

    static func command(binary: String, arguments: String, windows: Bool = false) -> String? {
        guard isHash(binary) else { return nil }
        if windows {
            let root = "$env:USERPROFILE/.shinphony-agent"
            let current = "\(root)/shinphony-hook-\(binary).exe"
            let legacy = "\(root)/agent-\(binary).exe"
            return "& $(if (Test-Path -LiteralPath \"\(current)\" -PathType Leaf) { \"\(current)\" } else { \"\(legacy)\" }) \(arguments)"
        }
        let root = "$HOME/.shinphony-agent"
        let current = "\(root)/shinphony-hook-\(binary)"
        let legacy = "\(root)/agent-\(binary)"
        return "\"$(if test -x \"\(current)\"; then printf %s \"\(current)\"; else printf %s \"\(legacy)\"; fi)\" \(arguments)"
    }

    static func binaryFromPath(_ value: Any?) -> String? {
        guard let raw = value as? String else { return nil }
        let path = raw.replacingOccurrences(of: "\\", with: "/")
        let absolute = path.hasPrefix("/") || PresencePattern.matches(path, "[A-Za-z]:/.*")
        guard absolute,
              let regex = try? NSRegularExpression(pattern: "/\\.shinphony-agent/(?:shinphony-hook-|agent-)([a-f0-9]{64})(?:\\.exe)?$"),
              let match = regex.firstMatch(in: path, range: NSRange(path.startIndex..., in: path)),
              match.numberOfRanges > 1, let range = Range(match.range(at: 1), in: path)
        else { return nil }
        return String(path[range])
    }

    static func powerShell(_ script: String) -> String {
        var bytes: [UInt8] = []
        for scalar in script.unicodeScalars {
            bytes.append(UInt8(scalar.value & 0xFF))
            bytes.append(UInt8((scalar.value >> 8) & 0xFF))
        }
        return "powershell.exe -NoLogo -NoProfile -EncodedCommand \(Data(bytes).base64EncodedString())"
    }
}

public protocol NotificationDaemonStoring: Sendable {
    func string(forKey key: String) -> String?
    func setString(_ value: String?, forKey key: String)
    func allKeys() -> [String]
}

public final class UserDefaultsNotificationDaemonStore: NotificationDaemonStoring, @unchecked Sendable {
    private let defaults: UserDefaults
    public init(defaults: UserDefaults = .standard) { self.defaults = defaults }
    public func string(forKey key: String) -> String? { defaults.string(forKey: key) }
    public func setString(_ value: String?, forKey key: String) {
        if let value { defaults.set(value, forKey: key) } else { defaults.removeObject(forKey: key) }
    }
    public func allKeys() -> [String] { Array(defaults.dictionaryRepresentation().keys) }
}

public struct NotificationDaemonEntry: Equatable, Sendable {
    public var binary: String
    public var profile: String
    public var platform: String
    public var revoked: Bool?
    public init(binary: String, profile: String, platform: String = "posix", revoked: Bool? = nil) {
        self.binary = binary; self.profile = profile; self.platform = platform; self.revoked = revoked
    }
}

/// Opaque profile ids and binary hashes only, never credentials
/// (`notification.daemon.<host>` in the Flutter build's defaults).
public final class NotificationDaemonRegistry: @unchecked Sendable {
    private let store: any NotificationDaemonStoring
    private let lock = NSLock()
    private var cache: [String: NotificationDaemonEntry] = [:]
    public var onChange: (@Sendable () -> Void)?

    public init(store: any NotificationDaemonStoring = UserDefaultsNotificationDaemonStore()) {
        self.store = store
    }

    private static func key(_ host: String) -> String { DefaultsNamespace.prefix + "notification.daemon.\(host)" }

    public func save(host: String, binary: String, profile: String, revoked: Bool = false, platform: String = "posix") async {
        let entry = NotificationDaemonEntry(binary: binary, profile: profile, platform: platform, revoked: revoked ? true : nil)
        lock.withLock { cache[host] = entry }
        var dict: [String: Any] = ["binary": binary, "profile": profile, "platform": platform]
        if revoked { dict["revoked"] = "true" }
        if let data = try? JSONSerialization.data(withJSONObject: dict) {
            store.setString(String(decoding: data, as: UTF8.self), forKey: Self.key(host))
        }
        onChange?()
    }

    public func read(host: String) async -> NotificationDaemonEntry? {
        if let cached = lock.withLock({ cache[host] }) { return cached }
        guard let raw = store.string(forKey: Self.key(host)),
              let data = raw.data(using: .utf8),
              let value = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
              let binary = value["binary"] as? String, let profile = value["profile"] as? String
        else { return nil }
        let entry = NotificationDaemonEntry(
            binary: binary, profile: profile,
            platform: value["platform"] as? String == "windows" ? "windows" : "posix",
            revoked: value["revoked"] as? String == "true" ? true : nil
        )
        lock.withLock { cache[host] = entry }
        return entry
    }

    public func markRevoked(host: String) async {
        guard let target = await read(host: host) else { return }
        await save(host: host, binary: target.binary, profile: target.profile, revoked: true, platform: target.platform)
    }

    /// True when this phone believes [host] still has a live pairing.
    public func configured(host: String) async -> Bool {
        guard let stored = await read(host: host) else { return false }
        return stored.revoked != true
    }

    public func storedHosts() async -> [String] {
        let prefix = DefaultsNamespace.prefix + "notification.daemon."
        return store.allKeys().filter { $0.hasPrefix(prefix) && $0.count > prefix.count }.map { String($0.dropFirst(prefix.count)) }
    }

    public func remove(host: String) async {
        lock.withLock { cache.removeValue(forKey: host) }
        store.setString(nil, forKey: Self.key(host))
        onChange?()
    }

    public func refreshBinary(host: String, run: @escaping @Sendable (String) async throws -> String) async {
        guard let target = await read(host: host), target.platform != "windows" else { return }
        guard PresenceHookCommand.isHash(target.binary),
              let command = PresenceHookCommand.command(binary: target.binary, arguments: "status")
        else { return }
        do {
            let raw = try await PresenceTimeout.race(2) { try await run(command) }
            guard let data = raw.data(using: .utf8),
                  let status = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
                  let executable = status["executable"] as? String,
                  let current = PresenceHookCommand.binaryFromPath(executable)
            else { return }
            await save(host: host, binary: current, profile: target.profile, revoked: target.revoked == true, platform: target.platform)
        } catch {
        }
    }

    public func resumeCommand(host: String) async -> String? {
        guard let target = await read(host: host), target.platform != "windows" else { return nil }
        guard PresenceHookCommand.isHash(target.binary),
              PresencePattern.matches(target.profile, "[A-Za-z0-9_-]{1,64}"),
              let command = PresenceHookCommand.command(binary: target.binary, arguments: "attach-recent \(target.profile)")
        else { return nil }
        return "\(command) || exec ${SHELL:-/bin/sh} -l"
    }
}

/// A viewed Rex pane's presence identity. Resolved route only: instance,
/// session and block must all be present and well-formed.
public struct RexPresenceTarget: Equatable, Sendable {
    public var instance: String
    public var session: String
    public var block: String
    public var socket: String?
    public init(instance: String, session: String, block: String, socket: String?) {
        self.instance = instance; self.session = session; self.block = block; self.socket = socket
    }

    public var hasRexIdentity: Bool {
        guard PresencePattern.matches(instance, "[a-f0-9]{8}-[a-f0-9]{4}-[a-f0-9]{4}-[a-f0-9]{4}-[a-f0-9]{12}"),
              PresencePattern.matches(session, "session:[a-f0-9-]{36}"),
              PresencePattern.matches(block, "block:[a-f0-9-]{36}"),
              let socket, !socket.isEmpty
        else { return false }
        return socket.hasPrefix("/") || PresencePattern.matches(socket, #"\\\\\.\\pipe\\[A-Za-z0-9._-]{1,200}"#)
    }

    /// Only a connected Rex tab is the viewed Rex pane.
    public func foregroundTarget(connected: Bool) -> RexPresenceTarget? {
        connected && hasRexIdentity ? self : nil
    }
}

/// A viewed herdr terminal's presence identity. The pid is not part of
/// identity (a kept program restarting keeps the same terminal).
public struct HcPresenceTarget: Sendable {
    public var coreId: String?
    public var address: String
    public var createdMs: Int?
    public var pid: Int?
    public var session: String
    public var socket: String?
    public init(coreId: String?, address: String, createdMs: Int?, pid: Int?, session: String, socket: String?) {
        self.coreId = coreId; self.address = address; self.createdMs = createdMs
        self.pid = pid; self.session = session; self.socket = socket
    }

    public static func == (lhs: HcPresenceTarget, rhs: HcPresenceTarget) -> Bool {
        lhs.coreId == rhs.coreId && lhs.address == rhs.address && lhs.createdMs == rhs.createdMs
            && lhs.session == rhs.session && lhs.socket == rhs.socket
    }

    public var hasHcIdentity: Bool {
        guard RemoteSessionTarget.isValidHcAddress(address), // #913: local `tN` or federated `machine/tN`
              PresencePattern.matches(coreId ?? "", "[A-Za-z0-9_-]{1,128}"),
              let createdMs, createdMs > 0,
              pid == nil || pid! > 1,
              PresencePattern.matches(session, "[A-Za-z0-9_.-]{1,64}"),
              session != ".", session != ".."
        else { return false }
        guard let socket else { return true }
        return !socket.isEmpty && socket.count <= 1024
            && !socket.unicodeScalars.contains { $0.value < 0x20 || $0.value == 0x7F }
            && (socket.hasPrefix("/") || socket.hasPrefix(#"\\.\pipe\"#))
    }

    public func foregroundTarget(attachmentActive: Bool) -> HcPresenceTarget? {
        attachmentActive && hasHcIdentity ? self : nil
    }
}

extension HcPresenceTarget: Equatable {}

/// The sideband a presence lease is sent over (an attached terminal's
/// connection). No additional connections are made for presence.
public protocol PresenceCommandRunning: Sendable {
    var supportsSideband: Bool { get }
    func runSideband(_ command: String) async throws -> String
}

/// Short lease scoped to this phone, reported to the host Hook so it suppresses
/// pushes for the session on screen. Unknown mapping fails open (no lease).
/// Presence clears when the app goes to the background (`clear()`).
public actor NotificationPresence {
    private let registry: NotificationDaemonRegistry
    private let clock: @Sendable () -> Date
    private var updateChecked: [String: Date] = [:]
    private var runner: (any PresenceCommandRunning)?
    private var runnerID: ObjectIdentifier?
    private var binary: String?
    private var profile: String?
    private var tty: String?
    private var hcEvent: String?
    private var hcTarget: HcPresenceTarget?
    private var rexTarget: RexPresenceTarget?
    private var windows = false
    private var busy = false
    private var clearRequested = false
    private var lastSentAt: Date?

    public init(registry: NotificationDaemonRegistry, clock: @escaping @Sendable () -> Date = { Date() }) {
        self.registry = registry
        self.clock = clock
    }

    public func update(
        host: String?, runner newRunner: (any PresenceCommandRunning)?, tty newTTY: String?, active: Bool,
        hcEvent newEvent: String? = nil, hcBinary: String? = nil, hcWindows: Bool = false,
        hcTarget newHcTarget: HcPresenceTarget? = nil, rexTarget newRexTarget: RexPresenceTarget? = nil
    ) async {
        if !active { clearRequested = true }
        if busy {
            clearRequested = true
            return
        }
        busy = true
        defer { busy = false }
        do {
            let target = host == nil ? nil : await registry.read(host: host!)
            if clearRequested, active { await finishAfterBusy(); return }
            let sameRunner = runnerID != nil && newRunner != nil && runnerID == ObjectIdentifier(newRunner as AnyObject)
            let runnerMismatch = (runner == nil) != (newRunner == nil) || (runner != nil && newRunner != nil && !sameRunner)
            if runnerMismatch
                || tty != newTTY || hcEvent != newEvent
                || hcTarget != newHcTarget || rexTarget != newRexTarget || !active {
                try await send(false)
                runner = nil; runnerID = nil
            }
            if active, sameRunner, tty == newTTY, hcEvent == newEvent,
               hcTarget == newHcTarget, rexTarget == newRexTarget,
               let lastSentAt, clock().timeIntervalSince(lastSentAt) < 8 {
                await finishAfterBusy()
                return
            }
            let invalid: Bool
            if !active || newRunner == nil || newRunner?.supportsSideband != true || target == nil {
                invalid = true
            } else if let rexTarget = newRexTarget {
                invalid = !rexTarget.hasRexIdentity
            } else if newEvent == nil, newHcTarget == nil {
                invalid = !PresencePattern.matches(newTTY ?? "", "/dev/[A-Za-z0-9/_-]{1,100}")
            } else if let newEvent {
                invalid = !PresencePattern.matches(newEvent, "[A-Za-z0-9_-]{1,64}")
            } else {
                invalid = newHcTarget?.hasHcIdentity != true
            }
            guard !invalid,
                  let target,
                  PresenceHookCommand.isHash(target.binary),
                  PresencePattern.matches(target.profile, "[A-Za-z0-9_-]{1,64}"),
                  let newRunner
            else { await finishAfterBusy(); return }

            runner = newRunner
            runnerID = ObjectIdentifier(newRunner as AnyObject)
            let chosenBinary = newEvent == nil ? target.binary : (hcBinary ?? target.binary)
            guard PresenceHookCommand.isHash(chosenBinary) else { await finishAfterBusy(); return }
            binary = chosenBinary
            hcEvent = newEvent
            hcTarget = newHcTarget
            rexTarget = newRexTarget
            windows = hcWindows
            profile = target.profile
            tty = newTTY

            if newEvent == nil, newHcTarget == nil, newRexTarget == nil, !hcWindows, let host {
                let lastCheck = updateChecked[host]
                if lastCheck == nil || clock().timeIntervalSince(lastCheck!) > 6 * 3600 {
                    updateChecked[host] = clock()
                    if let command = PresenceHookCommand.command(binary: chosenBinary, arguments: "start-update") {
                        _ = try? await PresenceTimeout.race(2) { try await newRunner.runSideband(command) }
                    }
                }
            }
            if clearRequested { await finishAfterBusy(); return }
            try await send(true)
            lastSentAt = clock()
        } catch {
        }
        await finishAfterBusy()
    }

    private func finishAfterBusy() async {
        if clearRequested {
            do { try await send(false) } catch { }
            runner = nil; runnerID = nil
            clearRequested = false
        }
    }

    private func send(_ active: Bool) async throws {
        guard let runner, let binary,
              let hook = PresenceHookCommand.command(binary: binary, arguments: presenceCommandName, windows: windows)
        else { return }
        let profileValue: Any = profile ?? NSNull()
        var payload: [String: Any] = ["profile": profileValue, "active": active]
        if let rexTarget {
            payload["target"] = ["instance": rexTarget.instance, "session": rexTarget.session, "block": rexTarget.block]
        } else if let hcTarget {
            let coreValue: Any = hcTarget.coreId ?? NSNull()
            let createdValue: Any = hcTarget.createdMs.map { NSNumber(value: $0) } ?? NSNull()
            let pidValue: Any = hcTarget.pid.map { NSNumber(value: $0) } ?? NSNull()
            payload["target"] = [
                "coreId": coreValue,
                "address": hcTarget.address,
                "createdMs": createdValue,
                "pid": pidValue,
            ]
        } else if let hcEvent {
            payload["event"] = hcEvent
        } else {
            let ttyValue: Any = tty ?? NSNull()
            payload["tty"] = ttyValue
        }
        guard let data = try? JSONSerialization.data(withJSONObject: payload),
              let encoded = String(data: data, encoding: .utf8)
        else { return }
        _ = encoded
        let base64 = data.base64EncodedString()
        let command: String
        if windows {
            command = PresenceHookCommand.powerShell(
                "[Text.Encoding]::UTF8.GetString([Convert]::FromBase64String('\(base64)')) | \(hook)"
            )
        } else {
            command = "printf %s '\(base64)' | base64 -d | \(hook)"
        }
        _ = try await PresenceTimeout.race(2) { try await runner.runSideband(command) }
    }

    private var presenceCommandName: String {
        if rexTarget != nil { return "rex-presence" }
        return hcEvent == nil && hcTarget == nil ? "presence" : "hc-presence"
    }

    /// Background: lease inactive, so pushes are no longer suppressed for it.
    public func clear() async {
        await update(host: nil, runner: nil, tty: nil, active: false)
    }

    public func handleBackground() async {
        await clear()
    }
}
