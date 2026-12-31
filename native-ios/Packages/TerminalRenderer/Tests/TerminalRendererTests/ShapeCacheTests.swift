import Foundation
import Metal
import TerminalCore
@testable import TerminalRenderer
import XCTest

/// RD-1 (#610, audit NI-P0-4): the shaping cache was keyed by (text, style)
/// only, so the same text shaped once across 2 cells and later inside 1 cell
/// reused glyphs that pointed at cell 1 and trapped in `flushRun`. Remote
/// output can produce both layouts (a regional-indicator pair printed with
/// and without cursor movement between the halves).
final class ShapeCacheTests: XCTestCase {
    private struct Rig {
        let fonts: FontSet
        let resolver: GlyphResolver
        let builder: RowBuilder
    }

    private func rig() throws -> Rig {
        let fonts = try FontSet.bundled(.jetBrainsMono, pixelSize: 39)
        guard let device = MTLCreateSystemDefaultDevice(), let queue = device.makeCommandQueue() else {
            throw XCTSkip("no Metal device")
        }
        let atlas = try GlyphAtlas(device: device, queue: queue, limits: AtlasLimits())
        let resolver = GlyphResolver(fonts: fonts, atlas: atlas)
        let theme = TerminalTheme.shinphonyDark
        let table = ColorTable(background: theme.background, foreground: theme.foreground, ansi: theme.ansi)
        return Rig(fonts: fonts, resolver: resolver,
                   builder: RowBuilder(metrics: fonts.metrics, resolver: resolver, table: table))
    }

    private func cell(_ text: String, width: Int = 1) -> CellData {
        var cell = CellData()
        cell.graphemes = text
        cell.cellWidth = width
        cell.foreground = 0xFFFF_FFFF
        cell.background = 0xFF00_0000
        return cell
    }

    private func spacer() -> CellData {
        var cell = CellData()
        cell.cellWidth = 2
        cell.background = 0xFF00_0000
        return cell
    }

    private struct Quad: Equatable, CustomStringConvertible {
        let x: Float, y: Float, u: UInt16, v: UInt16, width: UInt16, height: UInt16
        var description: String { "(\(x),\(y) \(width)x\(height))" }
    }

    private func glyphs(_ cells: [CellData], _ rig: Rig) -> [Quad] {
        var row = BuiltRow()
        rig.builder.build(cells, defaultBackground: 0xFF00_0000, into: &row)
        return row.foreground.filter { $0.mode & 0xFF != Instance.solid }
            .map { Quad(x: $0.x, y: $0.y, u: $0.u, v: $0.v, width: $0.width, height: $0.height) }
    }

    /// Each layout pair: the same text spread over 2 cells, then in 1 cell.
    private var layouts: [(name: String, split: [CellData], joined: [CellData])] {
        [
            ("combining marks", [cell("x\u{301}"), cell("y\u{301}")], [cell("x\u{301}y\u{301}")]),
            ("regional indicators",
             [cell("\u{1F1E6}", width: 2), spacer(), cell("\u{1F1E6}", width: 2), spacer()],
             [cell("\u{1F1E6}\u{1F1E6}", width: 2), spacer()]),
        ]
    }

    func testSameTextTwoCellsThenOneCellDoesNotTrapAndMatchesColdShaping() throws {
        for layout in layouts {
            for order in [[layout.split, layout.joined], [layout.joined, layout.split]] {
                let warm = try rig()
                var warmResults: [[Quad]] = []
                for cells in order + order { warmResults.append(glyphs(cells, warm)) }
                for (index, cells) in (order + order).enumerated() {
                    let cold = try rig()
                    let expected = glyphs(cells, cold)
                    XCTAssertFalse(expected.isEmpty, layout.name)
                    // Atlas coordinates differ between rigs; compare placement.
                    XCTAssertEqual(warmResults[index].map { [$0.x, $0.y] }, expected.map { [$0.x, $0.y] },
                                   "\(layout.name) build \(index)")
                }
            }
        }
    }

    func testSplitLayoutPlacesSecondGlyphInSecondCell() throws {
        let rig = try rig()
        let cellWidth = Float(rig.fonts.metrics.cellWidth)
        _ = glyphs([cell("x\u{301}y\u{301}")], rig)
        let split = glyphs([cell("x\u{301}"), cell("y\u{301}")], rig)
        XCTAssertTrue(split.contains { $0.x >= cellWidth }, "split \(split)")
        let joined = glyphs([cell("x\u{301}y\u{301}")], rig)
        XCTAssertEqual(joined.count, split.count)
    }
}
