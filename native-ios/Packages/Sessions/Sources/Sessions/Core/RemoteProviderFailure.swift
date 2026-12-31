import Foundation
import ShinModels

public enum RemoteProviderFailureKind: String, Equatable, Sendable {
    case unavailable
    case permissionDenied
    case unsupported
    case timeout
    case connection
}

public struct RemoteProviderFailure: Equatable, Sendable {
    public var kind: RemoteProviderFailureKind
    public var message: String
    public init(_ kind: RemoteProviderFailureKind, _ message: String) {
        self.kind = kind
        self.message = message
    }
}

public struct RemoteProviderException: Error, Equatable, Sendable {
    public var failure: RemoteProviderFailure
    public init(failure: RemoteProviderFailure) {
        self.failure = failure
    }
}

public struct RemoteProbeTimeout: Error, Equatable, Sendable {
    public init() {}
}

public struct RemoteSessionCreateRequest: Sendable {
    public var manager: RemoteSessionManager
    public var operationId: String
    public var name: String
    public var directory: String?
    public var inSession: String?
    public var inSpace: String?
    public var inTab: String?
    public var newSpace: String?
    public var groupLabel: String?

    public init(
        manager: RemoteSessionManager,
        operationId: String,
        name: String,
        directory: String? = nil,
        inSession: String? = nil,
        inSpace: String? = nil,
        inTab: String? = nil,
        newSpace: String? = nil,
        groupLabel: String? = nil
    ) {
        self.manager = manager
        self.operationId = operationId
        self.name = name
        self.directory = directory
        self.inSession = inSession
        self.inSpace = inSpace
        self.inTab = inTab
        self.newSpace = newSpace
        self.groupLabel = groupLabel
    }

    public var validName: Bool {
        inSession != nil || matchesPattern(name, "^[a-z0-9][a-z0-9_.-]{0,31}$")
    }

    public var validGroup: Bool {
        (inSession == nil
            || (manager == .tmux && !(inSession ?? "").isEmpty
                && (inSession ?? "").count <= 256
                && !(inSession ?? "").unicodeScalars.contains {
                    $0.value < 0x20 || $0.value == 0x7f
                }))
            && (inSpace == nil
                || (manager == .hc && Self.herdrId(inSpace ?? "")))
            && (inTab == nil
                || (inSpace != nil && Self.herdrId(inTab ?? "")))
            && (newSpace == nil
                || (inSpace != nil && Self.validSpaceName(newSpace ?? "")))
    }

    public static func validSpaceName(_ name: String) -> Bool {
        !name.trimmingCharacters(in: .whitespaces).isEmpty
            && name.utf16.count <= 128
            && !name.unicodeScalars.contains {
                $0.value < 0x20 || $0.value == 0x7f
                    || (0x202a...0x202e).contains($0.value)
                    || (0x2066...0x2069).contains($0.value)
            }
    }

    public var validDirectory: Bool {
        guard let directory else { return true }
        if directory.isEmpty { return true }
        return (directory.hasPrefix("/") || directory.hasPrefix("\\\\")
            || matchesPattern(directory, "^[A-Za-z]:[\\\\/]"))
            && directory.utf16.count <= 4096
            && !directory.contains("\n") && !directory.contains("\r")
    }

    public var isValid: Bool {
        Self.creatable(manager)
            && matchesPattern(operationId, "^[a-f0-9]{32}$")
            && validName && validGroup && validDirectory
    }

    static func herdrId(_ value: String) -> Bool {
        matchesPattern(value, "^[A-Za-z0-9_.:-]{1,128}$")
    }

    static func creatable(_ manager: RemoteSessionManager) -> Bool {
        manager == .hc || manager == .rex || manager == .tmux
    }
}
