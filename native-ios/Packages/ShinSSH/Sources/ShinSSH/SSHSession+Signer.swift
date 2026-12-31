import CLibssh2
import Foundation

extension SSHSession {
    /// Public-key authentication where `signer` holds the private key
    /// (SP-06 P2: Secure Enclave). libssh2 first asks the server whether it
    /// accepts the public key; only then is `signer.sign` called, exactly
    /// once per attempt, off the session queue (a Face ID prompt does not
    /// stall the session). A key the server does not accept throws
    /// `.authenticationFailed` without calling the signer; a signer error
    /// throws `.signerFailed` and leaves the session usable for a retry.
    /// A server that accepted `none` returns `.none` without calling it.
    @discardableResult
    public func authenticate(username: String, signer: SSHSigner) async throws -> SSHAuthResult {
        let core = self.core
        let user = CString(username)
        if try await acceptedNone(user) { return .acceptedNone }
        let blob = WriteBuffer(signer.publicKeyBlob)
        let state = SignState(signer: signer, core: core)
        return try await core.run { () throws -> SSHAuthResult? in
            guard let s = core.session else { throw SSHError.closed }
            let rc = blob.base.withMemoryRebound(to: UInt8.self, capacity: blob.count) { key in
                libssh2_userauth_publickey(s, user.ptr, key, blob.count, shinSign, state.abstract)
            }
            if rc == 0 {
                return SSHAuthResult(method: .publicKey,
                                     signatureAlgorithm: state.delivered > 0 ? state.algorithm : nil,
                                     signatures: state.delivered)
            }
            if rc == LIBSSH2_ERROR_EAGAIN { return nil }
            if let e = state.takeSignerError() {
                if let refused = e as? SSHError, refused.kind == .outdatedAlgorithm { throw refused }
                throw SSHError.signerFailed(message: "\(e)")
            }
            throw core.lastError(phase: .auth, code: rc)
        }
    }
}

/// libssh2's sign callback (LIBSSH2_USERAUTH_PUBLICKEY_SIGN_FUNC). Runs on
/// the session queue inside `libssh2_userauth_publickey`.
private let shinSign: @convention(c) (
    OpaquePointer?, UnsafeMutablePointer<UnsafeMutablePointer<UInt8>?>?, UnsafeMutablePointer<Int>?,
    UnsafePointer<UInt8>?, Int, UnsafeMutablePointer<UnsafeMutableRawPointer?>?
) -> Int32 = { _, sig, sigLen, data, dataLen, abstract in
    guard let raw = abstract?.pointee, let sig, let sigLen, let data else { return -1 }
    let state = Unmanaged<SignState>.fromOpaque(raw).takeUnretainedValue()
    return state.callback(sig: sig, sigLen: sigLen, data: Data(bytes: data, count: dataLen))
}

/// Bridges libssh2's synchronous sign callback to the async `SSHSigner`.
///
/// libssh2 1.11 lets the callback return EAGAIN (userauth.c, state
/// `sent1`) and calls it again, with the same data, on the next step. The
/// first call starts the signer in a task and answers EAGAIN; the task
/// stores the result and pumps the session; the next call hands it over.
/// Used only on the session queue (except the task's `sign` call).
final class SignState: @unchecked Sendable {
    let signer: SSHSigner
    let core: SessionCore
    /// The `void **abstract` libssh2 passes back to the callback.
    let abstract: UnsafeMutablePointer<UnsafeMutableRawPointer?>
    private var pendingData: Data?
    private var inFlight = false
    private var result: Result<Data, Error>?
    private var signerError: Error?
    private(set) var delivered = 0
    private(set) var algorithm: String?

    init(signer: SSHSigner, core: SessionCore) {
        self.signer = signer
        self.core = core
        abstract = .allocate(capacity: 1)
        abstract.initialize(to: nil)
        abstract.pointee = Unmanaged.passUnretained(self).toOpaque()
    }

    deinit {
        abstract.deallocate()
    }

    func takeSignerError() -> Error? {
        core.assertOnQueue()
        defer { signerError = nil }
        return signerError
    }

    func callback(sig: UnsafeMutablePointer<UnsafeMutablePointer<UInt8>?>,
                  sigLen: UnsafeMutablePointer<Int>, data: Data) -> Int32 {
        core.assertOnQueue()
        if let result {
            self.result = nil
            inFlight = false
            let expected = pendingData
            pendingData = nil
            guard data == expected else {
                signerError = SSHSignerError.signatureFailed("libssh2 asked to sign different data on retry")
                return -1
            }
            switch result {
            case let .success(blob):
                // libssh2 frees it with its allocator: the default, free(3).
                guard let p = malloc(max(blob.count, 1))?.assumingMemoryBound(to: UInt8.self) else { return -1 }
                blob.copyBytes(to: p, count: blob.count)
                sig.pointee = p
                sigLen.pointee = blob.count
                delivered += 1
                return 0
            case let .failure(error):
                signerError = error
                return -1
            }
        }
        if inFlight { return LIBSSH2_ERROR_EAGAIN }
        algorithm = UserAuthRequest.signatureAlgorithm(in: data)
        if algorithm == "ssh-rsa" {
            signerError = SSHError.outdatedSignatureAlgorithm(algorithm: "ssh-rsa")
            return -1
        }
        inFlight = true
        pendingData = data
        let signer = self.signer
        let core = self.core
        Task.detached { [self] in
            let r: Result<Data, Error>
            do { r = .success(try await signer.sign(data)) } catch { r = .failure(error) }
            core.queue.async {
                self.result = r
                core.pump()
            }
        }
        return LIBSSH2_ERROR_EAGAIN
    }
}
