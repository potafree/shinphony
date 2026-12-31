import Foundation
import TerminalCore

/// The colours that follow the theme, as a small table the shader reads:
/// the default background and foreground the terminal reports, then the 16
/// ANSI colours of the theme. Cells keep a reference to a slot instead of
/// the colour, so a theme change rewrites this table and nothing else.
final class ColorTable {
    static let background = 0
    static let foreground = 1
    static let ansiBase = 2
    static let slotCount = 18

    private(set) var values: [UInt32]
    private(set) var packed: [UInt32]
    private var lookup: [UInt32: UInt32] = [:]
    private var lastColour: UInt32 = 0
    private var lastResult: UInt32 = 0

    init(background: UInt32, foreground: UInt32, ansi: [UInt32]) {
        values = []
        packed = []
        _ = update(background: background, foreground: foreground, ansi: ansi)
    }

    @inline(__always)
    static func ref(_ slot: Int) -> UInt32 { 0x0100_0000 | UInt32(slot) }

    @inline(__always)
    static func isRef(_ value: UInt32) -> Bool { value >> 24 == 0x01 }

    @inline(__always)
    static func slot(_ value: UInt32) -> Int { Int(value & 0xFFFF) }

    @inline(__always)
    func resolve(_ value: UInt32) -> UInt32 {
        ColorTable.isRef(value) ? values[ColorTable.slot(value)] : value
    }

    func update(background: UInt32, foreground: UInt32, ansi: [UInt32]) -> Bool {
        let next = ([background, foreground] + ansi.prefix(16)).map { 0xFF00_0000 | $0 }
        guard next != values else { return false }
        values = next
        packed = next.map { Instance.pack($0, alpha: 0xFF) }
        lookup.removeAll(keepingCapacity: true)
        for (slot, colour) in next.enumerated() where lookup[colour] == nil {
            lookup[colour] = ColorTable.ref(slot)
        }
        lastColour = 0
        lastResult = 0
        return true
    }

    /// The slot reference for a resolved colour, or the colour itself when no
    /// slot holds it. `hint` is what the same cell held before: when that slot
    /// still yields the colour it is kept, so two slots with equal colours
    /// (bright red = red in some themes) keep their identity.
    @inline(__always)
    func translate(_ colour: UInt32, hint: UInt32) -> UInt32 {
        if ColorTable.isRef(hint) && values[ColorTable.slot(hint)] == colour { return hint }
        if colour == lastColour { return lastResult }
        let result = lookup[colour] ?? colour
        lastColour = colour
        lastResult = result
        return result
    }

    func translate(_ cells: [CellData], previous: [CellData]) -> [CellData] {
        var out = cells
        for index in out.indices {
            let before = index < previous.count ? previous[index] : CellData()
            out[index].foreground = translate(out[index].foreground, hint: before.foreground)
            out[index].background = translate(out[index].background, hint: before.background)
        }
        return out
    }
}
