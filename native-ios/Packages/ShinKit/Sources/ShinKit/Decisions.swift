/// An input that arrives asynchronously (entitlement, saved servers, inventory, a host's answer), as a decision function
/// receives it (M91). `unknown` means "not resolved yet": it is neither `no` nor an error, and a destructive or
/// user-visible branch is never taken on it.
public enum Tri: Sendable, Hashable, CaseIterable {
    case unknown
    case yes
    case no
}

/// Why a connection is being made. Every entry point that shows a session passes one to the single ensure-connected
/// path (M92); there is no default.
public enum ConnectIntent: Sendable, Hashable, CaseIterable {
    /// The user asked for it (tap, retry, pull to refresh). Prompts are allowed.
    case interactive
    /// The app decided by itself (return to foreground, polling, restore). It must not prompt (M28): when a credential
    /// or host key needs the user, the path answers "needs user" without calling `CredentialGate.unlock` or
    /// `HostKeyPrompt.decide`.
    case silent
}

/// Which machine of a connection chain a credential, host key or failure belongs to. Kept on every result so that a
/// jump host's problem is never reported as the target's, and the target's secret is never offered to a jump host.
public enum HopScope: Sendable, Hashable {
    case target
    /// Zero-based position in the jump chain, counted from the phone.
    case jump(index: Int)
}
