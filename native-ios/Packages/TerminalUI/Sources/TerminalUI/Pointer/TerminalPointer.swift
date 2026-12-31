import CoreGraphics
import Foundation
import TerminalCore

public enum PointerButton: Equatable {
    case primary, secondary, middle
}

public enum PointerPress: Equatable {
    /// The program tracks the mouse and got the press.
    case reported
    /// A primary click on a terminal that does not report it: focus the
    /// input; a drag from here selects.
    case focus
    /// A secondary click the program does not get: show the long-press menu.
    case openMenu(CGPoint)
    case none
}

public enum WheelResult: Equatable {
    /// Scroll the local scrollback by this many points (positive = newer).
    case scrollback(Double)
    /// Arrow keys or wheel reports went to the program.
    case sent(Int)
    case none
}

public enum PointerShape: Equatable {
    case textBeam, arrow
}

/// iPad pointer input for one terminal, platform-neutral: clicks and
/// drags become mouse reports when the program tracks the mouse and
/// selection otherwise, a secondary click opens the long-press menu, and
/// wheel deltas follow `TerminalController.scrollRoute`. Points are grid
/// points (inset-relative), like `TerminalController`'s.
public final class TerminalPointer {
    public let controller: TerminalController
    /// Nothing goes to the program; selection and local scrollback still work.
    public var isReadOnly = false
    private let encoder: MouseEncoder?
    private var heldButton: MouseButton?
    private var selectionAnchor: CellPos?
    private var selectionDragged = false
    private var wheelDispatcher = WheelScrollDispatcher(lineHeight: 1)

    public init(controller: TerminalController) {
        self.controller = controller
        encoder = try? MouseEncoder()
    }

    private var reportsToProgram: Bool { !isReadOnly && controller.reportsMouseClicks }

    public var shape: PointerShape { reportsToProgram ? .arrow : .textBeam }

    @discardableResult
    public func press(_ button: PointerButton, at point: CGPoint, mods: KeyMods = []) -> PointerPress {
        if reportsToProgram {
            let mouseButton = Self.mouseButton(button)
            let bytes = report(mouseButton, .press, at: point, mods: mods)
            if !bytes.isEmpty {
                heldButton = mouseButton
                controller.onSend?(Data(bytes))
                return .reported
            }
        }
        switch button {
        case .primary:
            controller.selection.viewportTopRow = controller.terminal.scrollbar().offset
            selectionAnchor = controller.selection.cell(at: point)
            selectionDragged = false
            return .focus
        case .secondary:
            return .openMenu(point)
        case .middle:
            return .none
        }
    }

    @discardableResult
    public func drag(to point: CGPoint, mods: KeyMods = []) -> Bool {
        if let held = heldButton {
            guard reportsToProgram else { return false }
            let bytes = report(held, .motion, at: point, mods: mods)
            guard !bytes.isEmpty else { return false }
            controller.onSend?(Data(bytes))
            return true
        }
        guard let anchor = selectionAnchor else { return false }
        if !selectionDragged {
            controller.selection.range = SelectionRange(start: anchor, end: anchor)
            selectionDragged = true
        }
        controller.dragHandle(.end, to: point)
        return true
    }

    @discardableResult
    public func release(_ button: PointerButton, at point: CGPoint, mods: KeyMods = []) -> Bool {
        if let held = heldButton {
            heldButton = nil
            guard reportsToProgram else { return false }
            let bytes = report(held, .release, at: point, mods: mods)
            guard !bytes.isEmpty else { return false }
            controller.onSend?(Data(bytes))
            return true
        }
        if selectionAnchor != nil, !selectionDragged, button == .primary, controller.hasSelection {
            controller.clearSelection()
        }
        selectionAnchor = nil
        selectionDragged = false
        return false
    }

    @discardableResult
    public func hover(at point: CGPoint, mods: KeyMods = []) -> Bool {
        guard reportsToProgram, heldButton == nil, controller.terminal.mouseTracking == .any else { return false }
        let bytes = report(nil, .motion, at: point, mods: mods)
        guard !bytes.isEmpty else { return false }
        controller.onSend?(Data(bytes))
        return true
    }

    /// `deltaY` is the scroll distance in points, positive toward newer
    /// output (a wheel turned down, two fingers moved up).
    @discardableResult
    public func wheel(deltaY: Double, at point: CGPoint) -> WheelResult {
        guard deltaY.isFinite, deltaY != 0 else { return .none }
        if controller.scrollRoute == .scrollback { return .scrollback(deltaY) }
        guard !isReadOnly else { return .none }
        wheelDispatcher.lineHeight = Double(controller.cellSize.height)
        wheelDispatcher.moveTo(wheelDispatcher.targetOffset + deltaY)
        let events = wheelDispatcher.takeAll()
        guard events != 0, controller.sendScrollEvents(events, at: point) else { return .none }
        return .sent(events)
    }

    public func endWheel() {
        wheelDispatcher.reset()
    }

    static func mouseButton(_ button: PointerButton) -> MouseButton {
        switch button {
        case .primary: return .left
        case .secondary: return .right
        case .middle: return .middle
        }
    }

    func report(_ button: MouseButton?, _ action: MouseAction, at point: CGPoint, mods: KeyMods = []) -> [UInt8] {
        guard let encoder else { return [] }
        let terminal = controller.terminal
        let cellWidth = controller.cellPixelWidth
        let cellHeight = controller.cellPixelHeight
        let scale = controller.scale
        return (try? {
            try encoder.sync(from: terminal)
            try encoder.setSize(screenWidth: terminal.cols * cellWidth, screenHeight: terminal.rows * cellHeight,
                                cellWidth: cellWidth, cellHeight: cellHeight)
            encoder.anyButtonPressed = heldButton != nil
            return try encoder.encode(action: action, button: button, x: Double(point.x) * scale,
                                      y: Double(point.y) * scale, mods: mods)
        }()) ?? []
    }
}
