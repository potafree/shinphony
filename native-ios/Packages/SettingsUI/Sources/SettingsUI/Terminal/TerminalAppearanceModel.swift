import Foundation
import ShinDesign
import ShinModels
import ShinStore

/// Where the terminal appearance is persisted; production is `DefaultsTerminalAppearanceStore`.
public protocol TerminalAppearancePersisting: Sendable {
    func loadTerminalAppearance() async -> TerminalAppearance
    func saveTerminalAppearance(_ appearance: TerminalAppearance) async
}

/// `shinphony.terminalAppearance.v1` through the NR-09 `DefaultsStore`. Absent or unreadable values read as the defaults.
public actor DefaultsTerminalAppearanceStore: TerminalAppearancePersisting {
    public static let key = DefaultsKey(
        "shinphony.terminalAppearance.v1", .u13, .json(.object) as DefaultsCodec<TerminalAppearance>)

    private let store: DefaultsStore

    public init(store: DefaultsStore) {
        self.store = store
    }

    /// The native value; when it is absent, the appearance seeded once from the Flutter U12/U13 keys (#721).
    /// The Flutter keys are only read. The seed is stored under the native key, so later loads (and the user's
    /// changes) win over the Flutter values.
    public func loadTerminalAppearance() async -> TerminalAppearance {
        switch await store.read(Self.key) {
        case let .ok(value): return value
        case .unreadable: return TerminalAppearance()
        case .absent: break
        }
        let settings = await store.read(DefaultsKeys.terminalAppearanceSettings)
        let workspace = await store.read(DefaultsKeys.workspaceTheme)
        let system = await store.read(DefaultsKeys.systemWorkspaceThemes)
        guard [settings.status, workspace.status, system.status].contains(.ok) else { return TerminalAppearance() }
        let seeded = TerminalAppearance.migrated(
            terminalSettings: settings.value, workspaceTheme: workspace.value, systemThemes: system.value)
        await saveTerminalAppearance(seeded)
        return seeded
    }

    public func saveTerminalAppearance(_ appearance: TerminalAppearance) async {
        let receipt = await store.migrationRead().receipt
        try? await store.write(appearance, to: Self.key, receipt: receipt)
    }
}

/// The seam to the open terminals: called once per actual change. NR-98 forwards it to every
/// `TerminalView.configuration.appearance`; tests use a fake that records each call.
@MainActor
public protocol TerminalAppearanceApplying: AnyObject {
    func applyTerminalAppearance(_ appearance: TerminalAppearance)
    /// The font picker opened: these are the appearances the user may pick
    /// next. Open terminals can build their fonts ahead (#512).
    func prepareTerminalAppearances(_ appearances: [TerminalAppearance])
}

extension TerminalAppearanceApplying {
    public func prepareTerminalAppearances(_ appearances: [TerminalAppearance]) {}
}

/// The fonts the picker offers (exactly the bundled ones) and the sample line each row shows.
public enum TerminalFontPickerModel {
    public static let fonts = TerminalBundledFont.allCases
    public static let sampleLine = "~/src ❯ git status  ✓ λ"
}

/// Holds the current terminal appearance, persists changes and calls the applier once per actual change.
@MainActor
public final class TerminalAppearanceSettingsModel {
    public private(set) var current = TerminalAppearance()
    public var applier: (any TerminalAppearanceApplying)?

    private let store: any TerminalAppearancePersisting
    private var observers: [(TerminalAppearance) -> Void] = []
    private var persistTask: Task<Void, Never>?

    public init(store: any TerminalAppearancePersisting, applier: (any TerminalAppearanceApplying)? = nil) {
        self.store = store
        self.applier = applier
    }

    public func load() async {
        current = await store.loadTerminalAppearance()
        observers.forEach { $0(current) }
    }

    public func observe(_ observer: @escaping (TerminalAppearance) -> Void) {
        observers.append(observer)
    }

    @discardableResult
    public func select(_ appearance: TerminalAppearance) -> Bool {
        guard appearance != current else { return false }
        current = appearance
        applier?.applyTerminalAppearance(appearance)
        observers.forEach { $0(appearance) }
        let store = self.store
        let previous = persistTask
        persistTask = Task {
            await previous?.value
            await store.saveTerminalAppearance(appearance)
        }
        return true
    }

    @discardableResult
    public func setFont(_ font: TerminalBundledFont) -> Bool {
        var next = current
        next.fontFamily = font
        return select(next)
    }

    @discardableResult
    public func setFontSize(_ size: Double) -> Bool {
        var next = current
        next.fontSize = size
        return select(next)
    }

    @discardableResult
    public func stepFontSize(up: Bool) -> Bool {
        setFontSize(current.fontSize + (up ? TerminalAppearance.fontSizeStep : -TerminalAppearance.fontSizeStep))
    }

    @discardableResult
    public func setCursorStyle(_ style: TerminalCursorStyle) -> Bool {
        var next = current
        next.cursorStyle = style
        return select(next)
    }

    @discardableResult
    public func setPalette(_ palette: TerminalPaletteChoice) -> Bool {
        var next = current
        next.palette = palette
        return select(next)
    }

    @discardableResult
    public func setCursorBlink(_ blink: Bool) -> Bool {
        var next = current
        next.cursorBlink = blink
        return select(next)
    }

    /// Every font the picker offers at the current size and cursor.
    public func prepareFontChoices() {
        applier?.prepareTerminalAppearances(TerminalFontPickerModel.fonts.map {
            var next = current
            next.fontFamily = $0
            return next
        })
    }

    public var summary: String {
        "\(current.fontFamily.displayName), \(Self.sizeText(current.fontSize))"
    }

    public static func sizeText(_ size: Double) -> String {
        size == size.rounded() ? "\(Int(size)) pt" : String(format: "%.1f pt", size)
    }

    public func flush() async {
        await persistTask?.value
    }
}

/// The choices the Colors page offers, in order: Automatic, then every palette.
public enum TerminalPalettePickerModel {
    public static let choices = TerminalPaletteChoice.allCases
}

extension TerminalPaletteChoice {
    /// The fixed palette, or nil for `automatic`.
    public var paletteID: ShinTerminalPaletteID? { ShinTerminalPaletteID(rawValue: rawValue) }

    /// The colours to draw: the fixed palette, or for `automatic` the App appearance's default terminal palette
    /// (Shinphony Dark in Dark, the light palette in Light).
    public func terminalPalette(dark: Bool) -> ShinTerminalPalette {
        paletteID?.palette ?? ShinAppAppearance(dark: dark).defaultTerminal
    }
}
