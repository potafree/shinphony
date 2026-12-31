import CoreGraphics
import Foundation
import ShinL10n

/// RFB / Engine C pointer button bitmask values.
public enum ScreenPointerButtons {
    public static let none = 0
    public static let left = 1
    public static let middle = 2
    public static let right = 4
}

/// Touch interaction mode for the remote screen canvas.
public enum ScreenInputMode: String, CaseIterable, Sendable, Equatable {
    case directTouch = "direct"
    case trackpad = "trackpad"

    public var label: String {
        switch self {
        case .directTouch: L10n.Screen.inputTouch
        case .trackpad: L10n.Screen.inputTrackpad
        }
    }
}

/// Drawn virtual trackpad pointer scale.
public enum ScreenPointerSize: String, CaseIterable, Sendable, Equatable {
    case small
    case medium
    case large

    public var shortLabel: String {
        switch self {
        case .small: "S"
        case .medium: "M"
        case .large: "L"
        }
    }

    public var scale: CGFloat {
        switch self {
        case .small: 1.0
        case .medium: 1.5
        case .large: 2.0
        }
    }
}

/// Haptic feedback kinds requested by gesture and control state machines.
public enum ScreenHapticKind: String, Sendable, Equatable {
    case light
    case medium
    case selection
}

/// Relative virtual pointer in remote framebuffer pixels for trackpad mode.
public struct ScreenTrackpadCursor: Sendable, Equatable {
    public static let defaultScrollStep: CGFloat = 24.0

    public private(set) var width: Int
    public private(set) var height: Int
    public var speed: CGFloat
    private var rawX: CGFloat
    private var rawY: CGFloat
    private var scrollX: CGFloat = 0
    private var scrollY: CGFloat = 0

    public init(width: Int, height: Int, speed: CGFloat = 1.0) {
        let clampedW = max(1, width)
        let clampedH = max(1, height)
        self.width = clampedW
        self.height = clampedH
        self.speed = speed
        self.rawX = min(CGFloat(max(0, clampedW - 1)), CGFloat(clampedW) / 2.0)
        self.rawY = min(CGFloat(max(0, clampedH - 1)), CGFloat(clampedH) / 2.0)
    }

    public var x: Int {
        min(max(0, width - 1), max(0, Int(rawX.rounded())))
    }

    public var y: Int {
        min(max(0, height - 1), max(0, Int(rawY.rounded())))
    }

    @discardableResult
    public mutating func move(dx: CGFloat, dy: CGFloat, gain: CGFloat = 1.0) -> (x: Int, y: Int) {
        let maxX = CGFloat(max(0, width - 1))
        let maxY = CGFloat(max(0, height - 1))
        rawX = min(maxX, max(0, rawX + dx * speed * gain))
        rawY = min(maxY, max(0, rawY + dy * speed * gain))
        return (x, y)
    }

    @discardableResult
    public mutating func moveTo(x fx: CGFloat, y fy: CGFloat) -> (x: Int, y: Int) {
        let maxX = CGFloat(max(0, width - 1))
        let maxY = CGFloat(max(0, height - 1))
        rawX = min(maxX, max(0, fx))
        rawY = min(maxY, max(0, fy))
        return (x, y)
    }

    public mutating func resize(width newWidth: Int, height newHeight: Int) {
        width = max(1, newWidth)
        height = max(1, newHeight)
        let maxX = CGFloat(max(0, width - 1))
        let maxY = CGFloat(max(0, height - 1))
        rawX = min(maxX, max(0, rawX))
        rawY = min(maxY, max(0, rawY))
    }

    public mutating func accumulateScroll(
        dx: CGFloat,
        dy: CGFloat,
        step: CGFloat = ScreenTrackpadCursor.defaultScrollStep
    ) -> (dx: Int, dy: Int)? {
        let effectiveStep = max(1.0, step)
        scrollX += dx
        scrollY += dy
        let sx = Int((scrollX / effectiveStep).rounded(.towardZero))
        let sy = Int((scrollY / effectiveStep).rounded(.towardZero))
        guard sx != 0 || sy != 0 else { return nil }
        scrollX -= CGFloat(sx) * effectiveStep
        scrollY -= CGFloat(sy) * effectiveStep
        return (dx: -sx, dy: -sy)
    }

    public mutating func resetScrollRemainder() {
        scrollX = 0
        scrollY = 0
    }
}
