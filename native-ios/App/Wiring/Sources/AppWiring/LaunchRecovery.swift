import Foundation

/// Work a launch must do once per process even when the scene starts the coordinator more than once.
@MainActor
public final class LaunchRecovery {
    private var resumedRevocations = false

    public init() {}

    /// Finishes the device-key removals the last run journaled but did not complete (no SSH: a computer that has not
    /// confirmed yet is left for the person to retry). Returns `false` when this process already resumed them.
    @discardableResult
    public func resumePendingRevocations(_ resume: () async -> Void) async -> Bool {
        guard !resumedRevocations else { return false }
        resumedRevocations = true
        await resume()
        return true
    }
}
