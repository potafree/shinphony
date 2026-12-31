import Foundation
import GhosttyVT

extension Terminal {
    public var synchronizedOutput: Bool { mode(DecMode.synchronizedOutput) }

    func emit(_ effect: TerminalEffect) {
        onEffect?(effect)
    }

    func recordPromptMark(_ event: SemanticPromptEvent) {
        guard let tracked = try? track(col: cursorX, row: cursorScreenRow) else { return }
        promptMarks.append((step: event.step, tracked: tracked))
        while promptMarks.count > 512 {
            promptMarks.removeFirst().tracked.close()
        }
    }

    public func visibleRowText(_ viewportRow: Int) throws -> String {
        let bar = scrollbar()
        guard viewportRow >= 0, viewportRow < bar.length else {
            throw TerminalCoreError.invalidRange("viewport row \(viewportRow) is outside the viewport")
        }
        var result = try rowText(bar.offset + viewportRow)
        while result.last == " " { result.removeLast() }
        return result
    }

    public func logicalLineText(row: Int) throws -> String {
        var result = try rowText(row)
        var current = row
        while rowWraps(current), current + 1 < totalRows {
            current += 1
            result += try rowText(current)
        }
        return result
    }

    public func visibleKittyPlacements() throws -> [PlacedImage] {
        _ = try renderState.update(self)
        return renderState.readImages()
    }

    public func promptToPromptText(fromPrompt index: Int) throws -> String? {
        let starts = promptMarks.filter { $0.step == .promptStart }.compactMap { $0.tracked.position }
        guard index >= 0, index < starts.count else { return nil }
        let endRow = index + 1 < starts.count ? starts[index + 1].row - 1 : totalRows - 1
        guard endRow >= starts[index].row else { return "" }
        return try text(SelectionRange(start: CellPos(col: 0, row: starts[index].row),
                                       end: CellPos(col: cols - 1, row: endRow)))
    }

    public func lastCommandOutputText() throws -> String? {
        guard let outputIndex = promptMarks.lastIndex(where: { $0.step == .outputStart }),
              let start = promptMarks[outputIndex].tracked.position else { return nil }
        var endRow = totalRows - 1
        for mark in promptMarks[(outputIndex + 1)...] where mark.step == .promptStart {
            if let next = mark.tracked.position {
                endRow = next.row - 1
            }
            break
        }
        guard endRow >= start.row else { return "" }
        return try text(SelectionRange(start: CellPos(col: 0, row: start.row),
                                       end: CellPos(col: cols - 1, row: endRow)))
    }
}
