import Foundation
import Metal
import TerminalCore
@testable import TerminalRenderer
import XCTest

/// FU-JITTER (#466) hypothesis 3: glyphs from different paths (ASCII table,
/// per-scalar fallback fonts, CoreText-shaped clusters) must share one
/// baseline, so a row mixing them does not look ragged and a glyph does not
/// move when its row is rebuilt.
final class RowBaselineTests: XCTestCase {
    /// ASCII, CJK (fallback font), an emoji (colour font), a combining
    /// cluster and a ZWJ sequence (both shaped), then ASCII again.
    private let mixed = "Ab 中文字 😀 e\u{301}x 👩\u{200D}💻 gy|"

    private struct Glyph {
        let col: Int
        let baseline: Float
    }

    /// Builds row 0 of a terminal showing `text` and returns, for every
    /// glyph quad, its baseline in device pixels from the row top
    /// (quad top + the glyph's bearing above the baseline).
    private func baselines(_ text: String, pixelSize: CGFloat) throws -> (glyphs: [Glyph], metrics: CellMetrics) {
        let fonts = try FontSet.bundled(.jetBrainsMono, pixelSize: pixelSize)
        guard let device = MTLCreateSystemDefaultDevice(), let queue = device.makeCommandQueue() else {
            throw XCTSkip("no Metal device")
        }
        let atlas = try GlyphAtlas(device: device, queue: queue, limits: AtlasLimits())
        let resolver = GlyphResolver(fonts: fonts, atlas: atlas)
        let theme = TerminalTheme.shinphonyDark
        let table = ColorTable(background: theme.background, foreground: theme.foreground, ansi: theme.ansi)
        let builder = RowBuilder(metrics: fonts.metrics, resolver: resolver, table: table)

        let terminal = try Terminal(cols: 40, rows: 2, cellWidth: fonts.metrics.cellWidth,
                                    cellHeight: fonts.metrics.cellHeight, scrollbackLines: 10)
        try theme.apply(to: terminal)
        terminal.write(Array(text.utf8))
        let snapshot = try FrameSnapshot.capture(terminal)
        let cells = try XCTUnwrap(snapshot.dirtyRows.first { $0.viewportRow == 0 }).cells

        var bearing: [UInt64: Int16] = [:]
        func key(_ u: UInt16, _ v: UInt16, color: Bool) -> UInt64 {
            UInt64(u) << 17 | UInt64(v) << 1 | (color ? 1 : 0)
        }
        func note(_ entry: AtlasEntry) {
            guard !entry.isEmpty else { return }
            bearing[key(entry.u, entry.v, color: entry.isColor)] = entry.bearingY
        }
        for cell in cells where cell.hasText {
            let scalars = Array(cell.graphemes.unicodeScalars)
            if cell.graphemes.utf8.count == 1 {
                note(resolver.asciiEntry(cell.graphemes.utf8.first!, style: []))
            } else if scalars.count == 1 && !GlyphResolver.joinsNeighbours(scalars[0]) {
                note(resolver.scalarEntry(scalars[0], style: []))
            } else {
                resolver.shape(cell.graphemes, cellStarts: [0], style: []).forEach { note($0.entry) }
            }
        }

        var row = BuiltRow()
        builder.build(cells, defaultBackground: snapshot.defaultBackground, into: &row)
        var glyphs: [Glyph] = []
        for quad in row.foreground where quad.mode & 0xFF != Instance.solid {
            let color = quad.mode & 0xFF == Instance.colorGlyph
            let bearingY = try XCTUnwrap(bearing[key(quad.u, quad.v, color: color)], "quad at x \(quad.x) has no known entry")
            glyphs.append(Glyph(col: Int(quad.x) / fonts.metrics.cellWidth, baseline: quad.y + Float(bearingY)))
        }
        return (glyphs, fonts.metrics)
    }

    func testMixedScriptRowKeepsOneBaselineAtTwoAndThreeX() throws {
        for scale in [2.0, 3.0] {
            for pointSize in [11.0, 13.0, 15.0, 17.0] {
                let (glyphs, metrics) = try baselines(mixed, pixelSize: CGFloat(pointSize * scale))
                let label = "\(pointSize) pt @\(Int(scale))x"
                XCTAssertGreaterThanOrEqual(glyphs.count, 12, label)
                let values = glyphs.map(\.baseline)
                let spread = (values.max() ?? 0) - (values.min() ?? 0)
                XCTAssertEqual(spread, 0, "\(label): baselines \(Set(values).sorted()) by col \(glyphs.map { ($0.col, $0.baseline) })")
                XCTAssertEqual(values.first, Float(metrics.baseline), label)
            }
        }
    }

    /// Rebuilding the same row after other glyphs (fallback fonts) were
    /// loaded puts every glyph on the same pixel again.
    func testRowRebuiltAfterFallbackFontsLoadKeepsItsBaseline() throws {
        let first = try baselines("plain ascii row", pixelSize: 39)
        let after = try baselines("plain ascii row", pixelSize: 39)
        XCTAssertEqual(first.glyphs.map(\.baseline), after.glyphs.map(\.baseline))
        let mixedFirst = try baselines(mixed, pixelSize: 39)
        XCTAssertEqual(Set(mixedFirst.glyphs.map(\.baseline)), Set(first.glyphs.map(\.baseline)))
    }
}
