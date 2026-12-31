import Foundation
import ShinConnect
import ShinKit
import ShinSSH

/// `HopDialer` over ShinSSH: the first hop over TCP, every later hop over a `direct-tcpip` channel of the hop before.
public struct SSHHopDialer: HopDialer {
    private let connectTimeout: Duration?
    private let keepaliveInterval: Duration?
    private let signer: @Sendable (String) async -> (any SSHSigner)?

    /// `signer` hands out the signer of a device key by id, or nil when the key is not on this device.
    public init(
        connectTimeout: Duration? = .seconds(15), keepaliveInterval: Duration? = .seconds(30),
        signer: @escaping @Sendable (String) async -> (any SSHSigner)?
    ) {
        self.connectTimeout = connectTimeout
        self.keepaliveInterval = keepaliveInterval
        self.signer = signer
    }

    func configuration(host: String, port: UInt16, hostKeyAlgorithms: [String]) -> SSHConfiguration {
        SSHConfiguration(host: host, port: port, connectTimeout: connectTimeout, keepaliveInterval: keepaliveInterval,
                         hostKeyAlgorithms: hostKeyAlgorithms)
    }

    public func handshake(
        _ hop: Hop, via previous: (any HopSession)?, hostKeyAlgorithms: [String],
        verify: @escaping @Sendable (PresentedHostKey) async -> Bool
    ) async throws -> any HopSession {
        guard let port = UInt16(exactly: hop.port) else {
            throw ConnectFailure(hop: hop.scope, stage: .session, cause: .local)
        }
        let configuration = configuration(host: hop.host, port: port, hostKeyAlgorithms: hostKeyAlgorithms)
        let session: SSHSession
        if let previous {
            guard let parent = previous as? SSHHopSession else {
                throw ConnectFailure(hop: hop.scope, stage: .session, cause: .local)
            }
            let tunnel: SSHChannel
            do {
                tunnel = try await parent.session.openDirectTCPIP(host: hop.host, port: port)
            } catch let error as SSHError {
                throw ConnectFailure(sshError: error, hop: hop.scope, phase: .handshake)
            }
            session = SSHSession(configuration: configuration, tunnel: tunnel)
        } else {
            session = SSHSession(configuration: configuration)
        }
        do {
            try await session.connect { key in
                await verify(PresentedHostKey(algorithm: key.algorithm, fingerprint: key.sha256Fingerprint))
            }
        } catch let error as SSHError {
            await session.close()
            throw ConnectFailure(sshError: error, hop: hop.scope, phase: .handshake)
        } catch {
            await session.close()
            throw error
        }
        return SSHHopSession(session: session, scope: hop.scope, signer: signer)
    }
}

/// One hop's `SSHSession`.
public struct SSHHopSession: HopSession {
    public let session: SSHSession
    let scope: HopScope
    let signer: @Sendable (String) async -> (any SSHSigner)?

    public func authenticate(_ hop: Hop, with secret: HopSecret) async throws {
        do {
            switch secret {
            case .password(let password):
                _ = try await session.authenticate(username: hop.username, password: password)
            case .privateKey(let pem, let passphrase):
                _ = try await session.authenticate(username: hop.username, privateKey: pem, passphrase: passphrase)
            case .deviceKey(let keyID):
                guard let signer = await signer(keyID) else {
                    throw ConnectFailure(hop: scope, stage: .session, cause: .keyUnavailable,
                                         detail: CredentialFailureDetail(source: "device_key", reason: "signer_nil"))
                }
                _ = try await session.authenticate(username: hop.username, signer: signer)
            case .signer(_, let authorised):
                guard let signer = authorised as? any SSHSigner else {
                    throw ConnectFailure(hop: scope, stage: .session, cause: .signerFailed,
                                         detail: CredentialFailureDetail(source: "device_key", reason: "signer_type"))
                }
                _ = try await session.authenticate(username: hop.username, signer: signer)
            }
        } catch let error as SSHError {
            throw ConnectFailure(sshError: error, hop: scope, phase: .authentication)
        }
    }

    public func openShell(_ request: ShellRequest) async throws -> any ByteChannel {
        try await channel { try await session.openShell(pty: Self.pty(request)) }
    }

    public func exec(_ command: String, pty: ShellRequest?) async throws -> any ByteChannel {
        try await channel { try await session.exec(command, pty: pty.map(Self.pty)) }
    }

    public func openTCPStream(host: String, port: Int) async throws -> any ByteChannel {
        guard let port = UInt16(exactly: port) else { throw ConnectFailure(hop: scope, stage: .channel, cause: .local) }
        return try await channel { try await session.openDirectTCPIP(host: host, port: port) }
    }

    public func openSFTPStream() async throws -> any ByteChannel {
        try await channel { try await session.openSubsystem("sftp") }
    }

    public var peerAddress: HopPeerAddress? {
        get async {
            switch await session.peerSocketAddress {
            case let .ipv4(bytes): HopPeerAddress(bytes: bytes, scopeID: 0)
            case let .ipv6(bytes, scopeID): HopPeerAddress(bytes: bytes, scopeID: scopeID)
            case nil: nil
            }
        }
    }

    public func close() async {
        await session.close()
    }

    private func channel(_ open: () async throws -> SSHChannel) async throws -> any ByteChannel {
        do {
            return SSHByteChannel(channel: try await open(), scope: scope)
        } catch let error as SSHError {
            throw ConnectFailure(sshError: error, hop: scope, phase: .channel)
        }
    }

    private static func pty(_ request: ShellRequest) -> SSHPTYRequest {
        SSHPTYRequest(term: request.term, columns: request.columns, rows: request.rows)
    }
}

/// `ByteChannel` over an `SSHChannel`. stdout and stderr end on their own (M67).
public struct SSHByteChannel: ByteChannel {
    let channel: SSHChannel
    let scope: HopScope

    public var output: AsyncThrowingStream<Data, any Error> { channel.stdout }
    public var errors: AsyncThrowingStream<Data, any Error> { channel.stderr }

    public func write(_ data: Data) async throws {
        do { try await channel.write(data) } catch let error as SSHError {
            throw ConnectFailure(sshError: error, hop: scope, phase: .channel)
        }
    }

    public func resize(columns: Int, rows: Int) async throws {
        do { try await channel.resize(columns: columns, rows: rows) } catch let error as SSHError {
            throw ConnectFailure(sshError: error, hop: scope, phase: .channel)
        }
    }

    public func closeInput() async {
        try? await channel.sendEOF()
    }

    public func exitStatus() async -> Int32? {
        try? await channel.exitStatus()
    }

    public func close() async {
        await channel.close()
    }
}


extension SSHHopSession {
    public func openSFTPClientObject() async throws -> any Sendable {
        try await session.openSFTP()
    }

    public func openLocalForwardObject(remoteHost: String, remotePort: UInt16, localPort: UInt16) async throws -> any Sendable {
        try await session.openLocalForward(remoteHost: remoteHost, remotePort: remotePort, localPort: localPort)
    }
}

extension SSHLivenessPolicy {
    /// The SSH form of the governor's class (PW-D2); the TCP keepalive idle is derived (2 × keepalive, 0 = off).
    public init(_ liveness: TransportLiveness) {
        self.init(keepaliveSeconds: liveness.keepaliveSeconds, tcpDropSeconds: liveness.tcpDropSeconds)
    }
}

extension SSHHopSession: LivenessControl {
    public func applyLiveness(_ liveness: TransportLiveness) async {
        await session.setLiveness(SSHLivenessPolicy(liveness))
    }

    public func probeLiveness() async throws {
        do {
            try await session.sendKeepaliveProbe()
        } catch let error as SSHError {
            throw ConnectFailure(sshError: error, hop: scope, phase: .channel)
        }
    }
}
