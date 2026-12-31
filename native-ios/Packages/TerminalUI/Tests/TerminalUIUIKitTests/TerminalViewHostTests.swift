#if canImport(UIKit)
import CoreText
import HostRender
import TerminalCore
import TerminalRenderer
@testable import TerminalUI
import UIKit
import XCTest

@MainActor
final class TerminalViewHostTests: XCTestCase {
    private func kibibyteOfOutput() -> Data {
        let lines = (1 ... 8).map { "\u{1b}[0m" + String(repeating: "\u{1b}[m", count: 39) + "row \($0)\r\n" }
        return Data(lines.joined().utf8)
    }

    func testTheKeyboardAppearanceFollowsTheViewInterfaceStyle() throws {
        let fonts = FontSet(font: CTFontCreateWithName("Menlo" as CFString, 26, nil))
        let terminal = try Terminal(cols: 20, rows: 4, cellWidth: fonts.metrics.cellWidth,
                                    cellHeight: fonts.metrics.cellHeight, scrollbackLines: 100)
        let view = try TerminalView(terminal: terminal, renderer: try TerminalRenderer(fonts: fonts))
        view.overrideUserInterfaceStyle = .light
        XCTAssertEqual(view.keyboardAppearance, .light)
        view.overrideUserInterfaceStyle = .dark
        XCTAssertEqual(view.keyboardAppearance, .dark)
    }

    func testTerminalViewSizesTheGridToItsBoundsAndTakesOneKibibyte() throws {
        let fonts = FontSet(font: CTFontCreateWithName("Menlo" as CFString, 26, nil))
        let renderer = try TerminalRenderer(fonts: fonts)
        let terminal = try Terminal(cols: 80, rows: 24, cellWidth: fonts.metrics.cellWidth,
                                    cellHeight: fonts.metrics.cellHeight, scrollbackLines: 1000)
        let view = try TerminalView(terminal: terminal, renderer: renderer)
        var resizes: [(Int, Int)] = []
        view.onResize = { resizes.append(($0, $1)) }

        let size = HostRender.Device.iPhone.size
        view.frame = CGRect(origin: .zero, size: size)
        view.layoutIfNeeded()

        let scale = Double(UIScreen.main.scale)
        let horizontalInset = TerminalContentInsets.minimumHorizontal * 2
        let expectedCols = Int(((Double(size.width) - horizontalInset) * scale / Double(fonts.metrics.cellWidth)).rounded(.down))
        let expectedRows = Int((Double(size.height) * scale / Double(fonts.metrics.cellHeight)).rounded(.down))
        XCTAssertGreaterThan(expectedCols, 10)
        XCTAssertGreaterThan(expectedRows, 10)

        let output = kibibyteOfOutput()
        XCTAssertEqual(output.count, 1024)
        view.feed(output)

        XCTAssertEqual(terminal.cols, expectedCols)
        XCTAssertEqual(terminal.rows, expectedRows)
        XCTAssertEqual(resizes.last?.0, expectedCols)
        XCTAssertEqual(resizes.last?.1, expectedRows)
        for row in 0 ..< 8 {
            XCTAssertEqual(try terminal.rowText(row).trimmingCharacters(in: .whitespaces), "row \(row + 1)")
        }
        XCTAssertTrue(view.isFollowingOutput)
    }

    /// FU-JITTER (#466): while following, the Metal layer stays at the top
    /// inset for every chunk of output (it used to jump up a full row on
    /// some chunks and back on the next), before and after a resize.
    func testLiveOutputKeepsTheMetalLayerOnTheGrid() throws {
        var failures: [String] = []
        let scale: CGFloat = 3
        for pointSize in stride(from: 10.0, through: 16.0, by: 0.5) {
            let fonts = FontSet(font: CTFontCreateWithName("Menlo" as CFString, pointSize * scale, nil))
            let renderer = try TerminalRenderer(fonts: fonts)
            let terminal = try Terminal(cols: 80, rows: 24, cellWidth: fonts.metrics.cellWidth,
                                        cellHeight: fonts.metrics.cellHeight, scrollbackLines: 1000)
            let view = try TerminalView(terminal: terminal, renderer: renderer, scale: scale)
            view.frame = CGRect(origin: .zero, size: HostRender.Device.iPhone.size)
            view.layoutIfNeeded()
            func check(_ label: String) {
                let top = CGFloat(view.currentInsets.top)
                if view.metalView.frame.minY != top || view.inRowOffset != 0 || !terminal.viewportAtBottom {
                    failures.append("\(pointSize) pt \(label): layer y \(view.metalView.frame.minY), in-row \(view.inRowOffset), bottom \(terminal.viewportAtBottom)")
                }
            }
            for chunk in 0 ..< 20 {
                view.feed(Data((0 ..< 10).map { "line \(chunk * 10 + $0)\r\n" }.joined().utf8))
                check("chunk \(chunk)")
            }
            view.frame = CGRect(origin: .zero, size: CGSize(width: 320, height: 520))
            view.layoutIfNeeded()
            check("after resize")
            for chunk in 0 ..< 5 {
                view.feed(Data((0 ..< 9).map { "more \(chunk * 9 + $0)\r\n" }.joined().utf8))
                check("resized chunk \(chunk)")
            }
        }
        XCTAssertTrue(failures.isEmpty, "\(failures.count) bad frames, first: \(failures.prefix(5))")
    }
}
#endif
