import TerminalCore

enum MarkedText {
    static func cells(_ text: String) -> [CellData] {
        var cells: [CellData] = []
        for character in text {
            var cell = CellData()
            cell.graphemes = String(character)
            cell.foreground = ColorTable.ref(ColorTable.foreground)
            cell.background = ColorTable.ref(ColorTable.background)
            cell.underline = true
            cell.cellWidth = isWide(character) ? 2 : 1
            cells.append(cell)
            if cell.cellWidth == 2 {
                var spacer = CellData()
                spacer.cellWidth = 0
                spacer.foreground = cell.foreground
                spacer.background = cell.background
                spacer.underline = true
                cells.append(spacer)
            }
        }
        return cells
    }

    static func isWide(_ character: Character) -> Bool {
        guard let scalar = character.unicodeScalars.first else { return false }
        if character.unicodeScalars.contains(where: { $0.value == 0xFE0F }) { return true }
        switch scalar.value {
        case 0x1100 ... 0x115F, 0x2E80 ... 0x303E, 0x3041 ... 0x33FF, 0x3400 ... 0x4DBF, 0x4E00 ... 0x9FFF,
             0xA000 ... 0xA4CF, 0xAC00 ... 0xD7A3, 0xF900 ... 0xFAFF, 0xFE30 ... 0xFE4F, 0xFF00 ... 0xFF60,
             0xFFE0 ... 0xFFE6, 0x1_F300 ... 0x1_F64F, 0x1_F900 ... 0x1_F9FF, 0x2_0000 ... 0x3_FFFD:
            return true
        default:
            return false
        }
    }
}
