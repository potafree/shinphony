import CoreGraphics
import ShinModels
import TerminalRenderer

extension FontSet {
    /// The terminal font for an appearance at a device scale (pixels per point).
    public static func forAppearance(_ appearance: TerminalAppearance, scale: CGFloat) throws -> FontSet {
        try bundled(appearance.fontFamily.rendererFamily, pixelSize: CGFloat(appearance.fontSize) * scale)
    }
}

/// What an appearance change touches: the font set (family or size) and the cursor (style or blink).
struct TerminalAppearanceDiff: Equatable {
    var fonts: Bool
    var cursor: Bool

    init(fonts: Bool, cursor: Bool) {
        self.fonts = fonts
        self.cursor = cursor
    }

    init(from old: TerminalAppearance, to new: TerminalAppearance) {
        fonts = old.fontFamily != new.fontFamily || old.fontSize != new.fontSize
        cursor = old.cursorStyle != new.cursorStyle || old.cursorBlink != new.cursorBlink
    }
}

extension TerminalAppearance {
    /// DECSCUSR for the chosen cursor, fed to the local terminal (never sent to the remote).
    static func cursorSequence(_ appearance: TerminalAppearance) -> String {
        let steady: Int
        switch appearance.cursorStyle {
        case .block: steady = 2
        case .underline: steady = 4
        case .bar: steady = 6
        }
        return "\u{1b}[\(appearance.cursorBlink ? steady - 1 : steady) q"
    }
}

#if os(iOS)
import UIKit

extension TerminalView {
    static let defaultFontSetBuilder: (TerminalAppearance, CGFloat) throws -> FontSet = FontSet.forAppearance

    static func fontKey(_ appearance: TerminalAppearance, _ scale: CGFloat) -> String {
        "\(appearance.fontFamily.rawValue)@\(CGFloat(appearance.fontSize) * scale)"
    }

    /// Builds the font sets for appearances the user may pick next (the
    /// font picker's rows) on a background queue and rasterizes the visible
    /// text in each on the render queue, one font per turn so frames still
    /// interleave; the switch itself then finds warm caches (#512). The
    /// current font and fonts already prepared are skipped.
    public func prepareAppearances(_ appearances: [TerminalAppearance]) {
        let scale = deviceScale
        let build = fontSetBuilder
        let current = Self.fontKey(appliedAppearance, scale)
        var seen = Set(preparedFontSets.keys)
        seen.insert(current)
        let wanted = appearances.filter { seen.insert(Self.fontKey($0, scale)).inserted }
        guard !wanted.isEmpty, let loop = renderLoop else { return }
        let group = fontPreparation
        let publish: @MainActor @Sendable (TerminalAppearance, FontSet) -> Void = { [weak self] appearance, fonts in
            guard let self else { return }
            if self.preparedFontSets.count >= 8 { self.preparedFontSets.removeAll() }
            self.preparedFontSets[Self.fontKey(appearance, scale)] = fonts
        }
        group.enter()
        DispatchQueue.global(qos: .utility).async {
            for appearance in wanted {
                guard let fonts = try? build(appearance, scale) else { continue }
                group.enter()
                loop.perform { renderer in
                    renderer.prewarm(fonts)
                    group.leave()
                }
                DispatchQueue.main.async { publish(appearance, fonts) }
            }
            group.leave()
        }
    }

    /// Recolours the terminal (#721: Settings ▸ Terminal ▸ Colors, or Automatic following Light/Dark): the
    /// renderer's colour table on its queue, the terminal's default colours (so the next snapshot carries the new
    /// background and foreground), the view behind the grid and the selection handles. Then one full frame.
    public func applyTheme(_ newTheme: TerminalTheme) {
        guard newTheme != theme else { return }
        theme = newTheme
        if let loop = renderLoop {
            loop.perform { renderer in renderer.setTheme(newTheme) }
        } else {
            renderer.setTheme(newTheme)
        }
        try? newTheme.apply(to: terminal)
        backgroundColor = UIColor(argb: newTheme.background)
        for handle in [startHandle, endHandle] { handle.tintColor = UIColor(argb: newTheme.cursor) }
        scheduleFrame(full: true)
    }

    /// Applies `configuration.appearance` on the frame tick, before the capture: a new FontSet goes to
    /// the renderer on its queue, the grid is refitted (one `onResize` only if cols/rows change).
    func applyPendingAppearance() {
        let target = configuration.appearance
        let diff = TerminalAppearanceDiff(from: appliedAppearance, to: target)
        guard diff.fonts || diff.cursor else { return }
        appliedAppearance = target
        if diff.cursor {
            terminal.write(Array(TerminalAppearance.cursorSequence(target).utf8))
            controller.blinker.setBlinkAllowed(target.cursorBlink, at: controller.clock())
        }
        guard diff.fonts, let fonts = preparedFontSets[Self.fontKey(target, deviceScale)]
            ?? (try? fontSetBuilder(target, deviceScale)) else { return }
        let marked = wiring.lastMarked ?? nil
        if let loop = renderLoop {
            loop.updateRenderer { renderer in
                renderer.setFonts(fonts)
                renderer.setMarkedText(marked?.text, col: marked?.col ?? 0, row: marked?.row ?? 0)
            }
        } else {
            renderer.setFonts(fonts)
        }
        controller.setCellPixelSize(width: fonts.metrics.cellWidth, height: fonts.metrics.cellHeight,
                                    scale: Double(deviceScale))
        needsFullFrame = true
        setNeedsLayout()
        layoutIfNeeded()
    }
}
#endif
