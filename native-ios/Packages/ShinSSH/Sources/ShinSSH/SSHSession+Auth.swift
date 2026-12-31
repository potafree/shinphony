import CLibssh2
import Foundation

extension SSHSession {
    /// Methods the server offers for `username` (`none` auth request).
    /// Empty if the server already accepted `none`.
    public func authenticationMethods(username: String) async throws -> [String] {
        let core = self.core
        let user = CString(username)
        return try await core.run { try core.stepNoneRequest(user) }
    }

    /// Password authentication. A wrong password throws
    /// `SSHError.authenticationFailed` and leaves the session usable for
    /// another attempt.
    @discardableResult
    public func authenticate(username: String, password: String) async throws -> SSHAuthResult {
        let core = self.core
        let user = CString(username)
        if try await acceptedNone(user) { return .acceptedNone }
        let pass = CString(password)
        try await core.run { () throws -> Void? in
            guard let s = core.session else { throw SSHError.closed }
            let rc = libssh2_userauth_password_ex(s, user.ptr, user.length32, pass.ptr, pass.length32, nil)
            return try core.check(rc, phase: .auth) ? () : nil
        }
        return SSHAuthResult(method: .password, signatureAlgorithm: nil, signatures: 0)
    }

    /// Public-key authentication with a private key in memory (OpenSSH,
    /// PEM or PKCS#8; ed25519, ECDSA P-256/384/521, RSA).
    ///
    /// The public half is offered first without a signature to learn which
    /// signature algorithm the request will carry; RSA is signed only with
    /// `rsa-sha2-256` / `rsa-sha2-512`, and a server that accepts only
    /// `ssh-rsa` throws `.outdatedSignatureAlgorithm` before anything is
    /// signed. Passphrase problems throw `.passphraseRequired` /
    /// `.passphraseIncorrect` (local, M52); encrypted PKCS#8 throws
    /// `SSHPrivateKeyInfo.encryptedPKCS8Refused`.
    @discardableResult
    public func authenticate(username: String, privateKey: String, passphrase: String? = nil) async throws -> SSHAuthResult {
        let given = passphrase.flatMap { $0.isEmpty ? nil : $0 }
        let info = try SSHPrivateKeyInfo(privateKey, passphrase: given)
        if info.isEncrypted && given == nil { throw SSHError.passphraseRequired }
        guard let blob = info.publicKeyBlob else { throw SSHPrivateKeyInfo.encryptedPKCS8Refused }
        let phrase = given.map(CString.init)
        let core = self.core
        let user = CString(username)
        if try await acceptedNone(user) { return .acceptedNone }

        let algorithm: String
        switch try await probe(user: user, blob: blob) {
        case .acceptedWithoutSignature:
            return SSHAuthResult(method: .publicKey, signatureAlgorithm: nil, signatures: 0)
        case let .willSign(name):
            if name == "ssh-rsa" { throw SSHError.outdatedSignatureAlgorithm(algorithm: name) }
            algorithm = name
        }

        let key = CString(privateKey)
        do {
            try await core.run { () throws -> Void? in
                guard let s = core.session else { throw SSHError.closed }
                let rc = libssh2_userauth_publickey_frommemory(
                    s, user.ptr, user.length, nil, 0, key.ptr, key.length, phrase?.ptr)
                return try core.check(rc, phase: .auth) ? () : nil
            }
        } catch let error as SSHError where error.kind == .privateKey && info.isEncrypted {
            throw SSHError.passphraseIncorrect
        }
        return SSHAuthResult(method: .publicKey, signatureAlgorithm: algorithm, signatures: 1)
    }

    /// True when the server accepted `none` (asked once per session).
    func acceptedNone(_ user: CString) async throws -> Bool {
        let core = self.core
        return try await core.run { () throws -> Bool? in
            guard let s = core.session else { throw SSHError.closed }
            if core.offeredAuthMethods != nil { return libssh2_userauth_authenticated(s) != 0 }
            return try core.stepNoneRequest(user).map { $0.isEmpty && libssh2_userauth_authenticated(s) != 0 }
        }
    }

    enum ProbeOutcome: Equatable {
        case willSign(algorithm: String)
        case acceptedWithoutSignature
    }

    /// Offers `blob` and stops at the sign step: the data libssh2 asks to
    /// sign names the algorithm it chose. A rejected key throws.
    private func probe(user: CString, blob: Data) async throws -> ProbeOutcome {
        let core = self.core
        let key = WriteBuffer(blob)
        let state = ProbeState()
        return try await core.run { () throws -> ProbeOutcome? in
            guard let s = core.session else { throw SSHError.closed }
            let rc = key.base.withMemoryRebound(to: UInt8.self, capacity: key.count) { k in
                libssh2_userauth_publickey(s, user.ptr, k, key.count, shinProbeSign, state.abstract)
            }
            if rc == LIBSSH2_ERROR_EAGAIN { return nil }
            if rc == 0 { return .acceptedWithoutSignature }
            if let algorithm = state.algorithm { return .willSign(algorithm: algorithm) }
            throw core.lastError(phase: .auth, code: rc)
        }
    }
}

extension SessionCore {
    /// One step of `libssh2_userauth_list`; records the offered methods.
    func stepNoneRequest(_ user: CString) throws -> [String]? {
        assertOnQueue()
        guard let s = session else { throw SSHError.closed }
        if let list = libssh2_userauth_list(s, user.ptr, user.length32) {
            let methods = String(cString: list).split(separator: ",").map(String.init)
            offeredAuthMethods = methods
            return methods
        }
        if libssh2_userauth_authenticated(s) != 0 {
            offeredAuthMethods = []
            return []
        }
        if libssh2_session_last_errno(s) == LIBSSH2_ERROR_EAGAIN { return nil }
        throw lastError(phase: .auth)
    }
}

/// Holds the algorithm read by the probe's sign callback. Session queue only.
final class ProbeState: @unchecked Sendable {
    let abstract: UnsafeMutablePointer<UnsafeMutableRawPointer?>
    var algorithm: String?

    init() {
        abstract = .allocate(capacity: 1)
        abstract.initialize(to: nil)
        abstract.pointee = Unmanaged.passUnretained(self).toOpaque()
    }

    deinit {
        abstract.deallocate()
    }
}

private let shinProbeSign: @convention(c) (
    OpaquePointer?, UnsafeMutablePointer<UnsafeMutablePointer<UInt8>?>?, UnsafeMutablePointer<Int>?,
    UnsafePointer<UInt8>?, Int, UnsafeMutablePointer<UnsafeMutableRawPointer?>?
) -> Int32 = { _, _, _, data, dataLen, abstract in
    guard let raw = abstract?.pointee, let data else { return -1 }
    let state = Unmanaged<ProbeState>.fromOpaque(raw).takeUnretainedValue()
    state.algorithm = UserAuthRequest.signatureAlgorithm(in: Data(bytes: data, count: dataLen)) ?? "unknown"
    return -1
}
