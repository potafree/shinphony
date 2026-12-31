import CommonCrypto
import CryptoKit
import Foundation

/// The public half of a private key in text form: OpenSSH
/// (`openssh-key-v1`, any cipher, no passphrase needed), PEM (PKCS#1 RSA,
/// SEC1 EC; traditional `Proc-Type: 4,ENCRYPTED` ones are decrypted with
/// the passphrase) and unencrypted PKCS#8 (RSA, EC, Ed25519).
/// `publicKeyBlob` is nil for encrypted PEM without a passphrase and for
/// encrypted PKCS#8, which is not supported.
public struct SSHPrivateKeyInfo: Sendable, Equatable {
    /// The key algorithm, e.g. `ssh-ed25519`, `ecdsa-sha2-nistp384`, `ssh-rsa`.
    public let algorithm: String?
    /// The public key blob (RFC 4253 §6.6).
    public let publicKeyBlob: Data?
    public let isEncrypted: Bool

    /// The refusal for `ENCRYPTED PRIVATE KEY` (PKCS#8 with PBES2).
    public static let encryptedPKCS8Refused = SSHError.invalidPrivateKey(
        code: -16, message: "encrypted PKCS#8 keys are not supported; re-save the key in OpenSSH format (ssh-keygen -p)")

    /// `passphrase` is used only for traditional encrypted PEM; a wrong one
    /// throws `.passphraseIncorrect`.
    public init(_ text: String, passphrase: String? = nil) throws {
        guard let pem = PEMBlock(text) else { throw Self.invalid("no PEM block") }
        switch pem.label {
        case "OPENSSH PRIVATE KEY":
            self = try Self.openSSH(pem.body)
        case "RSA PRIVATE KEY", "EC PRIVATE KEY":
            let parse = pem.label == "RSA PRIVATE KEY" ? Self.pkcs1 : { try Self.sec1($0, curveOID: nil) }
            guard let dek = pem.dekInfo else {
                self = try parse(pem.body)
                return
            }
            guard let passphrase else {
                self.init(algorithm: pem.label == "RSA PRIVATE KEY" ? "ssh-rsa" : nil, publicKeyBlob: nil, isEncrypted: true)
                return
            }
            let plain = try dek.decrypt(pem.body, passphrase: passphrase)
            guard let info = try? parse(plain) else { throw SSHError.passphraseIncorrect }
            self.init(algorithm: info.algorithm, publicKeyBlob: info.publicKeyBlob, isEncrypted: true)
        case "PRIVATE KEY":
            self = try Self.pkcs8(pem.body)
        case "ENCRYPTED PRIVATE KEY":
            self.init(algorithm: nil, publicKeyBlob: nil, isEncrypted: true)
        default:
            throw Self.invalid("unsupported key type \(pem.label)")
        }
    }

    init(algorithm: String?, publicKeyBlob: Data?, isEncrypted: Bool) {
        self.algorithm = algorithm
        self.publicKeyBlob = publicKeyBlob
        self.isEncrypted = isEncrypted
    }

    static func invalid(_ message: String) -> SSHError {
        .invalidPrivateKey(code: -16, message: message)
    }

    private static func openSSH(_ body: Data) throws -> SSHPrivateKeyInfo {
        let magic = Data("openssh-key-v1\0".utf8)
        guard body.starts(with: magic) else { throw invalid("bad openssh-key-v1 magic") }
        var r = SSHReader(body.dropFirst(magic.count))
        guard let cipher = r.string().flatMap({ String(data: $0, encoding: .utf8) }),
              r.string() != nil, r.string() != nil, let count = r.u32(), count >= 1,
              let blob = r.string() else { throw invalid("truncated openssh-key-v1") }
        var b = SSHReader(blob)
        let algorithm = b.string().flatMap { String(data: $0, encoding: .utf8) }
        return SSHPrivateKeyInfo(algorithm: algorithm, publicKeyBlob: blob, isEncrypted: cipher != "none")
    }

    private static func pkcs1(_ der: Data) throws -> SSHPrivateKeyInfo {
        var outer = DERReader(der)
        guard let seq = outer.next(tag: 0x30) else { throw invalid("bad PKCS#1") }
        var r = DERReader(seq)
        guard r.next(tag: 0x02) != nil, let n = r.next(tag: 0x02), let e = r.next(tag: 0x02) else {
            throw invalid("bad PKCS#1")
        }
        let blob = SSHEncoding.string("ssh-rsa") + SSHEncoding.mpint(e) + SSHEncoding.mpint(n)
        return SSHPrivateKeyInfo(algorithm: "ssh-rsa", publicKeyBlob: blob, isEncrypted: false)
    }

    /// SEC1 ECPrivateKey. The curve comes from a named-curve OID or from
    /// explicit ECParameters matched by field prime (macOS `ssh-keygen -m PEM`
    /// writes those, via LibreSSL); only without any parameters is it guessed
    /// from a full-length scalar. An embedded public key must match the scalar.
    private static func sec1(_ der: Data, curveOID: Data?, params: Data? = nil) throws -> SSHPrivateKeyInfo {
        var outer = DERReader(der)
        guard let seq = outer.next(tag: 0x30) else { throw invalid("bad SEC1") }
        var r = DERReader(seq)
        guard r.next(tag: 0x02) != nil, let scalar = r.next(tag: 0x04) else { throw invalid("bad SEC1") }
        var curve = curveOID.flatMap(ECCurve.init(oid:))
        if curveOID != nil, curve == nil { throw invalid("unsupported EC curve") }
        var explicit = params
        var embeddedPoint: Data?
        while let (tag, value) = r.next() {
            if tag == 0xA0 {
                var inner = DERReader(value)
                guard let (ptag, pvalue) = inner.next() else { throw invalid("bad SEC1 parameters") }
                if ptag == 0x06 {
                    guard let named = ECCurve(oid: pvalue) else { throw invalid("unsupported EC curve") }
                    curve = named
                } else if ptag == 0x30 {
                    explicit = pvalue
                }
            } else if tag == 0xA1 {
                var inner = DERReader(value)
                if let bits = inner.next(tag: 0x03), bits.first == 0 { embeddedPoint = bits.dropFirst() }
            }
        }
        if curve == nil, let explicit {
            guard let prime = ECCurve.fieldPrime(ofExplicitParameters: explicit), let named = ECCurve(fieldPrime: prime) else {
                throw invalid("unsupported EC curve (explicit parameters of an unknown curve)")
            }
            curve = named
        }
        guard let curve = curve ?? ECCurve(scalarLength: scalar.count) else {
            throw invalid("unsupported EC curve")
        }
        let point = try curve.publicPoint(scalar: curve.padded(scalar))
        if let embeddedPoint, Data(embeddedPoint) != point {
            throw invalid("EC public key does not match the private key")
        }
        let blob = SSHEncoding.string(curve.algorithm) + SSHEncoding.string(curve.identifier) + SSHEncoding.string(point)
        return SSHPrivateKeyInfo(algorithm: curve.algorithm, publicKeyBlob: blob, isEncrypted: false)
    }

    private static func pkcs8(_ der: Data) throws -> SSHPrivateKeyInfo {
        var outer = DERReader(der)
        guard let seq = outer.next(tag: 0x30) else { throw invalid("bad PKCS#8") }
        var r = DERReader(seq)
        guard r.next(tag: 0x02) != nil, let algSeq = r.next(tag: 0x30), let inner = r.next(tag: 0x04) else {
            throw invalid("bad PKCS#8")
        }
        var alg = DERReader(algSeq)
        guard let oid = alg.next(tag: 0x06) else { throw invalid("bad PKCS#8") }
        switch oid {
        case OID.rsaEncryption:
            return try pkcs1(inner)
        case OID.ecPublicKey:
            switch alg.next() {
            case let (0x06, oid)?: return try sec1(inner, curveOID: oid)
            case let (0x30, explicit)?: return try sec1(inner, curveOID: nil, params: explicit)
            default: return try sec1(inner, curveOID: nil)
            }
        case OID.ed25519:
            var seed = DERReader(inner)
            guard let raw = seed.next(tag: 0x04),
                  let key = try? Curve25519.Signing.PrivateKey(rawRepresentation: raw) else {
                throw invalid("bad Ed25519 PKCS#8")
            }
            let blob = SSHEncoding.string("ssh-ed25519") + SSHEncoding.string(key.publicKey.rawRepresentation)
            return SSHPrivateKeyInfo(algorithm: "ssh-ed25519", publicKeyBlob: blob, isEncrypted: false)
        default:
            throw invalid("unsupported PKCS#8 algorithm")
        }
    }
}

private enum OID {
    static let rsaEncryption = Data([0x2A, 0x86, 0x48, 0x86, 0xF7, 0x0D, 0x01, 0x01, 0x01])
    static let ecPublicKey = Data([0x2A, 0x86, 0x48, 0xCE, 0x3D, 0x02, 0x01])
    static let ed25519 = Data([0x2B, 0x65, 0x70])
    static let p256 = Data([0x2A, 0x86, 0x48, 0xCE, 0x3D, 0x03, 0x01, 0x07])
    static let p384 = Data([0x2B, 0x81, 0x04, 0x00, 0x22])
    static let p521 = Data([0x2B, 0x81, 0x04, 0x00, 0x23])
    static let primeField = Data([0x2A, 0x86, 0x48, 0xCE, 0x3D, 0x01, 0x01])
}

private enum ECCurve {
    case p256, p384, p521

    init?(oid: Data) {
        switch oid {
        case OID.p256: self = .p256
        case OID.p384: self = .p384
        case OID.p521: self = .p521
        default: return nil
        }
    }

    /// The NIST primes p (big-endian, no leading zero) of the curves we support.
    private static let primes: [(ECCurve, Data)] = [
        (.p256, Data([0xFF, 0xFF, 0xFF, 0xFF, 0x00, 0x00, 0x00, 0x01]) + Data(repeating: 0, count: 12)
            + Data(repeating: 0xFF, count: 12)),
        (.p384, Data(repeating: 0xFF, count: 31) + Data([0xFE]) + Data(repeating: 0xFF, count: 4)
            + Data(repeating: 0, count: 8) + Data(repeating: 0xFF, count: 4)),
        (.p521, Data([0x01]) + Data(repeating: 0xFF, count: 65)),
    ]

    init?(fieldPrime: Data) {
        let p = Data(fieldPrime.drop { $0 == 0 })
        guard let match = Self.primes.first(where: { $0.1 == p }) else { return nil }
        self = match.0
    }

    /// ECParameters ::= SEQUENCE { version, fieldID SEQUENCE { prime-field OID, p INTEGER }, ... }
    /// (`body` is the SEQUENCE content). Characteristic-two fields give nil.
    static func fieldPrime(ofExplicitParameters body: Data) -> Data? {
        var r = DERReader(body)
        guard r.next(tag: 0x02) != nil, let fieldID = r.next(tag: 0x30) else { return nil }
        var f = DERReader(fieldID)
        guard f.next(tag: 0x06) == OID.primeField else { return nil }
        return f.next(tag: 0x02)
    }

    /// Scalar length in bytes.
    var size: Int {
        switch self {
        case .p256: return 32
        case .p384: return 48
        case .p521: return 66
        }
    }

    /// Some encoders (LibreSSL's SEC1 writer) drop the scalar's leading zero
    /// bytes; CryptoKit wants exactly `size` bytes.
    func padded(_ scalar: Data) -> Data {
        let trimmed = Data(scalar.drop { $0 == 0 })
        guard trimmed.count <= size else { return scalar }
        return Data(repeating: 0, count: size - trimmed.count) + trimmed
    }

    init?(scalarLength: Int) {
        switch scalarLength {
        case 32: self = .p256
        case 48: self = .p384
        case 66: self = .p521
        default: return nil
        }
    }

    var identifier: String {
        switch self {
        case .p256: return "nistp256"
        case .p384: return "nistp384"
        case .p521: return "nistp521"
        }
    }

    var algorithm: String { "ecdsa-sha2-" + identifier }

    func publicPoint(scalar: Data) throws -> Data {
        do {
            switch self {
            case .p256: return try P256.Signing.PrivateKey(rawRepresentation: scalar).publicKey.x963Representation
            case .p384: return try P384.Signing.PrivateKey(rawRepresentation: scalar).publicKey.x963Representation
            case .p521: return try P521.Signing.PrivateKey(rawRepresentation: scalar).publicKey.x963Representation
            }
        } catch {
            throw SSHPrivateKeyInfo.invalid("bad EC private scalar")
        }
    }
}

private struct PEMBlock {
    let label: String
    let body: Data
    let dekInfo: DEKInfo?

    init?(_ text: String) {
        let lines = text.split(whereSeparator: \.isNewline).map { $0.trimmingCharacters(in: .whitespaces) }
        guard let start = lines.firstIndex(where: { $0.hasPrefix("-----BEGIN ") && $0.hasSuffix("-----") }) else {
            return nil
        }
        let label = String(lines[start].dropFirst(11).dropLast(5))
        guard let end = lines[(start + 1)...].firstIndex(of: "-----END \(label)-----") else { return nil }
        let inner = lines[(start + 1)..<end]
        let encrypted = inner.contains { $0.hasPrefix("Proc-Type:") && $0.contains("ENCRYPTED") }
        let dek = inner.first { $0.hasPrefix("DEK-Info:") }.flatMap { DEKInfo(header: $0) }
        guard !encrypted || dek != nil else { return nil }
        dekInfo = encrypted ? dek : nil
        let base64 = inner.filter { !$0.contains(":") }.joined()
        guard let body = Data(base64Encoded: base64) else { return nil }
        self.label = label
        self.body = body
    }
}

/// Minimal DER reader: definite lengths, single-byte tags.
private struct DERReader {
    private let data: Data
    private var offset = 0

    init(_ data: Data) { self.data = Data(data) }

    mutating func next() -> (UInt8, Data)? {
        guard offset + 2 <= data.count else { return nil }
        let tag = data[offset]
        var length = Int(data[offset + 1])
        var cursor = offset + 2
        if length & 0x80 != 0 {
            let count = length & 0x7F
            guard count >= 1, count <= 4, cursor + count <= data.count else { return nil }
            length = data[cursor..<cursor + count].reduce(0) { ($0 << 8) | Int($1) }
            cursor += count
        }
        guard cursor + length <= data.count else { return nil }
        offset = cursor + length
        return (tag, data.subdata(in: cursor..<cursor + length))
    }

    mutating func next(tag: UInt8) -> Data? {
        guard let (t, value) = next(), t == tag else { return nil }
        return value
    }
}

/// RFC 1421 `DEK-Info` of a traditional OpenSSL PEM: the key is
/// EVP_BytesToKey(MD5, passphrase, salt = first 8 bytes of the IV, 1 round).
private struct DEKInfo {
    let algorithm: CCAlgorithm
    let keyLength: Int
    let iv: Data

    init?(header: String) {
        let value = header.dropFirst("DEK-Info:".count).trimmingCharacters(in: .whitespaces)
        let parts = value.split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) }
        guard parts.count == 2, let iv = Data(hex: parts[1]) else { return nil }
        switch parts[0].uppercased() {
        case "AES-128-CBC": (algorithm, keyLength) = (CCAlgorithm(kCCAlgorithmAES), 16)
        case "AES-192-CBC": (algorithm, keyLength) = (CCAlgorithm(kCCAlgorithmAES), 24)
        case "AES-256-CBC": (algorithm, keyLength) = (CCAlgorithm(kCCAlgorithmAES), 32)
        case "DES-EDE3-CBC": (algorithm, keyLength) = (CCAlgorithm(kCCAlgorithm3DES), 24)
        case "DES-CBC": (algorithm, keyLength) = (CCAlgorithm(kCCAlgorithmDES), 8)
        default: return nil
        }
        let blockSize = algorithm == CCAlgorithm(kCCAlgorithmAES) ? 16 : 8
        guard iv.count == blockSize else { return nil }
        self.iv = iv
    }

    func decrypt(_ body: Data, passphrase: String) throws -> Data {
        let salt = iv.prefix(8)
        var key = Data()
        var block = Data()
        while key.count < keyLength {
            block = Data(Insecure.MD5.hash(data: block + Data(passphrase.utf8) + salt))
            key += block
        }
        key = key.prefix(keyLength)
        var out = Data(count: body.count + iv.count)
        var written = 0
        let outCapacity = out.count
        let status = out.withUnsafeMutableBytes { o in
            body.withUnsafeBytes { b in
                key.withUnsafeBytes { k in
                    iv.withUnsafeBytes { v in
                        CCCrypt(CCOperation(kCCDecrypt), algorithm, CCOptions(kCCOptionPKCS7Padding),
                                k.baseAddress, k.count, v.baseAddress, b.baseAddress, b.count,
                                o.baseAddress, outCapacity, &written)
                    }
                }
            }
        }
        guard status == kCCSuccess else { throw SSHError.passphraseIncorrect }
        return out.prefix(written)
    }
}

private extension Data {
    init?(hex: String) {
        guard hex.count % 2 == 0 else { return nil }
        var bytes = [UInt8]()
        var index = hex.startIndex
        while index < hex.endIndex {
            let next = hex.index(index, offsetBy: 2)
            guard let byte = UInt8(hex[index..<next], radix: 16) else { return nil }
            bytes.append(byte)
            index = next
        }
        self.init(bytes)
    }
}
