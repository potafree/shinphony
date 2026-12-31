import Foundation
import ShinL10n

public struct HardwareStatusSnapshot: Equatable, Sendable {
    public var hostname: String
    public var osInfo: String
    public var uptime: String
    public var workingDirectory: String
    public var loadAverage: String
    public var memoryUsage: String
    public var diskUsage: String
    public var checkedAt: Date

    public init(
        hostname: String,
        osInfo: String,
        uptime: String,
        workingDirectory: String,
        loadAverage: String,
        memoryUsage: String,
        diskUsage: String,
        checkedAt: Date
    ) {
        self.hostname = hostname
        self.osInfo = osInfo
        self.uptime = uptime
        self.workingDirectory = workingDirectory
        self.loadAverage = loadAverage
        self.memoryUsage = memoryUsage
        self.diskUsage = diskUsage
        self.checkedAt = checkedAt
    }

    public static func parse(_ text: String, checkedAt: Date) -> HardwareStatusSnapshot {
        func section(_ name: String) -> String {
            let marker = "__SHINTERM_\(name)__"
            guard let start = text.range(of: marker) else { return "" }
            let rest = text[start.upperBound...]
            let next = rest.range(of: "__SHINTERM_[A-Z]+__", options: .regularExpression)
            let body = next.map { rest[..<$0.lowerBound] } ?? rest
            return body.trimmingCharacters(in: .whitespacesAndNewlines)
        }
        func nonBlank(_ value: String, _ fallback: String) -> String {
            value.isEmpty ? fallback : value
        }
        return HardwareStatusSnapshot(
            hostname: nonBlank(section("HOST"), L10n.Settings.ServerInfo.unknownHost),
            osInfo: nonBlank(section("OS"), L10n.Settings.ServerInfo.unknownOS),
            uptime: nonBlank(section("UPTIME"), L10n.Settings.ServerInfo.unknownUptime),
            workingDirectory: section("WORKDIR"),
            loadAverage: section("LOAD"),
            memoryUsage: section("MEMORY"),
            diskUsage: section("DISK"),
            checkedAt: checkedAt)
    }

    public static func hasStatusMarkers(_ text: String) -> Bool {
        text.contains("__SHINTERM_HOST__")
            || text.contains("__SHINTERM_OS__")
            || text.contains("__SHINTERM_UPTIME__")
    }

    public static func preferMarkedOutput(_ primary: String, fallback: String) -> String {
        if hasStatusMarkers(primary) { return primary }
        return hasStatusMarkers(fallback) ? fallback : primary
    }

    public static var command: String {
        """
        printf '__SHINTERM_HOST__\\n'; hostname 2>/dev/null || uname -n
        printf '\\n__SHINTERM_OS__\\n'; uname -sr 2>/dev/null || ver
        printf '\\n__SHINTERM_UPTIME__\\n'; uptime 2>/dev/null || true
        printf '\\n__SHINTERM_WORKDIR__\\n'; pwd 2>/dev/null || true
        printf '\\n__SHINTERM_LOAD__\\n'; cat /proc/loadavg 2>/dev/null | awk '{print $1" "$2" "$3}' || sysctl -n vm.loadavg 2>/dev/null || true
        printf '\\n__SHINTERM_MEMORY__\\n'; free -h 2>/dev/null | awk '/^Mem:/ {print $3" / "$2}' || true
        vm_stat 2>/dev/null | awk 'BEGIN { "sysctl -n hw.memsize 2>/dev/null" | getline t } /page size of/ {ps=$8} /Pages active/ {a=$3} /Pages wired/ {w=$4} /occupied by compressor/ {c=$5} END { if (ps > 0 && t > 0) printf "%.1fG / %.1fG\\n", (a+w+c)*ps/1073741824, t/1073741824 }'
        printf '\\n__SHINTERM_DISK__\\n'; df -h . 2>/dev/null | awk 'NR==2 {print $3" / "$2" ("$5")"}' || true
        """
    }
}

public enum ServerInfoKeyKind: Equatable, Sendable {
    case none
    case hardware
    case imported
}

public struct ServerInfoTarget: Equatable, Sendable {
    public let id: String
    public let name: String
    public let address: String
    public let keyKind: ServerInfoKeyKind
    public let jumpKeyKind: ServerInfoKeyKind

    public init(
        id: String,
        name: String,
        address: String,
        keyKind: ServerInfoKeyKind = .none,
        jumpKeyKind: ServerInfoKeyKind = .none
    ) {
        self.id = id
        self.name = name
        self.address = address
        self.keyKind = keyKind
        self.jumpKeyKind = jumpKeyKind
    }

    public var usesHardwareKey: Bool {
        keyKind == .hardware || jumpKeyKind == .hardware
    }

    public var hasKey: Bool {
        keyKind != .none || jumpKeyKind != .none
    }
}

public enum ServerStatusError: Error, Equatable, Sendable {
    case timeout
    case network
    case hostKeyChanged
    case other

    public var message: String {
        switch self {
        case .timeout: return L10n.Settings.ServerInfo.timeout
        case .network: return L10n.Settings.ServerInfo.unreachable
        case .hostKeyChanged: return L10n.Settings.ServerInfo.verifyHostKey
        case .other: return L10n.Settings.ServerInfo.unreachable
        }
    }
}

public enum ServerStatusKind: String, Equatable, Sendable {
    case unknown
    case checking
    case online
    case failed
    case unverified
}

public enum ServerInfoStatus: Equatable, Sendable {
    case unknown
    case checking
    case online(HardwareStatusSnapshot)
    case failed(String)
    case unverified(String)

    public var kind: ServerStatusKind {
        switch self {
        case .unknown: return .unknown
        case .checking: return .checking
        case .online: return .online
        case .failed: return .failed
        case .unverified: return .unverified
        }
    }

    public var snapshot: HardwareStatusSnapshot? {
        if case let .online(snapshot) = self { return snapshot }
        return nil
    }

    public var message: String? {
        switch self {
        case let .failed(message), let .unverified(message): return message
        case .unknown, .checking, .online: return nil
        }
    }

    public var statusText: String {
        switch self {
        case .unknown: return L10n.Settings.ServerInfo.unknown
        case .checking: return L10n.Settings.ServerInfo.checking
        case .online: return L10n.Settings.ServerInfo.online
        case .failed: return L10n.Settings.ServerInfo.failed
        case .unverified: return L10n.Settings.ServerInfo.unverified
        }
    }
}

@MainActor
public protocol BiometricStatusGate: AnyObject {
    func hardwareUnlockWindowOpen() async -> Bool
    func biometricEnabled() async -> Bool
    func biometricWindowOpen() async -> Bool
}

@MainActor
public final class ClosedBiometricStatusGate: BiometricStatusGate {
    public init() {}
    public func hardwareUnlockWindowOpen() async -> Bool { false }
    public func biometricEnabled() async -> Bool { false }
    public func biometricWindowOpen() async -> Bool { false }
}

@MainActor
public protocol ServerStatusCollecting: AnyObject {
    func collectStatus(for target: ServerInfoTarget, allowAuthorization: Bool) async throws -> HardwareStatusSnapshot
}

@MainActor
public final class ServerInfoModel {
    public let target: ServerInfoTarget
    public private(set) var status: ServerInfoStatus
    public private(set) var lastError: String?

    private let collector: any ServerStatusCollecting
    private let gate: any BiometricStatusGate
    private var changeObservers: [UUID: () -> Void] = [:]

    public init(
        target: ServerInfoTarget,
        collector: any ServerStatusCollecting,
        gate: any BiometricStatusGate = ClosedBiometricStatusGate(),
        initialStatus: ServerInfoStatus = .unknown
    ) {
        self.target = target
        self.collector = collector
        self.gate = gate
        status = initialStatus
    }

    public var snapshot: HardwareStatusSnapshot? { status.snapshot }
    public var isChecking: Bool { status.kind == .checking }

    public func addChangeObserver(_ observer: @escaping () -> Void) -> UUID {
        let token = UUID()
        changeObservers[token] = observer
        return token
    }

    public func removeChangeObserver(_ token: UUID) {
        changeObservers[token] = nil
    }

    public func keyReadWouldPrompt() async -> Bool {
        if target.usesHardwareKey {
            return !(await gate.hardwareUnlockWindowOpen())
        }
        if !target.hasKey { return false }
        guard await gate.biometricEnabled() else { return false }
        return !(await gate.biometricWindowOpen())
    }

    public func refreshSilent(force: Bool = false) async {
        await refresh(silent: true)
    }

    public func refreshExplicit() async {
        await refresh(silent: false)
    }

    public func refresh(silent: Bool) async {
        if status.kind == .checking { return }
        if silent {
            let wouldPrompt = await keyReadWouldPrompt()
            if wouldPrompt { return }
        }
        status = .checking
        notify()
        do {
            let snapshot = try await collector.collectStatus(for: target, allowAuthorization: !silent)
            status = .online(snapshot)
            lastError = nil
        } catch {
            let failure = error as? ServerStatusError ?? .other
            if silent {
                switch failure {
                case .timeout, .network:
                    status = .failed(failure.message)
                case .hostKeyChanged:
                    status = .unverified(L10n.Settings.ServerInfo.verifyHostKey)
                case .other:
                    status = .unverified(L10n.Settings.ServerInfo.checkSettings)
                }
            } else {
                status = .failed(failure.message)
                lastError = failure.message
            }
        }
        notify()
    }

    private func notify() {
        for observer in changeObservers.values { observer() }
    }
}
