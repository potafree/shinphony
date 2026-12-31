import CoreGraphics
import CoreText
import Foundation
import TerminalCore

/// One quad. The layout is shared with `Instance` in the shader source.
struct Instance {
    static let solid: UInt32 = 0
    static let coverage: UInt32 = 1
    static let colorGlyph: UInt32 = 2
    static let indexed: UInt32 = 0x100

    var x: Float
    var y: Float
    var width: UInt16
    var height: UInt16
    var u: UInt16 = 0
    var v: UInt16 = 0
    var color: UInt32
    var mode: UInt32

    static func pack(_ argb: UInt32, alpha: UInt32? = nil) -> UInt32 {
        let red = (argb >> 16) & 0xFF
        let green = (argb >> 8) & 0xFF
        let blue = argb & 0xFF
        return red | (green << 8) | (blue << 16) | ((alpha ?? (argb >> 24)) << 24)
    }

    static func rect(x: Int, y: Int, width: Int, height: Int, color: UInt32) -> Instance {
        Instance(x: Float(x), y: Float(y), width: UInt16(clamping: width), height: UInt16(clamping: height),
                 color: color, mode: solid)
    }

    @inline(__always)
    static func opaque(_ value: UInt32) -> (color: UInt32, flag: UInt32) {
        ColorTable.isRef(value) ? (UInt32(ColorTable.slot(value)), indexed) : (pack(value, alpha: 0xFF), 0)
    }

    static func fill(x: Int, y: Int, width: Int, height: Int, value: UInt32) -> Instance {
        let (color, flag) = opaque(value)
        var instance = rect(x: x, y: y, width: width, height: height, color: color)
        instance.mode |= flag
        return instance
    }
}

struct BuiltRow {
    var background: [Instance] = []
    var foreground: [Instance] = []
    var baked = false
}

/// Maps text to atlas entries. Three paths, cheapest first: an ASCII table,
/// a per-scalar cache for characters that never join their neighbours, and
/// CoreText line shaping for clusters and joining scripts.
final class GlyphResolver {
    struct ShapedGlyph {
        var cell: Int
        var entry: AtlasEntry
        var dx: Int
        var dy: Int
    }

    private struct GlyphKey: Hashable {
        var font: UInt32
        var glyph: CGGlyph
        var synthetic: UInt8
    }

    /// The same text split over different cells shapes to different cell
    /// indices, so the cell starts are part of the key (RD-1, NI-P0-4).
    private struct ShapeKey: Hashable {
        var text: String
        var cellStarts: [Int]
        var style: UInt8
    }

    private let fonts: FontSet
    private let atlas: GlyphAtlas
    private let rasterizer = GlyphRasterizer()
    private var ascii = [AtlasEntry?](repeating: nil, count: 4 * 128)
    private var scalars: [UInt64: AtlasEntry] = [:]
    private var glyphs: [GlyphKey: AtlasEntry] = [:]
    private var shaped: [ShapeKey: [ShapedGlyph]] = [:]
    private var fontIDs: [String: UInt32] = [:]
    private(set) var rasterizedGlyphs = 0

    init(fonts: FontSet, atlas: GlyphAtlas) {
        self.fonts = fonts
        self.atlas = atlas
    }

    func forgetEverything() {
        ascii = [AtlasEntry?](repeating: nil, count: 4 * 128)
        scalars.removeAll(keepingCapacity: true)
        glyphs.removeAll(keepingCapacity: true)
        shaped.removeAll(keepingCapacity: true)
    }

    @inline(__always)
    func asciiEntry(_ byte: UInt8, style: GlyphStyle) -> AtlasEntry {
        let index = Int(style.rawValue & 3) * 128 + Int(byte)
        if let entry = ascii[index] { return entry }
        let entry = resolve(UnicodeScalar(byte), style: style)
        ascii[index] = entry
        return entry
    }

    func scalarEntry(_ scalar: UnicodeScalar, style: GlyphStyle) -> AtlasEntry {
        let key = (UInt64(scalar.value) << 2) | UInt64(style.rawValue & 3)
        if let entry = scalars[key] { return entry }
        let entry = resolve(scalar, style: style)
        scalars[key] = entry
        return entry
    }

    private func resolve(_ scalar: UnicodeScalar, style: GlyphStyle) -> AtlasEntry {
        let base = fonts.styled(style)
        let font = fonts.font(for: scalar, style: style)
        var units = Array(String(scalar).utf16)
        var found = [CGGlyph](repeating: 0, count: units.count)
        CTFontGetGlyphsForCharacters(font, &units, &found, units.count)
        let styled = StyledFont(font: font, syntheticBold: base.syntheticBold, syntheticItalic: base.syntheticItalic)
        return entry(styled, glyph: found[0])
    }

    private func entry(_ styled: StyledFont, glyph: CGGlyph) -> AtlasEntry {
        let name = CTFontCopyPostScriptName(styled.font) as String
        let font: UInt32
        if let known = fontIDs[name] {
            font = known
        } else {
            font = UInt32(fontIDs.count)
            fontIDs[name] = font
        }
        let key = GlyphKey(
            font: font, glyph: glyph,
            synthetic: (styled.syntheticBold ? 1 : 0) | (styled.syntheticItalic ? 2 : 0))
        if let entry = glyphs[key] { return entry }
        var placed = AtlasEntry()
        _ = rasterizer.rasterize(styled, glyph: glyph, boldStroke: fonts.syntheticBoldStrokeWidth) { bitmap, pixels in
            placed = atlas.insert(bitmap, pixels: pixels)
        }
        rasterizedGlyphs += 1
        glyphs[key] = placed
        return placed
    }

    /// Shapes the text of consecutive cells as one CoreText line and maps
    /// every glyph back to the cell that holds its first character.
    /// `cellStarts` are the UTF-16 offsets where each cell's text begins.
    func shape(_ text: String, cellStarts: [Int], style: GlyphStyle) -> [ShapedGlyph] {
        let key = ShapeKey(text: text, cellStarts: cellStarts, style: style.rawValue)
        if let known = shaped[key] { return known }
        let base = fonts.styled(style)
        let attributes = [kCTFontAttributeName: base.font] as CFDictionary
        guard let attributed = CFAttributedStringCreate(nil, text as CFString, attributes) else { return [] }
        let line = CTLineCreateWithAttributedString(attributed)
        let cellOffsets = cellStarts.map { CTLineGetOffsetForStringIndex(line, $0, nil) }
        var result: [ShapedGlyph] = []
        for run in CTLineGetGlyphRuns(line) as! [CTRun] {
            let count = CTRunGetGlyphCount(run)
            if count == 0 { continue }
            let runAttributes = CTRunGetAttributes(run) as NSDictionary
            let runFont = runAttributes[kCTFontAttributeName as String].map { $0 as! CTFont } ?? base.font
            let styled = StyledFont(
                font: runFont, syntheticBold: base.syntheticBold, syntheticItalic: base.syntheticItalic)
            var runGlyphs = [CGGlyph](repeating: 0, count: count)
            var positions = [CGPoint](repeating: .zero, count: count)
            var indices = [CFIndex](repeating: 0, count: count)
            CTRunGetGlyphs(run, CFRange(location: 0, length: count), &runGlyphs)
            CTRunGetPositions(run, CFRange(location: 0, length: count), &positions)
            CTRunGetStringIndices(run, CFRange(location: 0, length: count), &indices)
            for index in 0 ..< count {
                var cell = 0
                while cell + 1 < cellStarts.count && cellStarts[cell + 1] <= indices[index] { cell += 1 }
                result.append(ShapedGlyph(
                    cell: cell, entry: entry(styled, glyph: runGlyphs[index]),
                    dx: Int((positions[index].x - cellOffsets[cell]).rounded()),
                    dy: Int(positions[index].y.rounded())))
            }
        }
        if shaped.count > 4096 { shaped.removeAll(keepingCapacity: true) }
        shaped[key] = result
        return result
    }

    /// Scripts and marks whose glyphs depend on their neighbours; everything
    /// else is drawn from its own code point.
    static func joinsNeighbours(_ scalar: UnicodeScalar) -> Bool {
        switch scalar.value {
        case 0x0300 ... 0x036F, 0x0590 ... 0x10FF, 0x1780 ... 0x18AF, 0x1AB0 ... 0x1AFF, 0x1DC0 ... 0x1DFF,
             0x200C ... 0x200D, 0x20D0 ... 0x20FF, 0xA800 ... 0xABFF, 0xFB1D ... 0xFDFF, 0xFE00 ... 0xFE0F,
             0xFE20 ... 0xFE2F, 0xFE70 ... 0xFEFF, 0x1_F1E6 ... 0x1_F1FF, 0x1_F3FB ... 0x1_F3FF,
             0xE_0000 ... 0xE_FFFF:
            return true
        default:
            return false
        }
    }
}

/// Turns one row of cells into quads positioned relative to the row's top
/// left corner: merged background runs, then glyphs, then decorations.
final class RowBuilder {
    private let metrics: CellMetrics
    private let resolver: GlyphResolver
    private let table: ColorTable
    private var baked = false

    private var runText = ""
    private var runCols: [Int] = []
    private var runStarts: [Int] = []
    private var runColors: [UInt32] = []
    private var runStyle: GlyphStyle = []

    init(metrics: CellMetrics, resolver: GlyphResolver, table: ColorTable) {
        self.metrics = metrics
        self.resolver = resolver
        self.table = table
    }

    private func colors(_ cell: CellData) -> (foreground: UInt32, background: UInt32) {
        var foreground = cell.foreground
        var background = cell.background
        if cell.reverse { swap(&foreground, &background) }
        if cell.faint {
            baked = true
            foreground = table.resolve(foreground)
            background = table.resolve(background)
            let red = (((foreground >> 16) & 0xFF) + ((background >> 16) & 0xFF)) / 2
            let green = (((foreground >> 8) & 0xFF) + ((background >> 8) & 0xFF)) / 2
            let blue = ((foreground & 0xFF) + (background & 0xFF)) / 2
            foreground = 0xFF00_0000 | (red << 16) | (green << 8) | blue
        }
        return (foreground, background)
    }

    func build(_ cells: [CellData], defaultBackground: UInt32, into row: inout BuiltRow) {
        row.background.removeAll(keepingCapacity: true)
        row.foreground.removeAll(keepingCapacity: true)
        baked = false
        let cellWidth = metrics.cellWidth
        var backgroundStart = -1
        var backgroundColor: UInt32 = 0
        var underline = LineRun(y: metrics.underlineY, thickness: metrics.underlineThickness, cellWidth: cellWidth)
        var strike = LineRun(y: metrics.strikeY, thickness: metrics.underlineThickness, cellWidth: cellWidth)
        runCols.removeAll(keepingCapacity: true)

        for col in 0 ..< cells.count {
            let cell = cells[col]
            let (foreground, background) = colors(cell)
            if backgroundStart >= 0 && background != backgroundColor {
                flushBackground(from: backgroundStart, to: col, color: backgroundColor, into: &row)
                backgroundStart = -1
            }
            if backgroundStart < 0 && background != defaultBackground {
                backgroundStart = col
                backgroundColor = background
            }

            let visible = !cell.invisible
            underline.step(col: col, on: visible && cell.underline, color: foreground, into: &row.foreground)
            strike.step(col: col, on: visible && cell.strike, color: foreground, into: &row.foreground)

            guard cell.hasText, visible else {
                if !(cell.cellWidth == 2 && !cell.hasText) { flushRun(into: &row) }
                continue
            }
            var style: GlyphStyle = []
            if cell.bold { style.insert(.bold) }
            if cell.italic { style.insert(.italic) }
            let utf8 = cell.graphemes.utf8
            if utf8.count == 1 {
                flushRun(into: &row)
                let byte = utf8.first!
                if byte != 0x20 {
                    emit(resolver.asciiEntry(byte, style: style), x: col * cellWidth, dy: 0, color: foreground, into: &row)
                }
                continue
            }
            let unicode = cell.graphemes.unicodeScalars
            let first = unicode.first!
            if unicode.index(after: unicode.startIndex) == unicode.endIndex && !GlyphResolver.joinsNeighbours(first) {
                flushRun(into: &row)
                emit(resolver.scalarEntry(first, style: style), x: col * cellWidth, dy: 0, color: foreground, into: &row)
                continue
            }
            if !runCols.isEmpty && runStyle != style { flushRun(into: &row) }
            if runCols.isEmpty {
                runText = ""
                runStarts.removeAll(keepingCapacity: true)
                runColors.removeAll(keepingCapacity: true)
                runStyle = style
            }
            runStarts.append(runText.utf16.count)
            runText += cell.graphemes
            runCols.append(col)
            runColors.append(foreground)
        }
        flushRun(into: &row)
        if backgroundStart >= 0 {
            flushBackground(from: backgroundStart, to: cells.count, color: backgroundColor, into: &row)
        }
        underline.finish(into: &row.foreground)
        strike.finish(into: &row.foreground)
        row.baked = baked
    }

    private func flushBackground(from start: Int, to end: Int, color: UInt32, into row: inout BuiltRow) {
        row.background.append(Instance.fill(
            x: start * metrics.cellWidth, y: 0, width: (end - start) * metrics.cellWidth,
            height: metrics.cellHeight, value: color))
    }

    private func flushRun(into row: inout BuiltRow) {
        guard !runCols.isEmpty else { return }
        for glyph in resolver.shape(runText, cellStarts: runStarts, style: runStyle) where glyph.cell < runCols.count {
            emit(glyph.entry, x: runCols[glyph.cell] * metrics.cellWidth + glyph.dx, dy: glyph.dy,
                 color: runColors[glyph.cell], into: &row)
        }
        runCols.removeAll(keepingCapacity: true)
    }

    @inline(__always)
    private func emit(_ entry: AtlasEntry, x: Int, dy: Int, color: UInt32, into row: inout BuiltRow) {
        if entry.isEmpty { return }
        let (packed, flag) = entry.isColor ? (0xFFFF_FFFF, 0) : Instance.opaque(color)
        row.foreground.append(Instance(
            x: Float(x + Int(entry.bearingX)), y: Float(metrics.baseline - dy - Int(entry.bearingY)),
            width: entry.width, height: entry.height, u: entry.u, v: entry.v,
            color: packed, mode: (entry.isColor ? Instance.colorGlyph : Instance.coverage) | flag))
    }

    private struct LineRun {
        let y: Int
        let thickness: Int
        let cellWidth: Int
        var start = -1
        var end = 0
        var color: UInt32 = 0

        init(y: Int, thickness: Int, cellWidth: Int) {
            self.y = y
            self.thickness = thickness
            self.cellWidth = cellWidth
        }

        mutating func step(col: Int, on: Bool, color next: UInt32, into instances: inout [Instance]) {
            if start >= 0 && (!on || next != color) { finish(into: &instances) }
            guard on else { return }
            if start < 0 {
                start = col
                color = next
            }
            end = col + 1
        }

        mutating func finish(into instances: inout [Instance]) {
            guard start >= 0 else { return }
            instances.append(Instance.fill(
                x: start * cellWidth, y: y, width: (end - start) * cellWidth, height: thickness, value: color))
            start = -1
        }
    }
}
