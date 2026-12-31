import Foundation
import OnboardingUI
import ShinL10n
import ShinModels
import ShinPairing

/// The verified host a pairing invitation names (from the signed hello).
public struct PairingHello: Equatable, Sendable {
    public let pairingId: String
    public let name: String
    public let address: String
    public let port: Int
    public let username: String
    public let pins: Set<String>
    public let helperHash: String

    public init(pairingId: String, name: String, address: String, port: Int, username: String, pins: Set<String>,
                helperHash: String) {
        self.pairingId = pairingId
        self.name = name
        self.address = address
        self.port = port
        self.username = username
        self.pins = pins
        self.helperHash = helperHash
    }
}

/// The device key this phone authorised for the computer.
public struct PairingKeyGrant: Equatable, Sendable {
    public let keyId: String
    public let publicKey: String
    public let sasCode: String?

    public init(keyId: String, publicKey: String, sasCode: String? = nil) {
        self.keyId = keyId
        self.publicKey = publicKey
        self.sasCode = sasCode
    }
}

/// One invitation's relay conversation (`SshPairingClient` in the app, a fake in tests).
public protocol PairingSession: Sendable {
    func begin(_ invitation: SshPairInvitation) async throws
    func waitForHello() async throws -> PairingHello
    /// Creates the device key, lets the person review its exact public key, signs and sends the grant.
    /// Throws `PairingError.reviewCancelled` when the person declines.
    func authorize(_ hello: PairingHello) async throws -> PairingKeyGrant
    /// Waits for the computer's verified installation receipt.
    func waitForReceipt() async throws
    /// Acknowledges (best effort) and removes the journal with the invitation secret.
    func complete() async
}

public enum PairingProofFailure: Error, Equatable, Sendable {
    /// The computer could not be reached: "Save and verify later" is offered.
    case unreachable(String)
    /// A trust or login problem: only "Try again".
    case refused(String)
}

/// Proves the new key logs in to the reviewed target, accepting only the hello's host-key pins.
public protocol PairingLoginProving: Sendable {
    func prove(_ profile: ServerProfile, pins: Set<String>) async throws
}

/// `PairingServicing` for the NR-62 pages: review values are checked before anything reaches the computer; the
/// pins always come from the signed hello; a computer is saved only after a proven login (complete) or a
/// reachability failure the person chose to save (pending, pinned).
public actor AppPairingService: PairingServicing {
    public static var approvalCancelled: String { L10n.Wiring.approvalCancelled }

    private let session: any PairingSession
    private let prover: any PairingLoginProving
    private let store: PairedComputerStore
    private var hello: PairingHello?
    private var grant: PairingKeyGrant?
    private var installed = false
    private var lastReview: PairingReviewValues?
    private var finished = false

    public init(session: any PairingSession, prover: any PairingLoginProving, store: PairedComputerStore) {
        self.session = session
        self.prover = prover
        self.store = store
    }

    public func begin(_ invitation: SshPairInvitation) async throws -> PairingCandidate {
        hello = nil
        grant = nil
        installed = false
        finished = false
        lastReview = nil
        try await session.begin(invitation)
        let verified = try await session.waitForHello()
        hello = verified
        return PairingCandidate(
            name: verified.name, username: PairingUser.plainUser(verified.username, computerNames: [verified.name]),
            address: verified.address, port: verified.port, pins: verified.pins.sorted())
    }

    public func confirm(_ candidate: PairingCandidate, review: PairingReviewValues) async throws -> ConnectedComputer {
        try await confirm(candidate, review: review, onSasCode: { _ in })
    }

    public func confirm(_ candidate: PairingCandidate, review: PairingReviewValues,
                        onSasCode: @escaping @Sendable (String) async -> Void) async throws -> ConnectedComputer {
        guard let hello else { throw PairingServiceFailure.failure(L10n.Wiring.scanPairingCodeAgain) }
        let profile = try Self.profile(hello: hello, review: review, keyId: grant?.keyId ?? "")
        lastReview = review
        if grant == nil {
            do {
                grant = try await session.authorize(hello)
            } catch PairingError.reviewCancelled {
                throw PairingServiceFailure.failure(Self.approvalCancelled)
            }
        }
        guard let grant else { throw PairingServiceFailure.failure(Self.approvalCancelled) }
        if !installed {
            if let sas = grant.sasCode {
                await onSasCode(sas)
            }
            try await session.waitForReceipt()
            installed = true
        }
        var proven = profile
        proven.identityKeyId = grant.keyId
        do {
            try await prover.prove(proven, pins: hello.pins)
        } catch let failure as PairingProofFailure {
            switch failure {
            case let .unreachable(message): throw PairingServiceFailure.reachability(message)
            case let .refused(message): throw PairingServiceFailure.failure(message)
            }
        }
        try await store.persist(proven, publicKey: grant.publicKey, phase: PairedComputerStore.complete, pins: nil,
                                helperHash: hello.helperHash)
        await finish()
        return Self.connected(proven)
    }

    public func saveForLater(_ candidate: PairingCandidate, review: PairingReviewValues) async throws -> ConnectedComputer {
        guard let hello, let grant, installed else {
            throw PairingServiceFailure.failure(L10n.Onboarding.cannotSaveYet)
        }
        let profile = try Self.profile(hello: hello, review: review, keyId: grant.keyId)
        try await store.persist(profile, publicKey: grant.publicKey, phase: PairedComputerStore.pending,
                                pins: hello.pins, helperHash: hello.helperHash)
        await finish()
        return Self.connected(profile)
    }

    /// The person left the flow (TF 161): once the key is installed and the pins are known, the computer is kept
    /// like "Save and verify later" (the last review if it was valid, else the hello's values); before that,
    /// nothing changed on the computer and nothing is kept.
    public func leave() async -> ConnectedComputer? {
        guard !finished, let hello, grant != nil, installed else { return nil }
        let fallback = PairingReviewValues(
            name: hello.name, username: PairingUser.plainUser(hello.username, computerNames: [hello.name]),
            address: hello.address, port: hello.port)
        let review = lastReview.flatMap { (try? Self.validate($0)) != nil ? $0 : nil } ?? fallback
        let candidate = PairingCandidate(name: review.name, username: review.username, address: review.address,
                                         port: review.port, pins: hello.pins.sorted())
        return try? await saveForLater(candidate, review: review)
    }

    private func finish() async {
        finished = true
        await session.complete()
    }

    static func validate(_ review: PairingReviewValues) throws {
        let problem = PairingReviewValidator.nameProblem(review.name)
            ?? PairingReviewValidator.addressProblem(review.address)
            ?? PairingReviewValidator.portProblem(String(review.port))
            ?? PairingReviewValidator.userProblem(review.username)
        if let problem { throw PairingServiceFailure.failure(problem + ".") }
    }

    /// The reviewed name, address, port and user; never the pins.
    static func profile(hello: PairingHello, review: PairingReviewValues, keyId: String) throws -> ServerProfile {
        try validate(review)
        return ServerProfile(
            id: "ssh-pair-\(hello.pairingId)", name: review.name.trimmingCharacters(in: .whitespacesAndNewlines),
            host: review.address.trimmingCharacters(in: .whitespacesAndNewlines), port: review.port,
            username: review.username.trimmingCharacters(in: .whitespacesAndNewlines), authMethod: .sshKey,
            identityKeyId: keyId.isEmpty ? nil : keyId, lastHopMode: .proxyJump)
    }

    static func connected(_ profile: ServerProfile) -> ConnectedComputer {
        ConnectedComputer(id: profile.id, name: profile.name, username: profile.username, address: profile.host,
                          port: profile.port)
    }
}
