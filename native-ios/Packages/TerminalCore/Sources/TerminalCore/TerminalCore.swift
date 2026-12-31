import Foundation
import GhosttyVT

/// Swift wrapper over libghostty-vt, ported from
/// `packages/ghostty_vt/lib/src/terminal*.dart` + `input.dart` + `png.dart`.
/// No UIKit: testable on the Mac host.
public enum TerminalCoreError: Error, Equatable {
    case ghostty(operation: String, code: Int32)
    case invalidRange(String)
    case injected(stage: String)

    static func check(_ result: GhosttyResult, _ operation: String) throws {
        if result != GHOSTTY_SUCCESS {
            throw TerminalCoreError.ghostty(operation: operation, code: result.rawValue)
        }
    }
}

/// Text attributes and colours for one cell, in the form a renderer wants.
/// Mirrors Dart `CellData`; colours are packed 0xAARRGGBB.
public struct CellData: Equatable {
    public var graphemes: String = ""
    public var cellWidth: Int = 1
    public var foreground: UInt32 = 0
    public var background: UInt32 = 0
    public var bold = false
    public var italic = false
    public var underline = false
    public var faint = false
    public var strike = false
    public var reverse = false
    public var invisible = false

    public init() {}
    public var hasText: Bool { !graphemes.isEmpty }
}

/// A cell in screen coordinates: `col`, and `row` counted from the oldest
/// row still in scrollback (row 0). Mirrors Dart `GhosttyCellPos`.
public struct CellPos: Equatable, Hashable {
    public var col: Int
    public var row: Int
    public init(col: Int, row: Int) {
        self.col = col
        self.row = row
    }
}

/// A run of cells between two ends, both included. Mirrors Dart
/// `GhosttySelectionRange`.
public struct SelectionRange: Equatable {
    public var start: CellPos
    public var end: CellPos
    public var rectangle: Bool
    public init(start: CellPos, end: CellPos, rectangle: Bool = false) {
        self.start = start
        self.end = end
        self.rectangle = rectangle
    }
}

/// One cell read through a grid reference. Mirrors Dart `GhosttyCellInfo`.
/// Colours are as written, unresolved: 0 for default, otherwise
/// `kind << 24 | value` (1 = palette index, 2 = 0xRRGGBB).
public struct CellInfo: Equatable {
    public var codepoints: [UInt32]
    public var width: Int
    public var bold: Bool
    public var italic: Bool
    public var faint: Bool
    public var blink: Bool
    public var inverse: Bool
    public var invisible: Bool
    public var strikethrough: Bool
    /// The SGR 4 underline style, 0 when none.
    public var underline: Int
    public var hyperlink: String?
    public var foreground: UInt32 = 0
    public var background: UInt32 = 0
    /// A wide-character *spacer head*: the empty last cell a wide character
    /// leaves at the row edge when it wraps to the next row (P2-2). It
    /// carries no character, so tap-to-move counts it as 0.
    public var isSpacerHead: Bool = false

    public init(codepoints: [UInt32], width: Int, bold: Bool, italic: Bool, faint: Bool,
                blink: Bool, inverse: Bool, invisible: Bool, strikethrough: Bool,
                underline: Int, hyperlink: String?, foreground: UInt32 = 0, background: UInt32 = 0,
                isSpacerHead: Bool = false) {
        self.codepoints = codepoints
        self.width = width
        self.bold = bold
        self.italic = italic
        self.faint = faint
        self.blink = blink
        self.inverse = inverse
        self.invisible = invisible
        self.strikethrough = strikethrough
        self.underline = underline
        self.hyperlink = hyperlink
        self.foreground = foreground
        self.background = background
        self.isSpacerHead = isSpacerHead
    }

    public var text: String {
        String(String.UnicodeScalarView(codepoints.compactMap { UnicodeScalar($0) }))
    }
    public var hasText: Bool { !codepoints.isEmpty }
}

/// One image the render state wants drawn. Mirrors Dart `PlacedImage`.
public struct PlacedImage: Equatable {
    public var imageId: UInt32
    public var imageGeneration: UInt64
    public var placementId: UInt32
    public var layer: Int32
    public var z: Int32
    public var col: Int32
    public var row: Int32
    public var columns: UInt32
    public var rows: UInt32
    public var offsetX: UInt32
    public var offsetY: UInt32
    public var pixelWidth: UInt32
    public var pixelHeight: UInt32
    public var sourceX: UInt32
    public var sourceY: UInt32
    public var sourceWidth: UInt32
    public var sourceHeight: UInt32
    public init(imageId: UInt32, imageGeneration: UInt64, placementId: UInt32, layer: Int32, z: Int32,
                col: Int32, row: Int32, columns: UInt32, rows: UInt32, offsetX: UInt32, offsetY: UInt32,
                pixelWidth: UInt32, pixelHeight: UInt32, sourceX: UInt32, sourceY: UInt32,
                sourceWidth: UInt32, sourceHeight: UInt32) {
        self.imageId = imageId
        self.imageGeneration = imageGeneration
        self.placementId = placementId
        self.layer = layer
        self.z = z
        self.col = col
        self.row = row
        self.columns = columns
        self.rows = rows
        self.offsetX = offsetX
        self.offsetY = offsetY
        self.pixelWidth = pixelWidth
        self.pixelHeight = pixelHeight
        self.sourceX = sourceX
        self.sourceY = sourceY
        self.sourceWidth = sourceWidth
        self.sourceHeight = sourceHeight
    }
}

/// Decoded RGBA pixels of one Kitty image. Mirrors Dart `KittyImagePixels`.
public struct KittyImagePixels {
    public var width: UInt32
    public var height: UInt32
    public var rgba: [UInt8]
    public var generation: UInt64
    public init(width: UInt32, height: UInt32, rgba: [UInt8], generation: UInt64) {
        self.width = width
        self.height = height
        self.rgba = rgba
        self.generation = generation
    }
}

/// A row returned by dirty-row iteration: its viewport row and cells.
public struct DirtyRow {
    public var viewportRow: Int
    public var cells: [CellData]
    public init(viewportRow: Int, cells: [CellData]) {
        self.viewportRow = viewportRow
        self.cells = cells
    }
}

/// Bar, block, underline or hollow block, as DECSCUSR last set it.
public enum CursorStyle: Equatable {
    case bar, block, underline, blockHollow

    init(_ raw: GhosttyCursorStyle) {
        switch raw {
        case GHOSTTY_CURSOR_STYLE_BAR: self = .bar
        case GHOSTTY_CURSOR_STYLE_BLOCK: self = .block
        case GHOSTTY_CURSOR_STYLE_UNDERLINE: self = .underline
        case GHOSTTY_CURSOR_STYLE_BLOCK_HOLLOW: self = .blockHollow
        default: self = .block
        }
    }
}

/// OSC 133 shell-integration steps. Mirrors Dart `GhosttyPromptStep`.
public enum PromptStep: Equatable {
    case promptStart, inputStart, outputStart, commandEnd
}

public struct SemanticPromptEvent: Equatable, CustomStringConvertible {
    public var step: PromptStep
    public var exitCode: Int?
    public var command: String
    public init(_ step: PromptStep, exitCode: Int? = nil, command: String = "") {
        self.step = step
        self.exitCode = exitCode
        self.command = command
    }

    public var description: String {
        "SemanticPromptEvent(\(step), exitCode: \(String(describing: exitCode)), command: \(command))"
    }
}

public enum TerminalEffect: Equatable {
    case title(String)
    case cwd(String)
    case bell
    case clipboardWrite(bytes: [UInt8], mime: String)
    case clipboardReadRefused(mimes: [String])
    case prompt(SemanticPromptEvent)
    case synchronizedOutput(Bool)
}

public struct CellHyperlink: Equatable {
    public var uri: String
    public var id: String?
    public init(uri: String, id: String? = nil) {
        self.uri = uri
        self.id = id
    }
}

/// Which mouse events the running program asked for (DEC 9/1000/1002/1003).
public enum MouseTracking: Equatable {
    case none, x10, normal, button, any
}

/// How mouse reports are encoded (DEC 1005/1006/1015/1016, X10 otherwise).
public enum MouseFormat: Equatable {
    case x10, utf8, sgr, urxvt, sgrPixels
}

/// DEC private modes the app reads (XM-05, 07, 17, 31). Mirrors Dart
/// `GhosttyDecMode`.
public enum DecMode {
    public static let cursorKeys = 1
    public static let x10Mouse = 9
    public static let cursorBlinking = 12
    public static let cursorVisible = 25
    public static let keypadKeys = 66
    public static let normalMouse = 1000
    public static let buttonMouse = 1002
    public static let anyMouse = 1003
    public static let focusEvents = 1004
    public static let utf8Mouse = 1005
    public static let sgrMouse = 1006
    public static let alternateScroll = 1007
    public static let urxvtMouse = 1015
    public static let sgrPixelsMouse = 1016
    public static let altScreen = 1049
    public static let bracketedPaste = 2004
    public static let synchronizedOutput = 2026
}

/// The packed `GhosttyCell` bit layout, read once from
/// `ghostty_type_json()`. Mirrors Dart `CellLayout`: CELLS_RAW returns
/// borrowed uint64 values whose bit positions are outside the ABI, and the
/// manifest of the linked build is the authority.
public final class CellLayout {
    public let tagShift: Int
    public let tagMask: UInt64
    public let contentShift: Int
    public let contentMask: UInt64
    public let styleIdShift: Int
    public let styleIdMask: UInt64
    public let wideShift: Int
    public let wideMask: UInt64
    public let codepointShift: Int
    public let codepointMask: UInt64
    public let rShift: Int
    public let gShift: Int
    public let bShift: Int
    public let codepointTag: UInt64
    public let graphemeTag: UInt64
    public let paletteTag: UInt64
    public let rgbTag: UInt64
    public let narrow: UInt64
    public let wide: UInt64
    public let spacerTail: UInt64
    public let spacerHead: UInt64

    init(manifest: [String: Any]) throws {
        let types = manifest["types"] as! [String: Any]
        let cell = types["GhosttyCell"] as! [String: Any]
        let bits = cell["bits"] as! [String: Any]
        func bit(_ name: String) -> [String: Any] { bits[name] as! [String: Any] }
        func intBit(_ d: [String: Any]) -> Int { (d["lsb"] as! NSNumber).intValue }
        func widthBit(_ d: [String: Any]) -> Int { (d["width"] as! NSNumber).intValue }
        let content = bit("content")
        let arms = content["arms"] as! [String: Any]
        func armBit(_ arm: String, _ name: String) -> [String: Any] {
            ((arms[arm] as! [String: Any])["bits"] as! [String: Any])[name] as! [String: Any]
        }
        func enumValues(_ name: String) -> [String: NSNumber] {
            (types[name] as! [String: Any])["values"] as! [String: NSNumber]
        }
        let tags = enumValues("GhosttyCellContentTag")
        let wideValues = enumValues("GhosttyCellWide")

        tagShift = intBit(bit("content_tag"))
        tagMask = (UInt64(1) << UInt64(widthBit(bit("content_tag")))) - 1
        contentShift = intBit(content)
        contentMask = (UInt64(1) << UInt64(widthBit(content))) - 1
        styleIdShift = intBit(bit("style_id"))
        styleIdMask = (UInt64(1) << UInt64(widthBit(bit("style_id")))) - 1
        wideShift = intBit(bit("wide"))
        wideMask = (UInt64(1) << UInt64(widthBit(bit("wide")))) - 1
        codepointShift = intBit(armBit("CODEPOINT", "codepoint"))
        codepointMask = (UInt64(1) << UInt64(widthBit(armBit("CODEPOINT", "codepoint")))) - 1
        rShift = intBit(armBit("BG_COLOR_RGB", "r"))
        gShift = intBit(armBit("BG_COLOR_RGB", "g"))
        bShift = intBit(armBit("BG_COLOR_RGB", "b"))
        codepointTag = UInt64(truncating: tags["CODEPOINT"]!)
        graphemeTag = UInt64(truncating: tags["CODEPOINT_GRAPHEME"]!)
        paletteTag = UInt64(truncating: tags["BG_COLOR_PALETTE"]!)
        rgbTag = UInt64(truncating: tags["BG_COLOR_RGB"]!)
        narrow = UInt64(truncating: wideValues["NARROW"]!)
        wide = UInt64(truncating: wideValues["WIDE"]!)
        spacerTail = UInt64(truncating: wideValues["SPACER_TAIL"]!)
        spacerHead = UInt64(truncating: wideValues["SPACER_HEAD"]!)
    }

    /// Parses the manifest of the loaded library. Cached for the process.
    public static let shared: CellLayout = {
        let pointer = ghostty_type_json()!
        let data = Data(bytes: pointer, count: strlen(pointer))
        let manifest = try! JSONSerialization.jsonObject(with: data) as! [String: Any]
        return try! CellLayout(manifest: manifest)
    }()

    func tag(_ value: UInt64) -> UInt64 { (value >> UInt64(tagShift)) & tagMask }
    func styleId(_ value: UInt64) -> UInt64 { (value >> UInt64(styleIdShift)) & styleIdMask }
    func wideValue(_ value: UInt64) -> UInt64 { (value >> UInt64(wideShift)) & wideMask }
    func codepoint(_ value: UInt64) -> UInt64 { (value >> UInt64(contentShift + codepointShift)) & codepointMask }
    func paletteIndex(_ value: UInt64) -> UInt64 { (value >> UInt64(contentShift)) & 0xFF }
    func red(_ value: UInt64) -> UInt64 { (value >> UInt64(contentShift + rShift)) & 0xFF }
    func green(_ value: UInt64) -> UInt64 { (value >> UInt64(contentShift + gShift)) & 0xFF }
    func blue(_ value: UInt64) -> UInt64 { (value >> UInt64(contentShift + bShift)) & 0xFF }
}

func cString(_ value: GhosttyString) -> String {
    guard let ptr = value.ptr, value.len > 0 else { return "" }
    let bytes = UnsafeBufferPointer(start: ptr, count: value.len)
    return String(decoding: bytes, as: UTF8.self)
}

func packRGB(_ rgb: GhosttyColorRgb) -> UInt32 {
    0xFF00_0000 | (UInt32(rgb.r) << 16) | (UInt32(rgb.g) << 8) | UInt32(rgb.b)
}
