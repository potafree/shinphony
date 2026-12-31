import Foundation

/// The user-auth method the server actually accepted (RFC 4252).
public enum SSHAuthMethod: String, Sendable, Equatable {
    case none
    case password
    case publicKey
    case keyboardInteractive
}

/// What a successful `authenticate` call really did. A server that accepts
/// `none` reports `.none` with zero signatures whatever method was asked
/// for (M22 / M45).
public struct SSHAuthResult: Sendable, Equatable {
    public let method: SSHAuthMethod
    /// The signature algorithm named in the signed request, e.g.
    /// `rsa-sha2-512`; nil when nothing was signed.
    public let signatureAlgorithm: String?
    /// Signatures this call produced and sent.
    public let signatures: Int

    public init(method: SSHAuthMethod, signatureAlgorithm: String?, signatures: Int) {
        self.method = method
        self.signatureAlgorithm = signatureAlgorithm
        self.signatures = signatures
    }

    /// True only when the server accepted a signature made with the key.
    public var provesKey: Bool { method == .publicKey && signatures > 0 }

    static let acceptedNone = SSHAuthResult(method: .none, signatureAlgorithm: nil, signatures: 0)
}

/// One prompt of a keyboard-interactive round (RFC 4256 §3.2).
public struct SSHKeyboardInteractivePrompt: Sendable, Equatable {
    public let text: String
    /// False for secrets: the answer must not be shown while typed.
    public let echo: Bool

    public init(text: String, echo: Bool) {
        self.text = text
        self.echo = echo
    }
}

/// One SSH_MSG_USERAUTH_INFO_REQUEST. The responder returns one answer per
/// prompt, in order.
public struct SSHKeyboardInteractiveChallenge: Sendable, Equatable {
    public let name: String
    public let instruction: String
    public let prompts: [SSHKeyboardInteractivePrompt]

    public init(name: String, instruction: String, prompts: [SSHKeyboardInteractivePrompt]) {
        self.name = name
        self.instruction = instruction
        self.prompts = prompts
    }
}

/// Reads the data a public-key user-auth request signs (RFC 4252 §7):
/// session id, byte 50, user, service, "publickey", TRUE, algorithm, key.
enum UserAuthRequest {
    static func signatureAlgorithm(in data: Data) -> String? {
        var r = SSHReader(data)
        guard r.string() != nil, r.byte() == 50, r.string() != nil, r.string() != nil,
              r.string().flatMap({ String(data: $0, encoding: .utf8) }) == "publickey",
              r.byte() == 1, let algorithm = r.string() else { return nil }
        return String(data: algorithm, encoding: .utf8)
    }
}

/// Sequential reader for SSH wire encodings (RFC 4251 §5).
struct SSHReader {
    private let data: Data
    private var offset: Int

    init(_ data: Data) {
        self.data = Data(data)
        offset = 0
    }

    var isAtEnd: Bool { offset >= data.count }

    mutating func byte() -> UInt8? {
        guard offset < data.count else { return nil }
        defer { offset += 1 }
        return data[offset]
    }

    mutating func u32() -> Int? {
        guard offset + 4 <= data.count else { return nil }
        let n = data[offset..<offset + 4].reduce(0) { ($0 << 8) | Int($1) }
        offset += 4
        return n
    }

    mutating func bytes(_ n: Int) -> Data? {
        guard n >= 0, offset + n <= data.count else { return nil }
        defer { offset += n }
        return data.subdata(in: offset..<offset + n)
    }

    mutating func string() -> Data? {
        guard let n = u32() else { return nil }
        return bytes(n)
    }
}
