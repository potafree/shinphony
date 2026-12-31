/// One observation from a local-network probe session, before classification.
public enum ProbeSignal: Equatable, Sendable {
    /// The browser started. Non-decisive: NWBrowser reaches `.ready`
    /// while the system prompt may still be up, so it never grants.
    case ready
    /// A browse callback with this many results. Only a non-empty set
    /// grants; an empty set keeps the probe waiting.
    case resultsFound(count: Int)
    case waitingPolicyDenied
    case waitingOther
    case failed

    public static let policyDeniedErrorCode: Int32 = -65570

    public static func waiting(errorCode: Int32) -> ProbeSignal {
        errorCode == policyDeniedErrorCode ? .waitingPolicyDenied : .waitingOther
    }

    /// The permission this signal decides, or `nil` while the probe must
    /// keep waiting.
    public var permission: LocalNetworkPermission? {
        switch self {
        case .resultsFound(let count): count > 0 ? .granted : nil
        case .waitingPolicyDenied: .denied
        case .failed: .unknown
        case .ready, .waitingOther: nil
        }
    }
}
