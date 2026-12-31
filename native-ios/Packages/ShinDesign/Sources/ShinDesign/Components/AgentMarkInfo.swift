import Foundation

/// The mark a row shows for a known agent, or the terminal fallback when nil.
public struct ShinAgentMarkInfo: Sendable, Hashable {
    public var monogram: String
    public var name: String

    public init(monogram: String, name: String) {
        self.monogram = monogram
        self.name = name
    }

    public static func known(_ agent: String?) -> ShinAgentMarkInfo? {
        let value = (agent ?? "").trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if value.isEmpty { return nil }
        if value.contains("claude") { return ShinAgentMarkInfo(monogram: "Cl", name: "Claude Code") }
        if value.contains("codex") { return ShinAgentMarkInfo(monogram: "Cx", name: "Codex") }
        if value == "agy" || value.contains("antigravity") {
            return ShinAgentMarkInfo(monogram: "Ag", name: "Antigravity")
        }
        if value == "dsh" || value.hasPrefix("dsh") {
            return ShinAgentMarkInfo(monogram: "ds", name: "dsh")
        }
        if value == "pi" || value.hasPrefix("π") {
            return ShinAgentMarkInfo(monogram: "π", name: "pi")
        }
        if value == "omp" || value.hasSuffix("omp") {
            return ShinAgentMarkInfo(monogram: "om", name: "omp")
        }
        return nil
    }
}
