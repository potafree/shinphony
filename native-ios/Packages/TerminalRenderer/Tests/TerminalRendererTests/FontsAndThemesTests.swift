import CoreGraphics
import CoreText
import Foundation
import Metal
import ShinDesign
import ShinModels
import TerminalCore
@testable import TerminalRenderer
import XCTest

enum Appearance {
    static let families: [TerminalFontFamily] = [.jetBrainsMono, .meslo, .firaCode, .hack]
    static let themes: [ShinThemeID] = ShinThemeID.builtIns

    static func fonts(_ family: TerminalFontFamily, pointSize: CGFloat = 13) throws -> FontSet {
        try FontSet.bundled(family, pixelSize: pointSize * 3)
    }

    static let renderDirectory = Support.renderDirectory.appendingPathComponent("nr16")
}

final class FontCatalogTests: XCTestCase {
    func testBundledFontsAreTheFourNerdFontsOfTheFlutterApp() throws {
        let expected: [TerminalFontFamily: (file: String, family: String)] = [
            .jetBrainsMono: ("JetBrainsMonoNerdFont-Regular.ttf", "JetBrainsMono Nerd Font"),
            .meslo: ("MesloLGSNerdFont-Regular.ttf", "MesloLGS Nerd Font"),
            .firaCode: ("FiraCodeNerdFont-Regular.ttf", "FiraCode Nerd Font"),
            .hack: ("HackNerdFont-Regular.ttf", "Hack Nerd Font"),
        ]
        XCTAssertNil(TerminalFontCatalog.fontURL(for: .system))
        for family in Appearance.families {
            let url = try XCTUnwrap(TerminalFontCatalog.fontURL(for: family), "\(family)")
            let want = try XCTUnwrap(expected[family])
            XCTAssertEqual(url.lastPathComponent, want.file)
            let flutterCopy = Support.repoRoot.appendingPathComponent("assets/fonts/\(want.file)")
            XCTAssertEqual(try Data(contentsOf: url), try Data(contentsOf: flutterCopy), "same font file as the Flutter app")
            let fonts = try Appearance.fonts(family)
            XCTAssertEqual(CTFontCopyFamilyName(fonts.styled([]).font) as String, want.family)
            XCTAssertEqual(fonts.pixelSize, 39)
            XCTAssertGreaterThan(fonts.metrics.cellWidth, 15)
            XCTAssertLessThan(fonts.metrics.cellWidth, 30)
            XCTAssertGreaterThan(fonts.metrics.cellHeight, fonts.metrics.cellWidth)
            let powerline = UnicodeScalar(0xE0B0)!
            XCTAssertEqual(CTFontCopyPostScriptName(fonts.font(for: powerline)) as String,
                           CTFontCopyPostScriptName(fonts.styled([]).font) as String, "Nerd glyphs come from the Nerd Font")
        }
        let system = try FontSet.bundled(.system, pixelSize: 39)
        XCTAssertEqual(system.pixelSize, 39)
    }

    func testFallbackChainIsCJKThenEmojiThenSymbols() throws {
        let fonts = try Appearance.fonts(.jetBrainsMono)
        XCTAssertEqual(fonts.fallbackNames, ["PingFangSC-Regular", "AppleColorEmoji", "AppleSymbols"])
        func name(_ text: String) -> String {
            CTFontCopyPostScriptName(fonts.font(for: text.unicodeScalars.first!)) as String
        }
        XCTAssertEqual(name("中"), "PingFangSC-Regular")
        XCTAssertEqual(name("😀"), "AppleColorEmoji")
        XCTAssertEqual(name("𝄞"), "AppleSymbols")
        XCTAssertEqual(name("M"), "JetBrainsMonoNF-Regular")
    }

    func testWideCharactersTakeTwoCellsInEveryFont() throws {
        for family in Appearance.families {
            let fonts = try Appearance.fonts(family)
            let stage = try Stage(cols: 12, rows: 1, fonts: fonts)
            let image = try stage.draw("中a😀b한\u{1B}[?25l")
            XCTAssertEqual(try stage.terminal.rowText(0), "中a😀b한", "\(family)")
            XCTAssertGreaterThan(stage.inkCoverage(image, col: 0, row: 0, span: 2), 2000, "\(family) 中")
            XCTAssertGreaterThan(stage.inkCoverage(image, col: 3, row: 0, span: 2), 2000, "\(family) 😀")
            XCTAssertGreaterThan(stage.inkCoverage(image, col: 6, row: 0, span: 2), 2000, "\(family) 한")
            let plain = try Stage(cols: 12, rows: 1, fonts: fonts)
            let plainImage = try plain.draw("  a  b\u{1B}[?25l")
            for (col, label) in [(2, "a"), (5, "b")] {
                XCTAssertTrue(stage.pixels(image, col: col, row: 0) == plain.pixels(plainImage, col: col, row: 0),
                              "\(family): \(label) keeps its own cell next to the wide glyph")
            }
            XCTAssertTrue(stage.isUniform(image, col: 8, row: 0, span: 4, colour: stage.theme.background), "\(family)")
        }
    }
}

final class ThemeTests: XCTestCase {
    func testBuiltInThemesComeFromTheDesignTokens() throws {
        XCTAssertEqual(TerminalTheme.builtIn(.shinphonyDark), .shinphonyDark)
        for id in ShinThemeID.builtIns {
            let palette = id.theme.terminal
            let theme = TerminalTheme.builtIn(id)
            XCTAssertEqual(theme, TerminalTheme(palette: palette))
            XCTAssertEqual(theme.background & 0xFF_FFFF, ThemeTests.rgb(palette.background))
            XCTAssertEqual(theme.foreground & 0xFF_FFFF, ThemeTests.rgb(palette.foreground))
            XCTAssertEqual(theme.cursor & 0xFF_FFFF, ThemeTests.rgb(palette.cursor))
            XCTAssertEqual(theme.ansi.map { $0 & 0xFF_FFFF }, palette.ansi.map(ThemeTests.rgb))
            XCTAssertEqual(theme.selection >> 24, UInt32((palette.selection.alpha * 255).rounded()))
        }
    }

    static func rgb(_ colour: ShinColor) -> UInt32 {
        func byte(_ value: Double) -> UInt32 { UInt32((value * 255).rounded()) }
        return (byte(colour.red) << 16) | (byte(colour.green) << 8) | byte(colour.blue)
    }

    private static func colourfulScreen(_ stage: Stage) {
        stage.feed("\u{1B}[?25l")
        for index in 0 ..< stage.terminal.rows - 1 {
            stage.feed("\u{1B}[3\(index % 8)mansi\(index)\u{1B}[0m \u{1B}[9\(index % 8);4\((index + 3) % 8)mbright\u{1B}[0m ")
            stage.feed("\u{1B}[38;5;\(16 + index * 5)mcube\u{1B}[0m \u{1B}[38;2;200;100;\(index)mtrue\u{1B}[0m 中文😀 \u{1B}[7mrev\u{1B}[0m\r\n")
        }
    }

    func testThemeChangeSwapsOnlyTheColourTable() throws {
        let stage = try Stage(cols: 120, rows: 40, fonts: Support.fonts(pixelSize: 18))
        ThemeTests.colourfulScreen(stage)
        try stage.frame()
        for _ in 0 ..< 3 { _ = try stage.image() }
        for id in [ShinThemeID.nord, .solarizedLight, .shinphonyDark] {
            let theme = TerminalTheme.builtIn(id)
            try theme.apply(to: stage.terminal)
            stage.renderer.setTheme(theme)
            let stats = try stage.frame()
            XCTAssertEqual(stats.rowsRebuilt, 0, "\(id): no row is rebuilt")
            XCTAssertEqual(stats.glyphsRasterized, 0, "\(id)")
            let image = try stage.image()
            XCTAssertEqual(stage.renderer.lastUploadedRows, 0, "\(id): no instance buffer is uploaded")
            let fresh = try TerminalRenderer(fonts: stage.fonts, theme: theme)
            fresh.apply(try stage.fullSnapshot())
            XCTAssertTrue(image == (try fresh.renderOffscreen(width: stage.width, height: stage.height)),
                          "\(id): same pixels as a renderer built with the new theme")
            XCTAssertTrue(stage.contains(image, col: 0, row: 1, span: 4, colour: theme.ansi[1]), "\(id)")
        }
    }

    func testFaintTextFollowsTheThemeChange() throws {
        let stage = try Stage(cols: 20, rows: 2, fonts: Support.fonts(pixelSize: 18))
        stage.feed("\u{1B}[2mfaint\u{1B}[0m plain\u{1B}[?25l")
        try stage.frame()
        let nord = TerminalTheme.builtIn(.nord)
        try nord.apply(to: stage.terminal)
        stage.renderer.setTheme(nord)
        try stage.frame()
        let image = try stage.image()
        let fresh = try TerminalRenderer(fonts: stage.fonts, theme: nord)
        fresh.apply(try stage.fullSnapshot())
        XCTAssertTrue(image == (try fresh.renderOffscreen(width: stage.width, height: stage.height)))
    }

    func testDefaultColoursChangedByTheProgramStillDraw() throws {
        let stage = try Stage(cols: 20, rows: 2, fonts: Support.fonts(pixelSize: 18))
        stage.feed("text\u{1B}]11;rgb:20/40/60\u{1B}\\\u{1B}]10;rgb:f0/e0/d0\u{1B}\\\u{1B}[?25l")
        try stage.frame()
        let image = try stage.image()
        XCTAssertEqual(Support.distance(image.pixel(x: stage.width - 1, y: stage.height - 1), 0x204060), 0)
        XCTAssertTrue(stage.contains(image, col: 0, row: 0, colour: 0xF0E0D0))
    }
}

final class AppearanceRenderTests: XCTestCase {
    func testR4RendersForFourFontsAndThreeThemesMatchTheReference() throws {
        let width = 393 * 3
        let height = 852 * 3
        var lines: [String] = []
        for family in Appearance.families {
            let fonts = try Appearance.fonts(family)
            let cols = width / fonts.metrics.cellWidth
            let rows = height / fonts.metrics.cellHeight
            for id in Appearance.themes {
                let theme = TerminalTheme.builtIn(id)
                let stage = try Stage(cols: cols, rows: rows, fonts: fonts, theme: theme, width: width, height: height)
                stage.feed(Support.onlcr(try Support.fixture("cjk_emoji.bin")))
                let snapshot = try FrameSnapshot.capture(stage.terminal)
                stage.renderer.apply(snapshot)
                let image = try stage.image()
                let gridRows = try stage.allRows()
                let reference = ReferenceRenderer(fonts: fonts, theme: theme).render(
                    rows: gridRows, cursor: snapshot.cursor, width: width, height: height,
                    defaultBackground: snapshot.defaultBackground)
                let name = "R4-\(family.rawValue)-\(id.rawValue)"
                try image.writePNG(to: Appearance.renderDirectory.appendingPathComponent("\(name).png"))
                try reference.writePNG(to: Appearance.renderDirectory.appendingPathComponent("\(name).reference.png"))
                let difference = SceneDifference.compare(image, reference, rows: gridRows, metrics: fonts.metrics)
                lines.append(String(format: "NR16 render %@ grid=%dx%d cell=%dx%d ink=%d mismatched=%d ratio=%.4f%%",
                                    name, cols, rows, fonts.metrics.cellWidth, fonts.metrics.cellHeight,
                                    difference.inkPixels, difference.mismatchedPixels, difference.ratio * 100))
                XCTAssertGreaterThan(difference.inkPixels, 20000, name)
                XCTAssertLessThanOrEqual(difference.ratio, 0.01, name)
            }
        }
        print(lines.joined(separator: "\n"))
        XCTAssertEqual(lines.count, 12)
    }
}

final class FontSizeTests: XCTestCase {
    func testFontChangeKeepsTheAtlasAndItsGlyphs() throws {
        let small = try Appearance.fonts(.jetBrainsMono, pointSize: 10)
        let large = try Appearance.fonts(.jetBrainsMono, pointSize: 14)
        let stage = try Stage(cols: 40, rows: 6, fonts: small)
        stage.feed("hello 中文 😀 world\u{1B}[?25l")
        try stage.frame()
        let generation = stage.renderer.atlasGeneration
        stage.renderer.setFonts(large)
        XCTAssertEqual(stage.renderer.fonts.pixelSize, 42)
        let grown = stage.renderer.apply(try stage.fullSnapshot())
        XCTAssertGreaterThan(grown.glyphsRasterized, 0)
        stage.renderer.setFonts(small)
        let back = stage.renderer.apply(try stage.fullSnapshot())
        XCTAssertEqual(back.glyphsRasterized, 0, "glyphs of the earlier size are still in the atlas")
        XCTAssertEqual(stage.renderer.atlasGeneration, generation)
        let fresh = try TerminalRenderer(fonts: small, theme: stage.theme)
        fresh.apply(try stage.fullSnapshot())
        XCTAssertTrue(try stage.image() == (try fresh.renderOffscreen(width: stage.width, height: stage.height)))
    }

    func testFontSizeSteps10To24KeepAtlasPeakUnder24MiB() throws {
        let width = 393 * 3
        let height = 852 * 3
        let cjk = Support.onlcr(try Support.fixture("cjk_emoji.bin"))
        let first = try Appearance.fonts(.jetBrainsMono, pointSize: 10)
        let stage = try Stage(cols: width / first.metrics.cellWidth, rows: height / first.metrics.cellHeight,
                              fonts: first, width: width, height: height)
        stage.feed(cjk)
        var peak = 0
        var steps: [String] = []
        for point in 10 ... 24 {
            let fonts = try Appearance.fonts(.jetBrainsMono, pointSize: CGFloat(point))
            stage.renderer.setFonts(fonts)
            try stage.terminal.resize(cols: width / fonts.metrics.cellWidth, rows: height / fonts.metrics.cellHeight)
            let stats = stage.renderer.apply(try stage.fullSnapshot())
            _ = try stage.renderer.renderOffscreen(width: width, height: height)
            peak = max(peak, stage.renderer.atlasBytes)
            steps.append("\(point)pt:\(stats.glyphsRasterized)g/\(stage.renderer.atlasBytes / 1024)KiB")
        }
        print(String(format: "NR16 atlas font steps 10->24 peak=%d bytes (%.2f MiB) generation=%d %@",
                     peak, Double(peak) / 1_048_576, stage.renderer.atlasGeneration, steps.joined(separator: " ")))
        XCTAssertLessThanOrEqual(peak, 24 * 1_048_576)
    }
}

final class MarkedTextTests: XCTestCase {
    func testMarkedTextUsesTheRendererFontOnTheGridBaseline() throws {
        for family in Appearance.families {
            let fonts = try Appearance.fonts(family)
            let stage = try Stage(cols: 12, rows: 3, fonts: fonts)
            stage.feed("\u{1B}[1;3H中文ab\u{1B}[3;3H\u{1B}[?25l")
            try stage.frame()
            stage.renderer.setMarkedText("中文ab", col: 2, row: 1)
            let image = try stage.image()
            let metrics = fonts.metrics
            let frame = try XCTUnwrap(stage.renderer.markedTextFrame)
            XCTAssertEqual(frame, CGRect(x: 2 * metrics.cellWidth, y: metrics.cellHeight,
                                         width: 6 * metrics.cellWidth, height: metrics.cellHeight), "\(family)")
            let grid = MarkedTextTests.inkBox(image, stage: stage, row: 0, above: metrics.underlineY)
            let marked = MarkedTextTests.inkBox(image, stage: stage, row: 1, above: metrics.underlineY)
            let gridBox = try XCTUnwrap(grid, "\(family)")
            let markedBox = try XCTUnwrap(marked, "\(family)")
            let deviation = [gridBox.maxY - markedBox.maxY, gridBox.minY - markedBox.minY,
                             gridBox.minX - markedBox.minX, gridBox.maxX - markedBox.maxX].map(abs).max() ?? 0
            print("NR16 marked text \(family.rawValue) deviation_px=\(deviation) grid=\(gridBox) marked=\(markedBox)")
            XCTAssertLessThanOrEqual(abs(gridBox.maxY - markedBox.maxY), 1, "\(family): same baseline")
            XCTAssertLessThanOrEqual(abs(gridBox.minY - markedBox.minY), 1, "\(family): same size")
            XCTAssertLessThanOrEqual(abs(gridBox.minX - markedBox.minX), 1, "\(family)")
            XCTAssertLessThanOrEqual(abs(gridBox.maxX - markedBox.maxX), 1, "\(family)")
            let underline = metrics.cellHeight + metrics.underlineY
            XCTAssertTrue((2 * metrics.cellWidth ..< 8 * metrics.cellWidth).allSatisfy {
                Support.distance(image.pixel(x: $0, y: underline), stage.theme.foreground) <= 1
            }, "\(family): marked text is underlined")

            stage.renderer.setMarkedText(nil, col: 0, row: 0)
            XCTAssertNil(stage.renderer.markedTextFrame)
            XCTAssertTrue(stage.isUniform(try stage.image(), col: 0, row: 1, span: 12, colour: stage.theme.background))
        }
    }

    static func inkBox(_ image: RenderedImage, stage: Stage, row: Int, above limit: Int? = nil)
        -> (minX: Int, maxX: Int, minY: Int, maxY: Int)? {
        let metrics = stage.metrics
        var box: (minX: Int, maxX: Int, minY: Int, maxY: Int)?
        for y in 0 ..< (limit ?? metrics.cellHeight) {
            for x in 0 ..< image.width where Support.distance(image.pixel(x: x, y: row * metrics.cellHeight + y), stage.theme.background) > 24 {
                if let current = box {
                    box = (min(current.minX, x), max(current.maxX, x), min(current.minY, y), max(current.maxY, y))
                } else {
                    box = (x, x, y, y)
                }
            }
        }
        return box
    }
}

final class ThemeBudgetTests: XCTestCase {
    #if DEBUG
    private static let budgetScale = 10.0
    #else
    private static let budgetScale = 1.0
    #endif

    func testFirstFrameAfterThemeChangeWithin2ms() throws {
        try XCTSkipUnless(
            ProcessInfo.processInfo.environment["SHINPHONY_PERF_BUDGET"] == "1"
                && dlsym(UnsafeMutableRawPointer(bitPattern: -2), "__tsan_init") == nil,
            "wall-clock budget: set SHINPHONY_PERF_BUDGET=1; runs serially via checks.d (M114)")
        let stage = try Stage(cols: 120, rows: 40)
        stage.feed(Support.onlcr(try Support.fixture("agent_stream.bin")))
        stage.feed(Support.onlcr(try Support.fixture("cjk_emoji.bin")))
        try stage.frame()
        let target = try OffscreenTarget(device: stage.renderer.device, width: stage.width, height: stage.height)
        var samples: [Double] = []
        for round in 0 ..< 60 {
            let theme = TerminalTheme.builtIn(ShinThemeID.builtIns[(round + 1) % 3])
            try theme.apply(to: stage.terminal)
            let start = DispatchTime.now().uptimeNanoseconds
            stage.renderer.setTheme(theme)
            stage.renderer.apply(try FrameSnapshot.capture(stage.terminal))
            let commandBuffer = try XCTUnwrap(stage.renderer.commandQueue.makeCommandBuffer())
            stage.renderer.encode(commandBuffer: commandBuffer, target: target.texture)
            commandBuffer.commit()
            samples.append(Double(DispatchTime.now().uptimeNanoseconds - start) / 1e6)
            commandBuffer.waitUntilCompleted()
        }
        samples.sort()
        let p95 = Support.percentile(samples, 0.95)
        print(String(format: "PERF_BUDGET name=terminalrenderer-theme-first-frame-120x40 switches=%d p50_ms=%.3f p95_ms=%.3f max_ms=%.3f p95_budget_ms=%.1f",
                     samples.count, Support.percentile(samples, 0.5), p95, samples.last ?? 0, 2 * ThemeBudgetTests.budgetScale))
        XCTAssertLessThanOrEqual(p95, 2 * ThemeBudgetTests.budgetScale)
    }
}
