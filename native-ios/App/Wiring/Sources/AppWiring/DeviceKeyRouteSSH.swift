import Foundation
import ShinAuth
import ShinConnect
import ShinKit
import ShinL10n
import ShinModels
import ShinPairing
import ShinStore

/// Why the device-key route network could not open a connection. A fixed code only (`ConnectCause.code`, `needs_user`,
/// `cancelled`, `invalid_route`): never a host, user or secret.
public struct DeviceKeyRouteNetworkError: Error, Equatable, Sendable, CustomStringConvertible {
    public let code: String
    public let isJump: Bool

    public init(code: String, isJump: Bool = false) {
        self.code = code
        self.isJump = isJump
    }

    public var description: String {
        let place = isJump ? L10n.Wiring.routeJumpHost : L10n.Wiring.routeComputer
        switch code {
        case ConnectCause.authRejected.code: return L10n.Wiring.routePasswordRejected(place)
        case ConnectCause.hostKeyChanged.code: return L10n.Wiring.routeHostKeyChanged(place)
        case ConnectCause.hostKeyUntrusted.code: return L10n.Wiring.routeHostKeyUntrusted(place)
        case "cancelled": return L10n.Wiring.routeCancelled
        default: return L10n.Wiring.routeUnreachable(place, code)
        }
    }
}

/// Marks the final target's sign-in for `ObservedDeviceKeyStore` (M41): only a signature the target's authentication
/// asked for counts as proof that the target accepted the key, never one a jump host asked for.
public struct TargetMarkingDialer: HopDialer {
    private let base: any HopDialer

    public init(_ base: any HopDialer) {
        self.base = base
    }

    public func handshake(
        _ hop: Hop, via previous: (any HopSession)?, hostKeyAlgorithms: [String],
        verify: @escaping @Sendable (PresentedHostKey) async -> Bool
    ) async throws -> any HopSession {
        let parent = (previous as? TargetMarkedSession)?.base ?? previous
        let session = try await base.handshake(hop, via: parent, hostKeyAlgorithms: hostKeyAlgorithms, verify: verify)
        return TargetMarkedSession(base: session, isTarget: hop.scope == .target)
    }
}

struct TargetMarkedSession: HopSession {
    let base: any HopSession
    let isTarget: Bool

    func authenticate(_ hop: Hop, with secret: HopSecret) async throws {
        if isTarget {
            try await TargetSigning.targetAuthentication { try await base.authenticate(hop, with: secret) }
        } else {
            try await base.authenticate(hop, with: secret)
        }
    }

    func openShell(_ request: ShellRequest) async throws -> any ByteChannel { try await base.openShell(request) }
    func exec(_ command: String, pty: ShellRequest?) async throws -> any ByteChannel { try await base.exec(command, pty: pty) }
    func openTCPStream(host: String, port: Int) async throws -> any ByteChannel {
        try await base.openTCPStream(host: host, port: port)
    }
    func openSFTPStream() async throws -> any ByteChannel { try await base.openSFTPStream() }
    var peerAddress: HopPeerAddress? { get async { await base.peerAddress } }
    func close() async { await base.close() }
}

/// The secrets of one device-key route connection (`DeviceKeyRouteNetwork.connect`): the target gets exactly the
/// `secret` it was given (or signs with its device key), a jump host its one-time password, else its own saved
/// password by credential owner, else its device key or imported key. Nothing is prompted and nothing is saved here.
struct DeviceKeyRouteSecrets: HopSecrets {
    let route: ServerProfile
    let secret: String?
    let oneTime: [String: String]
    let ordinary: any OrdinaryPasswordStore
    let keychain: KeychainStore

    func secret(for hop: Hop) async -> SecretLookup {
        switch hop.credential {
        case let .password(credentialID):
            let value: String
            switch hop.scope {
            case .target:
                value = secret ?? ""
            case let .jump(index):
                guard route.jumpChain.indices.contains(index) else { return .failed(.local) }
                let jump = route.jumpChain[index]
                if let typed = oneTime[jump.id] {
                    value = typed
                } else if jump.protectedPasswordRef != nil {
                    // A protected jump password is only ever supplied one-time by the caller (freeze); reading it here
                    // would need Face ID outside the setup's consent.
                    return .failed(.passwordUnavailable)
                } else {
                    value = (try? await ordinary.password(owner: credentialID)) ?? ""
                }
            }
            return value.isEmpty ? .failed(.passwordUnavailable) : .ready(.password(value))
        case let .storedKey(keyID):
            if DeviceKeyID(keyID) != nil { return .ready(.deviceKey(keyID: keyID)) }
            let pem: String
            switch await StoredKeyRead.privateKey(keyID, in: keychain) {
            case let .ready(value): pem = value
            case let .failed(detail): return .unusable(.keyUnavailable, detail)
            }
            let owner: String = switch hop.scope {
            case .target: route.id
            case let .jump(index): route.jumpChain.indices.contains(index) ? route.jumpChain[index].credentialOwner : ""
            }
            let passphrase = owner.isEmpty ? "" : ((try? await ordinary.password(owner: owner)) ?? "")
            return .ready(.privateKey(pem: pem, passphrase: passphrase.isEmpty ? nil : passphrase))
        case .identityFile:
            return .failed(.keyUnavailable)
        case .jumpHostLogin:
            return .failed(.local)
        }
    }
}

/// `DeviceKeyRouteNetwork` over ShinConnect: a fresh chain per call (never a pooled session), the host keys decided by
/// `hostKeys` (the app's known hosts with its trust prompt), every device-key signature through the
/// `ObservedDeviceKeyStore` the dialer was built with, the target's sign-in marked (`TargetMarkingDialer`).
public struct SSHDeviceKeyRouteNetwork: DeviceKeyRouteNetwork {
    private let connector: any ChainConnector
    private let hostKeys: @Sendable () -> any HopHostKeys
    private let knownHosts: any KnownHostRecords
    private let ordinary: any OrdinaryPasswordStore
    private let keychain: KeychainStore
    private let preparer: (any VerifiedHookPreparer)?

    /// - Parameters:
    ///   - connector: a `ChainRunner` whose dialer is a `TargetMarkingDialer` over the SSH dialer, signing device keys
    ///     through the setup's `ObservedDeviceKeyStore`.
    ///   - preparer: verifies the Hook a connection runs (`connection.hook`); without one every Hook command refuses.
    public init(connector: any ChainConnector, hostKeys: @escaping @Sendable () -> any HopHostKeys,
                knownHosts: any KnownHostRecords, ordinary: any OrdinaryPasswordStore, keychain: KeychainStore,
                preparer: (any VerifiedHookPreparer)?) {
        self.connector = connector
        self.hostKeys = hostKeys
        self.knownHosts = knownHosts
        self.ordinary = ordinary
        self.keychain = keychain
        self.preparer = preparer
    }

    public func connect(_ route: ServerProfile, secret: String?, oneTimeJumpPasswords: [String: String]) async throws
        -> any DeviceKeyRouteConnection {
        let plan: ConnectionPlan
        do {
            plan = try ConnectionPlan(profile: route)
        } catch {
            throw DeviceKeyRouteNetworkError(code: "invalid_route")
        }
        let secrets = DeviceKeyRouteSecrets(route: route, secret: secret, oneTime: oneTimeJumpPasswords,
                                            ordinary: ordinary, keychain: keychain)
        switch await connector.connect(plan, hostKeys: hostKeys(), secrets: secrets) {
        case let .connected(connection):
            return SSHDeviceKeyRouteConnection(connection: connection, preparer: preparer)
        case let .needsUser(scope):
            throw DeviceKeyRouteNetworkError(code: "needs_user", isJump: scope != .target)
        case .cancelled:
            throw DeviceKeyRouteNetworkError(code: "cancelled")
        case let .failed(failure):
            throw DeviceKeyRouteNetworkError(code: failure.cause.code, isJump: failure.hop != .target)
        }
    }

    public func trustedHostKeys(for route: ServerProfile) async throws -> [String] {
        guard case let .readable(book) = await knownHosts.load() else {
            throw DeviceKeyRouteNetworkError(code: "known_hosts_unreadable")
        }
        return book.entries.filter { $0.host == route.host && $0.port == route.port }.map(\.fingerprint).sorted()
    }
}

/// One open route: the exec shell for the Hook preparer and the verified Hook runner the setup uses.
public struct SSHDeviceKeyRouteConnection: DeviceKeyRouteConnection, HookShellSession {
    public let connection: any ChainConnection
    public let shell: any HookShell
    public let hook: any HookCommandRunner

    init(connection: any ChainConnection, preparer: (any VerifiedHookPreparer)?) {
        self.connection = connection
        let shell = ChainHookShell(connection: connection)
        self.shell = shell
        hook = VerifiedOnFirstUseHook(shell: shell, preparer: preparer)
    }

    public func close() async {
        await connection.close()
    }
}

/// The setup path's Hook (`DeviceKeySetup` runs `keys list | preview | install` through `connection.hook`): the
/// helper is verified against the signed release (`HookKeyHelperPreparer`, M29) before its first command, once per
/// connection. Without a preparer nothing runs.
actor VerifiedOnFirstUseHook: HookCommandRunner {
    private let shell: any HookShell
    private let preparer: (any VerifiedHookPreparer)?
    private var verified: (any HookCommandRunner)?

    init(shell: any HookShell, preparer: (any VerifiedHookPreparer)?) {
        self.shell = shell
        self.preparer = preparer
    }

    func run(_ command: [String], input: String?) async throws -> HookCommandResult {
        if let verified { return try await verified.run(command, input: input) }
        guard let preparer else { throw DeviceKeySetupError.hookNotVerified }
        let hook = try await preparer.prepare(ShellOnlySession(shell: shell), previouslyVerifiedHash: nil)
        verified = hook.runner
        return try await hook.runner.run(command, input: input)
    }
}

/// The shell of a route, handed to the preparer; its own `hook` never runs.
struct ShellOnlySession: DeviceKeyRouteConnection, HookShellSession {
    let shell: any HookShell
    var hook: any HookCommandRunner { RefusingHook() }
    func close() async {}
}

struct RefusingHook: HookCommandRunner {
    func run(_ command: [String], input: String?) async throws -> HookCommandResult {
        throw DeviceKeySetupError.hookNotVerified
    }
}
