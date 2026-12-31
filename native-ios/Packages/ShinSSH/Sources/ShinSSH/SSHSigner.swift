import CryptoKit
import Foundation
import Security

/// A private key that lives outside libssh2 and signs SSH user-auth
/// requests itself (SP-06 P2): a Secure Enclave key on a device, a software
/// key in tests. `SSHSession.authenticate(username:signer:)` hands libssh2
/// the public key and answers its sign callback with `sign(_:)`.
public protocol SSHSigner: AnyObject, Sendable {
    /// The public key blob (RFC 4253 §6.6), e.g. `ecdsa-sha2-nistp256`.
    var publicKeyBlob: Data { get }

    /// Signs `data` (session id + user-auth request, RFC 4252 §7) and
    /// returns the algorithm-specific signature blob *without* the outer
    /// algorithm name; for ECDSA that is `mpint r || mpint s` (RFC 5656
    /// §3.1.2). May take as long as a Face ID prompt; it never runs on the
    /// session queue.
    func sign(_ data: Data) async throws -> Data
}

extension SSHSigner {
    /// OpenSSH fingerprint of the public key (`SHA256:…`).
    public var fingerprint: String { SSHHostKey(blob: publicKeyBlob).sha256Fingerprint }

    /// The key algorithm (`ecdsa-sha2-nistp256`).
    public var algorithm: String { SSHHostKey(blob: publicKeyBlob).algorithm }

    /// One `authorized_keys` line for this key.
    public func authorizedKeyLine(comment: String) -> String {
        "\(algorithm) \(publicKeyBlob.base64EncodedString()) \(comment)"
    }
}

/// Errors from the signers in this file.
public enum SSHSignerError: Error, Sendable, CustomStringConvertible {
    case unsupportedKey(String)
    case signatureFailed(String)

    public var description: String {
        switch self {
        case let .unsupportedKey(m): return "unsupported key: \(m)"
        case let .signatureFailed(m): return "signature failed: \(m)"
        }
    }
}

/// P-256 (`ecdsa-sha2-nistp256`) with a `SecKey` private key, signed by
/// `SecKeyCreateSignature(.ecdsaSignatureMessageX962SHA256)`. This is the
/// Secure Enclave path: a Secure Enclave key is a `SecKey` whose operations
/// run in the enclave and may show Face ID. Host
/// tests use a software `SecKey` on exactly this code path.
public final class SecKeyP256Signer: SSHSigner, @unchecked Sendable {
    public let privateKey: SecKey
    public let publicKeyBlob: Data

    public init(privateKey: SecKey) throws {
        guard let attrs = SecKeyCopyAttributes(privateKey) as? [String: Any],
              (attrs[kSecAttrKeyType as String] as? String) == (kSecAttrKeyTypeECSECPrimeRandom as String),
              (attrs[kSecAttrKeySizeInBits as String] as? Int) == 256 else {
            throw SSHSignerError.unsupportedKey("not a P-256 key")
        }
        guard let pub = SecKeyCopyPublicKey(privateKey) else {
            throw SSHSignerError.unsupportedKey("no public key")
        }
        var error: Unmanaged<CFError>?
        guard let x963 = SecKeyCopyExternalRepresentation(pub, &error) as Data? else {
            throw SSHSignerError.unsupportedKey(error.map { "\($0.takeRetainedValue())" } ?? "no external representation")
        }
        self.privateKey = privateKey
        self.publicKeyBlob = SSHEncoding.ecdsaP256PublicKeyBlob(x963: x963)
    }

    public func sign(_ data: Data) async throws -> Data {
        // SecKeyCreateSignature blocks for as long as biometry takes: run it
        // on a global queue, never on the caller's executor. (Captures self,
        // which is Sendable; a bare SecKey is not.)
        let der: Data = try await withCheckedThrowingContinuation { cont in
            DispatchQueue.global(qos: .userInitiated).async { [self] in
                var error: Unmanaged<CFError>?
                if let sig = SecKeyCreateSignature(privateKey, .ecdsaSignatureMessageX962SHA256, data as CFData, &error) as Data? {
                    cont.resume(returning: sig)
                } else if let error {
                    cont.resume(throwing: error.takeRetainedValue() as Error)
                } else {
                    cont.resume(throwing: SSHSignerError.signatureFailed("SecKeyCreateSignature returned nil"))
                }
            }
        }
        let raw = try P256.Signing.ECDSASignature(derRepresentation: der).rawRepresentation
        return SSHEncoding.ecdsaSignatureBlob(raw: raw)
    }
}

/// P-256 with a CryptoKit software key (tests, and keys imported as data).
public final class SoftwareP256Signer: SSHSigner, @unchecked Sendable {
    public let privateKey: P256.Signing.PrivateKey
    public let publicKeyBlob: Data

    public init(privateKey: P256.Signing.PrivateKey) {
        self.privateKey = privateKey
        self.publicKeyBlob = SSHEncoding.ecdsaP256PublicKeyBlob(x963: privateKey.publicKey.x963Representation)
    }

    public func sign(_ data: Data) async throws -> Data {
        let sig = try privateKey.signature(for: data)
        return SSHEncoding.ecdsaSignatureBlob(raw: sig.rawRepresentation)
    }
}

/// SSH wire encodings (RFC 4251 §5).
enum SSHEncoding {
    static func u32(_ n: Int) -> Data {
        Data([UInt8(truncatingIfNeeded: n >> 24), UInt8(truncatingIfNeeded: n >> 16),
              UInt8(truncatingIfNeeded: n >> 8), UInt8(truncatingIfNeeded: n)])
    }

    static func string(_ bytes: Data) -> Data { u32(bytes.count) + bytes }
    static func string(_ s: String) -> Data { string(Data(s.utf8)) }

    /// Unsigned big-endian magnitude → mpint: no redundant leading zeros, one
    /// 0x00 when the high bit is set; zero is the empty string.
    static func mpint(_ magnitude: Data) -> Data {
        var m = Data(magnitude.drop(while: { $0 == 0 }))
        if let first = m.first, first & 0x80 != 0 { m.insert(0, at: 0) }
        return string(m)
    }

    static func ecdsaP256PublicKeyBlob(x963: Data) -> Data {
        string("ecdsa-sha2-nistp256") + string("nistp256") + string(x963)
    }

    /// `raw` is CryptoKit's 64-byte r || s.
    static func ecdsaSignatureBlob(raw: Data) -> Data {
        let r = Data(raw.prefix(32)), s = Data(raw.suffix(from: raw.startIndex + 32))
        return mpint(r) + mpint(s)
    }
}
