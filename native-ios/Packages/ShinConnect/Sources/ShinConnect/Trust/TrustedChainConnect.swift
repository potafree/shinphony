/// Connects a plan with one `HostKeyTrust`. When a hop's key was trusted during the attempt and that hop then failed
/// for a transient reason before sign-in (the host dropped while the dialog waited), the plan is dialled once more;
/// the saved key lets the retry pass without asking again. A refused or rejected key is never retried.
public struct TrustedChainConnect: Sendable {
    private let connector: any ChainConnector
    private let trust: HostKeyTrust

    public init(connector: any ChainConnector, trust: HostKeyTrust) {
        self.connector = connector
        self.trust = trust
    }

    public func connect(_ plan: ConnectionPlan, secrets: any HopSecrets) async -> ChainOutcome {
        await trust.beginAttempt()
        let first = await connector.connect(plan, hostKeys: trust, secrets: secrets)
        let trusted = await trust.trustedThisAttempt()
        guard case .failed(let failure) = first, failure.isTransient, trusted.contains(failure.hop) else {
            return first
        }
        await trust.beginAttempt()
        let second = await connector.connect(plan, hostKeys: trust, secrets: secrets)
        if case .failed(let again) = second { return .failed(again.markedRetried()) }
        return second
    }
}
