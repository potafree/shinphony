import Foundation

/// Output kept while the app is in the background. It never holds more than `limit` bytes: the oldest output is
/// dropped first and the number of dropped bytes is reported once, before what was kept.
struct BackgroundOutputBuffer {
    let limit: Int
    private var chunks: [Data] = []
    private(set) var heldBytes = 0
    private(set) var droppedBytes = 0

    init(limit: Int) {
        self.limit = max(0, limit)
    }

    mutating func append(_ data: Data) {
        guard !data.isEmpty else { return }
        var kept = data
        if kept.count > limit {
            droppedBytes += kept.count - limit
            kept = Data(kept.suffix(limit))
        }
        if !kept.isEmpty {
            chunks.append(kept)
            heldBytes += kept.count
        }
        while heldBytes > limit, let oldest = chunks.first {
            chunks.removeFirst()
            heldBytes -= oldest.count
            droppedBytes += oldest.count
        }
    }

    mutating func noteDropped(_ bytes: Int) {
        droppedBytes += max(0, bytes)
    }

    mutating func discard() {
        chunks.removeAll()
        heldBytes = 0
        droppedBytes = 0
    }

    mutating func drain() -> [TerminalOutput] {
        var output: [TerminalOutput] = droppedBytes > 0 ? [.gap(droppedBytes: droppedBytes)] : []
        output += chunks.map(TerminalOutput.bytes)
        chunks.removeAll()
        heldBytes = 0
        droppedBytes = 0
        return output
    }
}
