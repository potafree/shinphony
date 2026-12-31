#if os(iOS)
import UIKit
import UIKit.UIGestureRecognizerSubclass

/// A local direct-touch hold candidate. Decline directional flicks before the dwell.
final class TerminalSelectionPressRecognizer: UILongPressGestureRecognizer {
    private var origin: CGPoint?
    private var previous: (point: CGPoint, time: TimeInterval)?

    static func verticalIntent(dx: CGFloat, dy: CGFloat, velocityY: CGFloat) -> Bool {
        (abs(dy) > 10 && abs(dy) > abs(dx) * 1.2) || abs(velocityY) > 70
    }

    override init(target: Any?, action: Selector?) {
        super.init(target: target, action: action)
        allowedTouchTypes = [NSNumber(value: UITouch.TouchType.direct.rawValue)]
        minimumPressDuration = 0.28
        allowableMovement = 14
    }

    override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent) {
        if let touch = touches.first, origin == nil {
            let point = touch.location(in: view)
            origin = point
            previous = (point, touch.timestamp)
        }
        super.touchesBegan(touches, with: event)
    }

    override func touchesMoved(_ touches: Set<UITouch>, with event: UIEvent) {
        if state == .possible, let touch = touches.first, let origin, let previous {
            let point = touch.location(in: view)
            let dt = touch.timestamp - previous.time
            let vy = dt > 0 ? (point.y - previous.point.y) / dt : 0
            self.previous = (point, touch.timestamp)
            if Self.verticalIntent(dx: point.x - origin.x, dy: point.y - origin.y, velocityY: vy) {
                state = .failed
                return
            }
        }
        super.touchesMoved(touches, with: event)
    }

    override func reset() {
        origin = nil
        previous = nil
        super.reset()
    }
}
#endif
