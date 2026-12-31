import Foundation

public let recentSessionLimit = 4
public let recentSessionMinimumOpen = 3
public let recentMinimumRows = 2

public struct RecentCandidate: Equatable, Sendable {
    public var id: String
    public var serverId: String
    public var focusedAt: Date
    public var needsYou: Bool
    public var connected: Bool

    public init(id: String, serverId: String, focusedAt: Date, needsYou: Bool = false, connected: Bool = false) {
        self.id = id
        self.serverId = serverId
        self.focusedAt = focusedAt
        self.needsYou = needsYou
        self.connected = connected
    }
}

private func recentRank(_ candidate: RecentCandidate) -> Int {
    candidate.needsYou ? 0 : candidate.connected ? 1 : 2
}

private func recentBand(_ candidate: RecentCandidate) -> Int {
    candidate.connected ? 1 : 2
}

private func orderedByBand(
    _ open: [RecentCandidate], currentId: String?,
    rank: (RecentCandidate) -> Int
) -> [RecentCandidate] {
    var position: [String: Int] = [:]
    for (index, candidate) in open.enumerated() where position[candidate.id] == nil {
        position[candidate.id] = index
    }
    return open.filter { $0.id != currentId }.sorted { a, b in
        if rank(a) != rank(b) { return rank(a) < rank(b) }
        if a.focusedAt != b.focusedAt { return a.focusedAt > b.focusedAt }
        return (position[a.id] ?? 0) < (position[b.id] ?? 0)
    }
}

public func recencyOrder(_ open: [RecentCandidate], currentId: String? = nil) -> [RecentCandidate] {
    orderedByBand(open, currentId: currentId, rank: { recentRank($0) })
}

public func recentSessions(_ open: [RecentCandidate], currentId: String? = nil) -> [RecentCandidate] {
    guard open.count >= recentSessionMinimumOpen else { return [] }
    return Array(recencyOrder(open, currentId: currentId).prefix(recentSessionLimit))
}

public func recentRows(_ open: [RecentCandidate], currentId: String? = nil) -> [RecentCandidate] {
    let rows = Array(
        orderedByBand(open.filter { !$0.needsYou }, currentId: currentId, rank: { recentBand($0) })
            .prefix(recentSessionLimit))
    return rows.count >= recentMinimumRows ? rows : []
}

public func recentShowsHost(_ computerCount: Int) -> Bool {
    computerCount > 1
}

public func previousSessionId(
    _ open: [RecentCandidate], currentId: String? = nil, rememberedId: String? = nil
) -> String? {
    if let rememberedId, rememberedId != currentId,
       open.contains(where: { $0.id == rememberedId }) {
        return rememberedId
    }
    var best: RecentCandidate?
    for candidate in open where candidate.id != currentId {
        if best == nil || candidate.focusedAt > best!.focusedAt {
            best = candidate
        }
    }
    return best?.id
}
