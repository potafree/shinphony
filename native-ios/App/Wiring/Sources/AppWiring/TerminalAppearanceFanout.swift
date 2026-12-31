import SettingsUI
import ShinDesign
import ShinModels

/// An open terminal as the appearance settings see it. The app's terminal page forwards both calls to its
/// `TerminalView` (`configuration.appearance`, `prepareAppearances`).
@MainActor
public protocol TerminalAppearanceTarget: AnyObject {
    func applyTerminalAppearance(_ appearance: TerminalAppearance)
    func prepareTerminalAppearances(_ appearances: [TerminalAppearance])
    /// The terminal colours to draw (#721): the chosen palette, or Automatic resolved for the App appearance.
    func applyTerminalPalette(_ palette: ShinTerminalPalette)
}

/// The app's `TerminalAppearanceApplying`: one Settings change goes to every open terminal once, and a terminal
/// opened later starts with the current choice. The palette (#721) goes out only when the colours to draw change:
/// a new choice, or an App Light/Dark switch while the choice is Automatic.
@MainActor
public final class TerminalAppearanceFanout: TerminalAppearanceApplying {
    public private(set) var current: TerminalAppearance
    private var targets: [ObjectIdentifier: WeakTarget] = [:]

    public private(set) var dark: Bool

    public init(current: TerminalAppearance, dark: Bool = true) {
        self.current = current
        self.dark = dark
    }

    /// The colours every open terminal draws now.
    public var palette: ShinTerminalPalette { current.palette.terminalPalette(dark: dark) }

    /// The App appearance changed (D3): only an Automatic palette changes with it.
    public func setDark(_ dark: Bool) {
        let before = palette
        self.dark = dark
        if palette != before { live.forEach { $0.applyTerminalPalette(palette) } }
    }

    public func register(_ target: any TerminalAppearanceTarget) {
        targets[ObjectIdentifier(target)] = WeakTarget(target: target)
        target.applyTerminalAppearance(current)
        target.applyTerminalPalette(palette)
    }

    public func unregister(_ target: any TerminalAppearanceTarget) {
        targets[ObjectIdentifier(target)] = nil
    }

    public func applyTerminalAppearance(_ appearance: TerminalAppearance) {
        let before = palette
        current = appearance
        let targets = live
        targets.forEach { $0.applyTerminalAppearance(appearance) }
        if palette != before { targets.forEach { $0.applyTerminalPalette(palette) } }
    }

    public func prepareTerminalAppearances(_ appearances: [TerminalAppearance]) {
        live.forEach { $0.prepareTerminalAppearances(appearances) }
    }

    private var live: [any TerminalAppearanceTarget] {
        targets = targets.filter { $0.value.target != nil }
        return targets.values.compactMap(\.target)
    }

    private struct WeakTarget {
        weak var target: (any TerminalAppearanceTarget)?
    }
}
