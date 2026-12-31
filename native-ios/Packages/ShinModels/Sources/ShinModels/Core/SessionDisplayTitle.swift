import Foundation

/// Presentation only. The caller retains the binding, persisted title and route separately.
public struct SessionDisplayTitle: Equatable, Hashable, Sendable {
    public var primary: String
    public var harness: String?
    public var disambiguator: String?

    public init(primary: String, harness: String? = nil, disambiguator: String? = nil) {
        self.primary = primary
        self.harness = harness
        self.disambiguator = disambiguator
    }

    public var metadata: [String] {
        [Self.secondaryHarness(harness, beside: primary), disambiguator].compactMap { $0 }.filter { $0 != primary }
    }

    /// A literal manual name may already contain the badge text. Keep it verbatim and speak that badge once.
    public static func secondaryHarness(_ harness: String?, beside primary: String) -> String? {
        guard let harness else { return nil }
        let name = primary.lowercased()
        let aliases = harnessAliases(harness)
        if aliases.contains(where: {
            let alias = $0.lowercased()
            return name == alias || name.hasPrefix(alias + " — ") || name.hasPrefix(alias + " · ")
        }) { return nil }
        return harness
    }

    public static func boundedName(_ value: String?, max: Int = 512) -> String? {
        guard let value, value.utf16.count <= max,
              !value.unicodeScalars.contains(where: {
                  $0.value < 32 || $0.value == 127 || (0x202a...0x202e).contains($0.value)
                      || (0x2066...0x2069).contains($0.value)
              }) else { return nil }
        let trimmed = value.trimmingCharacters(in: .whitespaces)
        return trimmed.isEmpty ? nil : trimmed
    }

    private static let shellNoise: Set<String> = [
        "terminal", "shell", "zsh", "bash", "fish", "sh", "dash", "ksh", "cmd", "cmd.exe",
        "powershell", "pwsh", "node", "python", "python3"
    ]

    public static func harnessAliases(_ raw: String?) -> [String] {
        guard let value = boundedName(raw)?.lowercased() else { return [] }
        switch value {
        case "claude", "claude code", "claude-code": return ["Claude Code", "claude", "claude-code"]
        case "codex": return ["Codex"]
        case "agy", "antigravity": return ["Antigravity", "agy"]
        case "pi", "π": return ["Pi", "π"]
        case "dsh": return ["dsh"]
        case "omp": return ["omp"]
        default: return shellNoise.contains(value) ? [] : [raw!]
        }
    }

    public static func matchesHarness(_ raw: String?, query: String) -> Bool {
        harnessAliases(raw).contains { $0.lowercased().contains(query) }
    }

    /// Only provider-generated fields enter here. An explicit name is a literal.
    public static func generatedTask(_ value: String?, agent: String?, program: String? = nil) -> String? {
        guard var text = boundedName(value) else { return nil }
        while let first = text.first, first == "✳" || first == "●" ||
                (first.unicodeScalars.count == 1 && (0x2801...0x28ff).contains(first.unicodeScalars.first!.value)) {
            guard text.dropFirst().first?.isWhitespace == true else { break }
            text = String(text.dropFirst()).trimmingCharacters(in: .whitespaces)
        }
        let aliases = harnessAliases(agent) + harnessAliases(program) + Array(shellNoise)
        let known = aliases.map { $0.lowercased() }
        for prefix in known {
            for separator in [" — ", " · "] where text.lowercased().hasPrefix(prefix + separator) {
                text = String(text.dropFirst(prefix.count + separator.count))
            }
        }
        let noise = Set(known + ["claude", "claude code", "claude-code", "codex", "agy", "antigravity", "pi", "π", "dsh", "omp"])
        let lower = text.lowercased()
        guard !noise.contains(lower), !noise.contains(String(lower.drop(while: { $0 == "-" }))),
              lower != program?.lowercased() else { return nil }
        return boundedName(text)
    }

    public static func folder(_ directory: String?) -> String? {
        guard let directory else { return nil }
        return directory.split(whereSeparator: { $0 == "/" || $0 == "\\" }).last.flatMap { boundedName(String($0)) }
    }

    /// Evidence must establish the full HC incarnation. Routing retains its existing, looser matching contract.
    public static func sameVerifiedHCBinding(_ a: RemoteSessionTarget, _ b: RemoteSessionTarget) -> Bool {
        a.hasHcIdentity && b.hasHcIdentity && a.identity == b.identity
    }

    public static func resolve(openTitle: String? = nil, hasCustomTitle: Bool? = nil,
                               target: RemoteSessionTarget?, liveTarget: RemoteSessionTarget? = nil,
                               serverName: String? = nil) -> Self {
        let live = liveTarget.flatMap { candidate in
            target.map { sameVerifiedHCBinding($0, candidate) } == true ? candidate : nil
        }
        let facts = live ?? target
        let harness = harnessAliases(facts?.agent).first
        if let openTitle, hasCustomTitle != false {
            return Self(primary: openTitle, harness: harness)
        }
        guard let target, target.manager == .hc else {
            return Self(primary: openTitle ?? target?.title ?? serverName ?? "", harness: harness)
        }
        let explicitName = if let live, live.hcNameKnown {
            boundedName(live.hcName)
        } else if target.hasHcIdentity {
            boundedName(target.hcName)
        } else {
            boundedName(facts?.hcName)
        }
        let primary = explicitName
            ?? boundedName(facts?.hcSpace)
            ?? folder(facts?.directory)
            ?? target.name
        return Self(primary: primary, harness: harness)
    }

    public struct Sibling: Sendable {
        public let id: String
        public let title: SessionDisplayTitle
        public let host: String
        public let address: String

        public init(id: String, title: SessionDisplayTitle, host: String, address: String) {
            self.id = id
            self.title = title
            self.host = host
            self.address = address
        }
    }

    /// Call with the complete visible sibling set before applying any search filter.
    public static func disambiguate(_ siblings: [Sibling]) -> [String: Self] {
        var result: [String: Self] = [:]
        for group in Dictionary(grouping: siblings, by: { $0.title.primary }).values {
            for sibling in group {
                var title = sibling.title
                let sameHarness = group.filter { $0.title.harness == title.harness }
                if sameHarness.count > 1 {
                    let sameHost = sameHarness.filter { $0.host == sibling.host }
                    if sameHost.count == 1 {
                        title.disambiguator = sibling.host
                    } else {
                        let sameAddress = sameHost.filter { $0.address == sibling.address }.sorted { $0.id < $1.id }
                        let address = sibling.address
                        if sameAddress.count > 1, let ordinal = sameAddress.firstIndex(where: { $0.id == sibling.id }) {
                            title.disambiguator = [address, "#\(ordinal + 1)"].filter { !$0.isEmpty }.joined(separator: " ")
                        } else {
                            title.disambiguator = address
                        }
                    }
                }
                result[sibling.id] = title
            }
        }
        return result
    }
}
