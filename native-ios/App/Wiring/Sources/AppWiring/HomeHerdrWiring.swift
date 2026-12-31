import AppCore
import Foundation
import ShinConnect
import ShinL10n
import ShinModels

/// Home herdr actions (remote pin/unpin and finished session history read) over the app's ensured connection.
public enum HomeHerdrActions {
    public enum Failure: Error, Equatable, Sendable {
        case invalidRoute
        case unavailable
    }

    public static func setPinned(
        server: ServerProfile, address: String, pinned: Bool,
        ensurer: any ConnectionEnsurer, pins: HomeDiscoveryRead.Pins, windows: Bool = false
    ) async throws -> RemoteSessionTarget {
        let connection = try await ensuredConnection(for: server, ensurer: ensurer, pins: pins)
        return try await HcCall.setPinned(address: address, pinned: pinned, on: connection, windows: windows)
    }

    public static func readHistory(
        server: ServerProfile, selection: HomeHistorySelection, lines: Int = 200,
        ensurer: any ConnectionEnsurer, pins: HomeDiscoveryRead.Pins, windows: Bool? = nil
    ) async throws -> String {
        let connection = try await ensuredConnection(for: server, ensurer: ensurer, pins: pins)
        return try await HcCall.readHistory(
            address: selection.address, lines: lines, on: connection,
            windows: windows ?? selection.hcWindows, session: selection.hcSession, socket: selection.hcSocket
        )
    }

    private static func ensuredConnection(
        for server: ServerProfile, ensurer: any ConnectionEnsurer, pins: HomeDiscoveryRead.Pins
    ) async throws -> any ChainConnection {
        let plan: ConnectionPlan
        do {
            plan = try ConnectionPlan(profile: server)
        } catch {
            throw Failure.invalidRoute
        }
        let target = EnsureTarget(
            role: HomeDiscoveryRead.role(serverID: server.id), plan: plan, attach: nil,
            hostPins: await pins(server.id)
        )
        guard case let .connected(ensured) = await ensurer.ensureConnected(target, intent: .interactive, entry: .tap) else {
            throw Failure.unavailable
        }
        return ensured.connection
    }
}

/// Structured connection details for a computer or active terminal session (host, port, auth, jump chain, transport).
public struct ConnectionDetailsSummary: Equatable, Sendable {
    public struct Row: Equatable, Sendable {
        public let title: String
        public let value: String
        public let monospaced: Bool

        public init(title: String, value: String, monospaced: Bool = false) {
            self.title = title
            self.value = value
            self.monospaced = monospaced
        }
    }

    public let title: String
    public let rows: [Row]

    public init(title: String, rows: [Row]) {
        self.title = title
        self.rows = rows
    }

    public static func build(server: ServerProfile, session: OpenSession? = nil) -> ConnectionDetailsSummary {
        var rows: [Row] = [
            Row(title: L10n.Wiring.detailHost, value: server.host, monospaced: true),
            Row(title: L10n.Wiring.detailPort, value: "\(server.port)", monospaced: true),
            Row(title: L10n.Wiring.detailUser, value: server.username, monospaced: true),
            Row(title: L10n.Wiring.detailAuthentication, value: authDescription(for: server), monospaced: false),
            Row(title: L10n.Wiring.detailJumpChain, value: jumpChainDescription(for: server),
                monospaced: !server.jumpChain.isEmpty),
            Row(title: L10n.Wiring.detailTransport, value: transportDescription(for: server, session: session),
                monospaced: false),
        ]
        if let workspace = server.workspacePath?.trimmingCharacters(in: .whitespacesAndNewlines), !workspace.isEmpty {
            rows.append(Row(title: L10n.Wiring.detailWorkspace, value: workspace, monospaced: true))
        }
        if let session, let target = session.target {
            rows.append(Row(title: L10n.Wiring.detailSession, value: target.name, monospaced: true))
        }
        return ConnectionDetailsSummary(title: server.name, rows: rows)
    }

    private static func authDescription(for server: ServerProfile) -> String {
        switch server.authMethod {
        case .sshKey:
            if DeleteComputerWiring.deviceKeyID(of: server) != nil {
                return L10n.Wiring.authDeviceKeySE
            }
            if let keyID = server.identityKeyId, !keyID.isEmpty {
                return L10n.Wiring.authStoredSshKey
            }
            if let file = server.identityFile?.trimmingCharacters(in: .whitespacesAndNewlines), !file.isEmpty {
                return L10n.Wiring.authSshKeyFile(file)
            }
            return L10n.Wiring.authSshKey
        case .password:
            if server.protectedPasswordRef != nil {
                return L10n.Wiring.authPasswordFaceId
            }
            return L10n.Wiring.loginPassword
        }
    }

    private static func jumpChainDescription(for server: ServerProfile) -> String {
        guard !server.jumpChain.isEmpty else { return L10n.Wiring.jumpDirect }
        let hops = server.jumpChain.map { hop in
            let user = hop.username?.trimmingCharacters(in: .whitespacesAndNewlines)
            let resolvedUser = (user?.isEmpty == false) ? user! : server.username
            return "\(resolvedUser)@\(hop.host):\(hop.port)"
        }
        return hops.joined(separator: " → ")
    }

    private static func transportDescription(for server: ServerProfile, session: OpenSession?) -> String {
        var parts: [String] = []
        if let mosh = server.moshSettings?.normalized() {
            let hostSuffix = mosh.udpHost.map { " (\($0))" } ?? ""
            parts.append("Mosh \(mosh.displayPortRange)\(hostSuffix)")
        } else if !server.jumpChain.isEmpty && server.lastHopMode == .remoteSsh {
            parts.append(L10n.Wiring.transportJumpSsh)
        } else {
            parts.append("SSH")
        }
        if let manager = session?.target?.manager {
            parts.append(manager == .hc ? "herdr (hc)" : manager.label)
        }
        if let session {
            parts.append(statusLabel(session.status))
        }
        return parts.joined(separator: " · ")
    }

    private static func statusLabel(_ status: SessionStatus) -> String {
        switch status {
        case .connected: return L10n.Logic.statusConnected
        case .connecting: return L10n.Logic.statusConnecting
        case .reconnecting: return L10n.Logic.statusReconnecting
        case .needsUser: return L10n.Wiring.statusNeedsAuthorization
        case .failed: return L10n.Logic.statusFailed
        case .disconnected: return L10n.Logic.statusDisconnected
        }
    }
}
