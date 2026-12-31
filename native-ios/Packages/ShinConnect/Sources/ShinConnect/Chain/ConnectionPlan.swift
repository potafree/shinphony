import ShinKit

/// What a hop signs in with. Only references: a secret itself never sits in a plan.
public enum HopCredential: Sendable, Hashable {
    /// The password stored for `credentialID`, which is this hop's own owner. A target's password is never the
    /// credential of a jump hop.
    case password(credentialID: String)
    /// A key stored on this device.
    case storedKey(keyID: String)
    /// An OpenSSH identity file on this device.
    case identityFile(path: String)
    /// The last jump host's own `ssh` signs in to the target. Nothing from this device is offered to the target.
    case jumpHostLogin
}

/// One machine of a chain, as this device reaches it.
public struct Hop: Sendable, Hashable {
    public let scope: HopScope
    public let host: String
    public let port: Int
    public let username: String
    public let credential: HopCredential

    public init(scope: HopScope, host: String, port: Int, username: String, credential: HopCredential) {
        self.scope = scope
        self.host = host
        self.port = port
        self.username = username
        self.credential = credential
    }
}

/// How the last hop reaches the target.
public enum LastHopRoute: Sendable, Hashable {
    /// Every hop, the target included, is an SSH session of this device, nested in a `direct-tcpip` channel of the
    /// hop before it (ProxyJump).
    case directTCPIP
    /// The last jump host runs `ssh` to the target (`ssh -tt`, `ssh -W`, `ssh -s sftp`) and signs in with its own
    /// keys; the target's host key is checked by the jump host's known_hosts.
    case jumpHostSSH
}

/// The hops of one connection in the order they are dialled: `jumps` from the phone outwards, then `target`.
public struct ConnectionPlan: Sendable, Hashable {
    public let jumps: [Hop]
    public let target: Hop
    public let route: LastHopRoute

    public init(jumps: [Hop], target: Hop, route: LastHopRoute) {
        self.jumps = jumps
        self.target = target
        self.route = route
    }

    /// `jumps` followed by `target`.
    public var hops: [Hop] { jumps + [target] }
}

extension ConnectionPlan {
    /// The connection goes through at least one jump host (either route).
    public var hasProxyJumps: Bool { !jumps.isEmpty }

    /// Remote Screen's UDP fast path may be tried (#939, L1-7): only when this
    /// device's own socket reaches the target. Behind a jump host, the socket's
    /// peer is the bastion, so no UDP is ever sent.
    public var allowsDirectUDP: Bool { !hasProxyJumps }
}
