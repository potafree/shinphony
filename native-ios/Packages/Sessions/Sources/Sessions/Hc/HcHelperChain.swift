import Foundation
import ShinModels

public enum HcHelperChain {
    public static func resolve(
        _ helper: RemoteSessionTarget,
        lookup: (String) -> RemoteSessionTarget?
    ) -> RemoteSessionTarget {
        guard helper.hasHcIdentity else { return helper }
        var current = helper
        var best = helper
        var visited: Set<String> = [helper.name]
        for _ in 0..<3 {
            guard let parentAddress = current.hcParent, !parentAddress.isEmpty,
                  visited.insert(parentAddress).inserted,
                  let parent = lookup(parentAddress)
            else { break }
            best = parent
            current = parent
        }
        return best
    }

    public static func isFoldedHelper(
        _ target: RemoteSessionTarget, among targets: [RemoteSessionTarget]
    ) -> Bool {
        guard let parent = target.hcParent, parent != target.name else { return false }
        return targets.contains { $0.name == parent }
    }
}
