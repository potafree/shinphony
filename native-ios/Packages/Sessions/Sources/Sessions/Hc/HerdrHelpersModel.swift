import Foundation
import ShinModels

/// Canonical priority of a helper in the viewer's strip (#913 §2.2). Lower sorts first.
public enum HerdrHelperRank: Int, Comparable, Sendable, CaseIterable {
    /// `blocked`: needs you.
    case blocked = 0
    /// A live `error`, or a failed `finished` helper (non-zero exit or a reason) within 60 minutes.
    case failed
    /// `done` with an unread turn.
    case unreadDone
    /// `working`.
    case working
    /// `idle`, seen `done`, or a live helper that never reported a status.
    case quiet
    /// Clean `finished` (exit 0) within 15 minutes.
    case recentFinished
    /// Older finished: folded behind the trailing `Finished (N)` chip (OD-1).
    case olderFinished

    public static func < (lhs: Self, rhs: Self) -> Bool { lhs.rawValue < rhs.rawValue }
}

/// One helper in a parent's subtree.
public struct HerdrHelperNode: Equatable, Sendable {
    public var target: RemoteSessionTarget
    /// 1 = direct child of the root, 2–3 = grandchild / great-grandchild.
    public var depth: Int
    /// The helper that spawned this one (the root for depth 1).
    public var parentAddress: String
    public var rank: HerdrHelperRank

    public var address: String { target.name }
    /// The chip's lineage mark: `↳` for grandchildren, nothing for direct children.
    public var lineage: String { depth >= 2 ? "↳" : "" }
}

/// The helpers below one open hc terminal, in strip order (#913 §2.2, §2.4).
public struct HerdrHelperSubtree: Equatable, Sendable {
    public static let maxDepth = 3
    public static let cleanFinishedVisibleMs = 15 * 60_000
    public static let failedFinishedVisibleMs = 60 * 60_000

    public var rootAddress: String
    /// Strip order: depth-1 children in canonical order, each followed at once by its own descendants.
    public var visible: [HerdrHelperNode]
    /// Folded older finished helpers, most recently finished first.
    public var olderFinished: [HerdrHelperNode]

    public init(rootAddress: String, visible: [HerdrHelperNode] = [], olderFinished: [HerdrHelperNode] = []) {
        self.rootAddress = rootAddress
        self.visible = visible
        self.olderFinished = olderFinished
    }

    public var olderFinishedCount: Int { olderFinished.count }
    /// OD-1: the top-bar pill shows only while a helper is visible (old clean finished ones never keep it up).
    public var badgeVisible: Bool { !visible.isEmpty }
    public var badgeCount: Int { visible.count }
    public var attentionCount: Int { visible.filter { $0.rank == .blocked }.count }
    public var allNodes: [HerdrHelperNode] { visible + olderFinished }

    public func node(_ address: String) -> HerdrHelperNode? {
        allNodes.first { $0.address == address }
    }

    /// Builds the subtree rooted at `rootAddress` with a cycle-guarded DFS (at most `maxDepth` hops).
    public static func build(rootAddress: String, terminals: [RemoteSessionTarget], nowMs: Int) -> HerdrHelperSubtree {
        var childrenByParent: [String: [RemoteSessionTarget]] = [:]
        for terminal in terminals where terminal.manager == .hc {
            guard let parent = terminal.hcParent, parent != terminal.name else { continue }
            childrenByParent[parent, default: []].append(terminal)
        }
        var visited: Set<String> = [rootAddress]
        var ordered: [HerdrHelperNode] = []
        func visit(_ parent: String, depth: Int) {
            guard depth <= maxDepth, let children = childrenByParent[parent] else { return }
            let nodes = children.map {
                HerdrHelperNode(target: $0, depth: depth, parentAddress: parent, rank: rank($0, nowMs: nowMs))
            }
            for node in nodes.sorted(by: precedes) where visited.insert(node.address).inserted {
                ordered.append(node)
                visit(node.address, depth: depth + 1)
            }
        }
        visit(rootAddress, depth: 1)
        return HerdrHelperSubtree(
            rootAddress: rootAddress,
            visible: ordered.filter { $0.rank != .olderFinished },
            olderFinished: ordered.filter { $0.rank == .olderFinished }.sorted(by: precedes))
    }

    static func finishedAt(_ target: RemoteSessionTarget) -> Int {
        target.hcFinishedMs ?? target.hcStatusMs ?? target.hcCreatedMs ?? 0
    }

    static func isFailedFinish(_ target: RemoteSessionTarget) -> Bool {
        (target.hcExitCode != nil && target.hcExitCode != 0) || target.hcReason != nil
    }

    public static func rank(_ target: RemoteSessionTarget, nowMs: Int) -> HerdrHelperRank {
        if target.isHcFinished {
            let age = nowMs - finishedAt(target)
            if isFailedFinish(target) {
                return age <= failedFinishedVisibleMs ? .failed : .olderFinished
            }
            return age <= cleanFinishedVisibleMs ? .recentFinished : .olderFinished
        }
        switch target.activity {
        case "blocked": return .blocked
        case "error": return .failed
        case "working": return .working
        case "done": return target.isHcUnread ? .unreadDone : .quiet
        default: return .quiet
        }
    }

    /// Canonical order within a rank. Working chips sort by creation only, so they never swap under a finger
    /// while statuses stream; ties always fall back to creation, then address.
    static func precedes(_ a: HerdrHelperNode, _ b: HerdrHelperNode) -> Bool {
        if a.rank != b.rank { return a.rank < b.rank }
        let createdA = a.target.hcCreatedMs ?? 0
        let createdB = b.target.hcCreatedMs ?? 0
        func tie() -> Bool { createdA != createdB ? createdA < createdB : a.address < b.address }
        switch a.rank {
        case .blocked:
            let sa = a.target.hcStatusMs ?? 0
            let sb = b.target.hcStatusMs ?? 0
            return sa != sb ? sa > sb : tie()
        case .failed:
            // Live errors first, then failed exits by most recent finish.
            let liveA = !a.target.isHcFinished
            let liveB = !b.target.isHcFinished
            if liveA != liveB { return liveA }
            if !liveA {
                let fa = finishedAt(a.target)
                let fb = finishedAt(b.target)
                if fa != fb { return fa > fb }
            }
            return tie()
        case .recentFinished, .olderFinished:
            let fa = finishedAt(a.target)
            let fb = finishedAt(b.target)
            return fa != fb ? fa > fb : tie()
        case .unreadDone, .working, .quiet:
            return tie()
        }
    }

    /// Initial selection when the viewer opens (#913 §2.2): an explicit address, the first blocked helper,
    /// the previous selection, then the first chip.
    public func initialSelection(explicit: String? = nil, previous: String? = nil) -> String? {
        if let explicit, node(explicit) != nil { return explicit }
        if let blocked = visible.first(where: { $0.rank == .blocked }) { return blocked.address }
        if let previous, visible.contains(where: { $0.address == previous }) { return previous }
        return visible.first?.address
    }
}

/// Small LRU of the latest `terminal.read` per helper, so switching chips renders on frame 0 (#913 §2.2).
public struct HerdrReadCache: Equatable, Sendable {
    public static let defaultCapacity = 12
    public let capacity: Int
    private var order: [String] = []
    private var values: [String: HcReadResult] = [:]

    public init(capacity: Int = defaultCapacity) {
        self.capacity = max(1, capacity)
    }

    public subscript(address: String) -> HcReadResult? { values[address] }

    public var count: Int { values.count }
    public var addresses: [String] { order }

    public mutating func put(_ address: String, _ result: HcReadResult) {
        order.removeAll { $0 == address }
        order.append(address)
        values[address] = result
        while order.count > capacity {
            values.removeValue(forKey: order.removeFirst())
        }
    }
}

/// Plain-text shaping of a `terminal.read` transcript for a narrow peek (#913 §2.5). herdr-core renders
/// helpers on a 200-column grid, so full-width box rules wrap into several rows on a phone; this shortens
/// long horizontal rule runs only. Code, tables, CJK text and line endings pass through unchanged.
public enum HerdrTranscriptFormatter {
    /// A run shorter than this is content (`──` in a title, an arrow), never a rule.
    public static let minRuleRun = 16
    static let ruleCharacters: Set<Character> = ["─", "━", "═", "╌", "╍", "┄", "┅", "┈", "┉"]

    public static func format(_ text: String, maxRuleColumns: Int) -> String {
        text.components(separatedBy: "\n")
            .map { clampRules(in: $0, maxColumns: maxRuleColumns) }
            .joined(separator: "\n")
    }

    /// Display columns as a terminal counts them (East Asian wide characters take two).
    static func columns(_ character: Character) -> Int {
        guard let scalar = character.unicodeScalars.first else { return 0 }
        switch scalar.value {
        case 0x1100...0x115F, 0x2E80...0x303E, 0x3041...0x33FF, 0x3400...0x4DBF, 0x4E00...0x9FFF,
             0xA000...0xA4CF, 0xAC00...0xD7A3, 0xF900...0xFAFF, 0xFE30...0xFE4F, 0xFF00...0xFF60,
             0xFFE0...0xFFE6, 0x1F300...0x1F64F, 0x1F900...0x1F9FF, 0x20000...0x3FFFD:
            return 2
        default:
            return 1
        }
    }

    static func clampRules(in line: String, maxColumns: Int) -> String {
        let characters = Array(line)
        // Runs of one rule character, as (start, length).
        var runs: [(start: Int, length: Int)] = []
        var index = 0
        while index < characters.count {
            let character = characters[index]
            var end = index + 1
            if ruleCharacters.contains(character) {
                while end < characters.count, characters[end] == character { end += 1 }
                if end - index >= minRuleRun { runs.append((index, end - index)) }
            }
            index = end
        }
        guard !runs.isEmpty else { return line }
        let width = characters.reduce(0) { $0 + columns($1) }
        var excess = width - max(maxColumns, minRuleRun)
        guard excess > 0 else { return line }
        // Shorten the longest runs first, never below `minRuleRun`.
        var lengths = runs.map(\.length)
        while excess > 0 {
            guard let longest = lengths.indices.max(by: { lengths[$0] < lengths[$1] }),
                  lengths[longest] > minRuleRun
            else { break }
            let second = lengths.enumerated().filter { $0.offset != longest }.map(\.element).max() ?? minRuleRun
            let cut = min(excess, lengths[longest] - max(minRuleRun, min(second, lengths[longest] - 1)))
            lengths[longest] -= max(1, cut)
            excess -= max(1, cut)
        }
        var out = ""
        var cursor = 0
        for (run, length) in zip(runs, lengths) {
            out += String(characters[cursor..<run.start])
            out += String(repeating: characters[run.start], count: length)
            cursor = run.start + run.length
        }
        out += String(characters[cursor...])
        return out
    }
}
