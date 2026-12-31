#if os(iOS)
import ObjectiveC
import TerminalCore
import UIKit

final class PointerInputRuntime: NSObject, UIPointerInteractionDelegate, UIGestureRecognizerDelegate {
    let pointer: TerminalPointer
    weak var view: TerminalView?
    let drag = UIPanGestureRecognizer()
    let secondaryClick = UITapGestureRecognizer()
    let hover = UIHoverGestureRecognizer()
    let wheel = UIPanGestureRecognizer()
    var lastWheelTranslation: CGFloat = 0

    init(controller: TerminalController) {
        pointer = TerminalPointer(controller: controller)
    }

    func pointerInteraction(_ interaction: UIPointerInteraction, styleFor region: UIPointerRegion) -> UIPointerStyle? {
        guard pointer.shape == .textBeam, let view else { return .system() }
        return UIPointerStyle(shape: .verticalBeam(length: view.controller.cellSize.height), constrainedAxes: [])
    }

    func gestureRecognizerShouldBegin(_ recognizer: UIGestureRecognizer) -> Bool {
        guard recognizer === wheel else { return true }
        return pointer.controller.scrollRoute != .scrollback
    }
}

private var pointerInputRuntimeKey: UInt8 = 0

extension TerminalView {
    var pointerInputRuntime: PointerInputRuntime {
        if let runtime = objc_getAssociatedObject(self, &pointerInputRuntimeKey) as? PointerInputRuntime {
            return runtime
        }
        let runtime = PointerInputRuntime(controller: controller)
        runtime.view = self
        objc_setAssociatedObject(self, &pointerInputRuntimeKey, runtime, .OBJC_ASSOCIATION_RETAIN_NONATOMIC)
        installPointerInput(runtime)
        return runtime
    }

    /// Trackpad and mouse input: read-only, and the press/drag/wheel logic.
    public var pointerInput: TerminalPointer { pointerInputRuntime.pointer }

    public override func didMoveToWindow() {
        super.didMoveToWindow()
        if window != nil { _ = pointerInputRuntime }
        screenPresenceDidChange()
    }

    private func installPointerInput(_ runtime: PointerInputRuntime) {
        addInteraction(UIPointerInteraction(delegate: runtime))

        runtime.drag.addTarget(self, action: #selector(pointerDragged(_:)))
        runtime.drag.allowedTouchTypes = [NSNumber(value: UITouch.TouchType.indirectPointer.rawValue)]
        runtime.drag.maximumNumberOfTouches = 1
        addGestureRecognizer(runtime.drag)

        runtime.secondaryClick.addTarget(self, action: #selector(pointerSecondaryClicked(_:)))
        runtime.secondaryClick.buttonMaskRequired = .secondary
        addGestureRecognizer(runtime.secondaryClick)

        runtime.hover.addTarget(self, action: #selector(pointerHovered(_:)))
        addGestureRecognizer(runtime.hover)

        runtime.wheel.addTarget(self, action: #selector(pointerWheeled(_:)))
        runtime.wheel.allowedScrollTypesMask = .all
        runtime.wheel.maximumNumberOfTouches = 0
        runtime.wheel.delegate = runtime
        addGestureRecognizer(runtime.wheel)
    }

    private func pointerMods(_ recognizer: UIGestureRecognizer) -> KeyMods {
        HardwareKey(hidUsage: 0, modifierFlags: recognizer.modifierFlags.rawValue, characters: "").mods
    }

    @objc func pointerDragged(_ recognizer: UIPanGestureRecognizer) {
        let pointer = pointerInput
        let mods = pointerMods(recognizer)
        let point = gridPoint(recognizer.location(in: self))
        switch recognizer.state {
        case .began:
            let location = recognizer.location(in: self)
            let translation = recognizer.translation(in: self)
            let start = gridPoint(CGPoint(x: location.x - translation.x, y: location.y - translation.y))
            if pointer.press(.primary, at: start, mods: mods) == .focus { focusInput() }
            pointer.drag(to: point, mods: mods)
        case .changed:
            pointer.drag(to: point, mods: mods)
        case .ended, .cancelled, .failed:
            pointer.release(.primary, at: point, mods: mods)
            if controller.hasSelection { presentEditMenu() }
        default:
            return
        }
        updateHandles()
        scheduleFrame()
    }

    @objc func pointerSecondaryClicked(_ recognizer: UITapGestureRecognizer) {
        guard recognizer.state == .ended else { return }
        let location = recognizer.location(in: self)
        let point = gridPoint(location)
        let mods = pointerMods(recognizer)
        switch pointerInput.press(.secondary, at: point, mods: mods) {
        case .reported:
            pointerInput.release(.secondary, at: point, mods: mods)
        case .openMenu:
            for action in TouchPolicy.onLongPressBegan(.pointer) {
                perform(action, at: location)
            }
        case .focus, .none:
            break
        }
    }

    @objc func pointerHovered(_ recognizer: UIHoverGestureRecognizer) {
        guard recognizer.state == .changed else { return }
        pointerInput.hover(at: gridPoint(recognizer.location(in: self)), mods: pointerMods(recognizer))
    }

    @objc func pointerWheeled(_ recognizer: UIPanGestureRecognizer) {
        let runtime = pointerInputRuntime
        switch recognizer.state {
        case .began:
            runtime.lastWheelTranslation = 0
            runtime.pointer.endWheel()
        case .changed:
            let translation = recognizer.translation(in: self).y
            let delta = runtime.lastWheelTranslation - translation
            runtime.lastWheelTranslation = translation
            if case let .scrollback(points) = runtime.pointer.wheel(deltaY: Double(delta),
                                                                     at: gridPoint(recognizer.location(in: self))) {
                setOffset(scrollView.contentOffset.y + CGFloat(points))
            }
        default:
            runtime.pointer.endWheel()
        }
    }
}

#endif
