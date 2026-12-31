#if os(iOS)
import UIKit

/// NR-22: cursor blink and re-entry. The blink timer fires only on a phase
/// change and redraws the last frame with the cursor shown or hidden (no
/// capture, no row rebuilt); it stops off screen and in the background. A
/// view that comes back after output arrived while away lands at the bottom.
/// #979 PW-B (D2): it settles steady-on after 15 s idle and in Low Power Mode.
extension TerminalView {
    var isOnScreen: Bool { onScreenOverride ?? (window != nil && !isHidden) }
    var isReduceMotionEnabled: Bool { reduceMotionOverride ?? UIAccessibility.isReduceMotionEnabled }

    func observeAppActivity() {
        NotificationCenter.default.addObserver(
            self, selector: #selector(appDidEnterBackground),
            name: UIApplication.didEnterBackgroundNotification, object: nil)
        NotificationCenter.default.addObserver(
            self, selector: #selector(appWillEnterForeground),
            name: UIApplication.willEnterForegroundNotification, object: nil)
        NotificationCenter.default.addObserver(
            self, selector: #selector(reduceMotionStatusDidChange),
            name: UIAccessibility.reduceMotionStatusDidChangeNotification, object: nil)
        controller.blinker.setReduceMotion(isReduceMotionEnabled, at: controller.clock())
        controller.blinker.setBlinkAllowed(configuration.appearance.cursorBlink, at: controller.clock())
        controller.onCursorBlinkReset = { [weak self] in self?.updateCursorBlink() }
    }

    @objc func reduceMotionStatusDidChange() {
        controller.blinker.setReduceMotion(isReduceMotionEnabled, at: controller.clock())
        updateCursorBlink()
    }

    /// RD-1 (NI-P0-3): the render loop encodes and commits nothing while
    /// the view is off screen, fully covered or the app is in the background
    /// (`TerminalPresence.renderEnabled`).
    func updateRenderVisibility() {
        renderLoop?.setVisible(presence.renderEnabled)
    }

    @objc func appDidEnterBackground() {
        appPhase = .background
        reevaluatePresence(forceFocus: true)
    }

    @objc func appWillEnterForeground() {
        appPhase = .active
        reevaluatePresence(forceFocus: true)
    }

    /// Shows the current phase and arms the timer for the next change.
    func updateCursorBlink() {
        cursorBlinkTick(at: controller.clock())
    }

    func cursorBlinkTick(at time: Double) {
        let blinker = controller.blinker
        blinker.setReduceMotion(isReduceMotionEnabled, at: time)
        blinker.setBlinkAllowed(configuration.appearance.cursorBlink, at: time)
        renderLoop?.setCursorBlink(on: blinker.isOn(at: time))
        guard let next = blinker.nextFlip(after: time) else {
            cursorBlinkTimer?.invalidate()
            cursorBlinkTimer = nil
            scheduledBlinkFlip = nil
            return
        }
        if let timer = cursorBlinkTimer, timer.isValid, scheduledBlinkFlip == next { return }
        cursorBlinkTimer?.invalidate()
        scheduledBlinkFlip = next
        let timer = Timer(timeInterval: max(next - time, 0.001), repeats: false) { [weak self] _ in
            guard let self else { return }
            self.cursorBlinkTimer = nil
            self.scheduledBlinkFlip = nil
            // The flip redraws the last frame in the lowest band (10 Hz), not at 60-120 Hz (#979 PW-B).
            self.frameClock.noteRenderDemand(.blink)
            self.updateCursorBlink()
        }
        // BL-3: 10% of the 0.5 s half-period lets the system coalesce the wakeup.
        timer.tolerance = 0.05
        RunLoop.main.add(timer, forMode: .common)
        cursorBlinkTimer = timer
    }
}
#endif
