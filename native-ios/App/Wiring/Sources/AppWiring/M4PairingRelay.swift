import Foundation
import ShinAuth
import ShinConnect
import ShinL10n
import ShinModels
import ShinPairing
import ShinSSH

/// The relay mailbox over HTTPS (`POST https://notify.potafree.net/production/v1/ssh-pair<path>`), as the Flutter
/// build calls it: JSON body, bearer capability, no redirects followed, at most 8 KiB back.
public struct HTTPPairingTransport: PairingTransport {
    public static let base = URL(string: "https://notify.potafree.net/production/v1/ssh-pair")!
    private let session: URLSession
    private let onNetworkError: (@Sendable () async -> Void)?

    public init(session: URLSession = URLSession(configuration: .ephemeral)) {
        self.session = session
        self.onNetworkError = nil
    }

    init(session: URLSession, onNetworkError: (@Sendable () async -> Void)?) {
        self.session = session
        self.onNetworkError = onNetworkError
    }

    public static func request(path: String, auth: String?, body: [String: JSONValue]) throws -> URLRequest {
        var request = URLRequest(url: URL(string: base.absoluteString + path)!, timeoutInterval: 15)
        request.httpMethod = "POST"
        request.assumesHTTP3Capable = false
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        if let auth { request.setValue("Bearer \(auth)", forHTTPHeaderField: "Authorization") }
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        request.httpBody = try encoder.encode(JSONValue.object(body))
        return request
    }

    private func resetSession() async {
        await session.reset()
        await onNetworkError?()
    }

    public func post(_ path: String, auth: String?, body: [String: JSONValue]) async throws -> [String: JSONValue] {
        let request = try Self.request(path: path, auth: auth, body: body)
        let data: Data
        let response: URLResponse
        do {
            (data, response) = try await session.data(for: request)
        } catch let error as URLError {
            if error.code != .cancelled {
                await resetSession()
            }
            throw error
        } catch let error as NSError where error.domain == NSURLErrorDomain {
            if error.code != NSURLErrorCancelled {
                await resetSession()
            }
            throw error
        }
        guard let http = response as? HTTPURLResponse, http.statusCode == 200, data.count <= 8192,
              let object = try? JSONDecoder().decode(JSONValue.self, from: data).objectValue
        else { throw PairingError.invalidResponse }
        return object
    }
}

/// `PairingSession` over `SshPairingClient`: polls the relay every `interval` for the hello and the receipt, and asks
/// `review` to show the exact public key before it is sent.
public actor RelayPairingSession: PairingSession {
    private let client: SshPairingClient
    private let review: @Sendable (String) async -> Bool
    private let requiresFaceID: @Sendable () async -> Bool
    private let interval: Duration
    private var host: SshPairHost?

    /// `requiresFaceID`: the Security setting, read when the key is made (#723: off by default).
    public init(client: SshPairingClient, interval: Duration = .seconds(2),
                requiresFaceID: @escaping @Sendable () async -> Bool = { false },
                review: @escaping @Sendable (String) async -> Bool) {
        self.client = client
        self.interval = interval
        self.requiresFaceID = requiresFaceID
        self.review = review
    }

    public func begin(_ invitation: SshPairInvitation) async throws {
        host = nil
        try await client.begin(invitation)
    }

    private static func isTransientNetworkError(_ error: any Error) -> Bool {
        if let urlError = error as? URLError {
            return urlError.code != .cancelled
        }
        let nsError = error as NSError
        return nsError.domain == NSURLErrorDomain && nsError.code != NSURLErrorCancelled
    }

    public func waitForHello() async throws -> PairingHello {
        while true {
            try Task.checkCancellation()
            let reply: [String: JSONValue]
            do {
                reply = try await client.poll()
            } catch where Self.isTransientNetworkError(error) {
                try Task.checkCancellation()
                if await client.isExpired {
                    _ = try await client.poll()
                    throw PairingError.expired
                }
                try await Task.sleep(for: interval)
                continue
            }
            if let raw = reply["hello"]?.objectValue, let message = PairMessage(json: raw),
               let invitation = await client.invitation {
                let verified = try SshPairHost.verify(invitation, hello: message)
                if let host, host.message.payload != verified.message.payload { throw PairingError.hostChanged }
                host = verified
                return PairingHello(
                    pairingId: invitation.id, name: verified.name, address: verified.address, port: verified.port,
                    username: verified.username, pins: verified.pins, helperHash: verified.helperHash)
            }
            try await Task.sleep(for: interval)
        }
    }

    public func authorize(_ hello: PairingHello) async throws -> PairingKeyGrant {
        guard let host else { throw PairingError.expired }
        let message = try await client.authorize(host: host, biometry: await requiresFaceID(), review: review)
        guard let invitation = await client.invitation, let keyId = await client.keyId else { throw PairingError.expired }
        let values = try invitation.open(message, kind: "key")
        guard values.count == 6, case let .string(publicKey) = values[2] else { throw PairingError.invalidResponse }
        let sasCode = invitation.mode == .qr ? invitation.sas(hello: host.message, key: message) : nil
        return PairingKeyGrant(keyId: keyId.rawValue, publicKey: publicKey, sasCode: sasCode)
    }

    public func waitForReceipt() async throws {
        while true {
            try Task.checkCancellation()
            let reply: [String: JSONValue]
            do {
                reply = try await client.poll()
            } catch where Self.isTransientNetworkError(error) {
                try Task.checkCancellation()
                if await client.isExpired {
                    _ = try await client.poll()
                    throw PairingError.expired
                }
                try await Task.sleep(for: interval)
                continue
            }
            if let raw = reply["receipt"]?.objectValue, let receipt = PairMessage(json: raw),
               let key = await client.keyMessage {
                try await client.verifyReceipt(receipt, key: key)
                return
            }
            try await Task.sleep(for: interval)
        }
    }

    public func complete() async {
        if let key = await client.keyMessage { try? await client.acknowledge(key: key) }
        try? await client.finish()
    }
}

/// Which proof failures are reachability ("Save and verify later" makes sense) and which are trust or login problems
/// (only "Try again"): a changed or untrusted host key, a refused login or a cancelled Face ID never count.
public enum PairingProofClassifier {
    public static func failure(_ cause: ConnectCause, isJump: Bool) -> PairingProofFailure {
        switch cause {
        case .dns, .refused, .unreachable, .reset, .closed, .timeout:
            return .unreachable(isJump ? L10n.Wiring.jumpHostFailed : reachabilityText(cause))
        case .hostKeyChanged, .hostKeyUntrusted, .hostKeySignature:
            return .refused(L10n.Wiring.hostKeyMismatch)
        case .authRejected, .signerFailed, .keyUnavailable:
            return .refused(L10n.Wiring.newKeyRejected)
        case .unlockCancelled:
            return .refused(L10n.Wiring.faceIdCancelledTryAgain)
        default:
            return .refused(L10n.Wiring.keyLoginUnchecked)
        }
    }

    static func reachabilityText(_ cause: ConnectCause) -> String {
        switch cause {
        case .timeout: return L10n.Wiring.connectionTimedOut
        case .reset, .closed: return L10n.Wiring.connectionDropped
        default: return L10n.Wiring.couldNotReachComputer
        }
    }
}

/// Proves the key login with one foreground ensure of the reviewed profile, pinned to the hello's host keys.
public struct EnsurePairingProver: PairingLoginProving {
    private let ensurer: any ConnectionEnsurer

    public init(ensurer: any ConnectionEnsurer) {
        self.ensurer = ensurer
    }

    public func prove(_ profile: ServerProfile, pins: Set<String>) async throws {
        let plan: ConnectionPlan
        do {
            plan = try ConnectionPlan(profile: profile)
        } catch {
            throw PairingProofFailure.refused(L10n.Wiring.checkNameAddressPort)
        }
        let target = EnsureTarget(id: "pair:\(profile.id)", plan: plan, attach: nil, hostPins: pins)
        switch await ensurer.ensureConnected(target, intent: .interactive, entry: .foreground) {
        case .connected:
            return
        case let .failed(failure):
            if case let .connect(connect) = failure.cause {
                throw PairingProofClassifier.failure(connect.cause, isJump: connect.isJump)
            }
            throw PairingProofFailure.unreachable(L10n.Wiring.couldNotReachComputer)
        case .cancelled:
            throw PairingProofFailure.refused(L10n.Wiring.faceIdCancelledTryAgain)
        default:
            throw PairingProofFailure.refused(L10n.Wiring.keyLoginUnchecked)
        }
    }
}

/// The SSH signer for a Secure Enclave device key by id (the dialer's `signer`), or nil when it is not on this device.
public enum DeviceKeySigners {
    public static func signer(_ store: any DeviceKeyStore) -> @Sendable (String) async -> (any SSHSigner)? {
        { id in
            guard let keyID = DeviceKeyID(id), case let .success(key) = await store.signingKey(keyID) else { return nil }
            return try? SecKeyP256Signer(privateKey: key.secKey)
        }
    }
}
