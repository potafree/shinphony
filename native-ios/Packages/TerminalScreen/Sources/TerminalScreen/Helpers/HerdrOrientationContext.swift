import AppCore
import Foundation
import Sessions
import ShinHcFormat
import ShinModels

public struct HerdrLineage: Equatable, Sendable {
    public var parentTitle: String
    public var rootTitle: String?
    public var hostTitle: String

    public init(parentTitle: String, rootTitle: String? = nil, hostTitle: String) {
        self.parentTitle = parentTitle
        self.rootTitle = rootTitle
        self.hostTitle = hostTitle
    }

    public var subtitle: String {
        if let rootTitle { return "↳ " + rootTitle + " › " + parentTitle }
        return "↳ " + parentTitle + " · " + hostTitle
    }
}

public struct HerdrOrientationContext: Equatable, Sendable {
    public let ancestry: [HcTerminalRow]
    public let siblings: [HcTerminalRow]
    public let currentTitle: String
    public let currentAddress: String
    public let activity: String?
    public let isStale: Bool

    public init(target: RemoteSessionTarget, serverID: String, treeStore: HerdrTreeStore, labels: [String: String] = [:]) {
        self.init(target: target, snapshot: treeStore.snapshot(for: target, serverID: serverID), labels: labels)
    }

    public init(target: RemoteSessionTarget, snapshot: HerdrTreeSnapshot?, labels: [String: String] = [:]) {
        let matching: HerdrTreeSnapshot?
        if let expected = target.hcCreatedMs, let actual = snapshot?.entries[target.name]?.target.hcCreatedMs,
           expected != actual {
            matching = nil
        } else { matching = snapshot }
        let rows = matching?.rows ?? []
        let indexed = Dictionary(rows.map { ($0.address, $0) }, uniquingKeysWith: { first, _ in first })
        var lineage: [HcTerminalRow] = []
        var visited: Set<String> = [target.name]
        let parent = indexed[target.name]?.parent ?? target.hcParent
        var next = parent
        for _ in 0..<3 {
            guard let address = next, visited.insert(address).inserted,
                  let row = indexed[address], row.isLive else { break }
            lineage.append(row)
            next = row.parent
        }
        func displayRow(_ row: HcTerminalRow) -> HcTerminalRow {
            guard let entry = matching?.entries[row.address] else { return row }
            var copy = row
            copy.name = SessionDisplayTitle.resolve(target: entry.target).primary
            return copy
        }
        ancestry = lineage.map(displayRow)
        siblings = parent.flatMap { parent in
            indexed[parent].map { _ in rows.filter { $0.parent == parent && $0.address != target.name }.map(displayRow) }
        } ?? []
        currentAddress = target.name
        currentTitle = SessionDisplayTitle.resolve(target: target,
            liveTarget: matching?.isStale == false ? matching?.entries[target.name]?.target : nil).primary
        isStale = matching?.isStale ?? true
        let entry = matching?.entries[target.name]
        let folder = (entry?.target.directory ?? target.directory).map { ($0 as NSString).lastPathComponent }
        activity = Self.activity(brief: labels["hc.brief"], title: entry?.status?.title,
                                 message: entry?.status?.msg ?? target.hcMessage,
                                 rowTitle: indexed[target.name]?.name,
                                 template: entry?.template, folder: folder)
    }

    public static func activity(brief: String?, title: String?, message: String?, rowTitle: String?,
                                template: String?, folder: String?) -> String? {
        let candidates: [String?] = [brief, title, message, rowTitle, [template, folder].compactMap { $0 }.joined(separator: " · ")]
        for candidate in candidates {
            guard let candidate else { continue }
            let summary = HcMessageFormatter.summarize(candidate, maxBodyBytes: 1024)
            let source = summary.isHc ? summary.body : candidate
            let clean = String(source.unicodeScalars.prefix(2048).filter {
                !CharacterSet.controlCharacters.contains($0) && !CharacterSet.illegalCharacters.contains($0) &&
                    !(0x202a...0x202e).contains($0.value) && !(0x2066...0x2069).contains($0.value)
            }).trimmingCharacters(in: .whitespacesAndNewlines)
            if !clean.isEmpty { return String(clean.prefix(256)) }
        }
        return nil
    }
}
