import CoreGraphics
import TerminalCore

public final class MouseReporter {
    private let encoder: MouseEncoder

    public init() throws {
        encoder = try MouseEncoder()
    }

    deinit { encoder.close() }

    public func report(_ button: MouseButton, action: MouseAction, pixel: CGPoint, terminal: Terminal,
                       cellPixelWidth: Int, cellPixelHeight: Int) throws -> [UInt8] {
        try encoder.sync(from: terminal)
        try encoder.setSize(screenWidth: terminal.cols * cellPixelWidth, screenHeight: terminal.rows * cellPixelHeight,
                            cellWidth: cellPixelWidth, cellHeight: cellPixelHeight)
        encoder.anyButtonPressed = false
        return try encoder.encode(action: action, button: button, x: Double(pixel.x), y: Double(pixel.y))
    }

    public func report(_ button: MouseButton, action: MouseAction, col: Int, row: Int, terminal: Terminal,
                       cellPixelWidth: Int, cellPixelHeight: Int) throws -> [UInt8] {
        let pixel = CGPoint(x: Double(col * cellPixelWidth) + Double(cellPixelWidth) / 2,
                            y: Double(row * cellPixelHeight) + Double(cellPixelHeight) / 2)
        return try report(button, action: action, pixel: pixel, terminal: terminal,
                          cellPixelWidth: cellPixelWidth, cellPixelHeight: cellPixelHeight)
    }
}
