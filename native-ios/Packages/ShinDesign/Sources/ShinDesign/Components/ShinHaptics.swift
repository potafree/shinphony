import Foundation
#if canImport(UIKit)
import UIKit
#endif

public enum ShinHapticImpactStyle: String, Equatable, Sendable {
    case light
    case medium
    case rigid
    case soft
}

public enum ShinHapticEventKind: Equatable, Sendable {
    case prepare
    case selection
    case impact(ShinHapticImpactStyle)
}

public struct ShinHapticEvent: Equatable, Sendable {
    public let kind: ShinHapticEventKind
    public let intensity: CGFloat?
    public let timestamp: TimeInterval

    public init(kind: ShinHapticEventKind, intensity: CGFloat? = nil, timestamp: TimeInterval) {
        self.kind = kind
        self.intensity = intensity
        self.timestamp = timestamp
    }
}

/// Sink for discrete-selection and tactile impact haptics; typing and scrolling never call it.
public protocol ShinHapticSink: AnyObject {
    func prepare()
    func selectionChanged()
    func impact(_ style: ShinHapticImpactStyle, intensity: CGFloat)
}

public extension ShinHapticSink {
    func prepare() {}
    func impact(_ style: ShinHapticImpactStyle, intensity: CGFloat) {}
}

/// A sink that records structured haptic events and selection count, for tests.
public final class ShinHapticsRecorder: ShinHapticSink {
    public private(set) var selectionCount = 0
    public private(set) var prepareCount = 0
    public private(set) var events: [ShinHapticEvent] = []
    public var clock: () -> TimeInterval = { ProcessInfo.processInfo.systemUptime }

    public init() {}

    public func prepare() {
        prepareCount += 1
        events.append(ShinHapticEvent(kind: .prepare, intensity: nil, timestamp: clock()))
    }

    public func selectionChanged() {
        selectionCount += 1
        events.append(ShinHapticEvent(kind: .selection, intensity: nil, timestamp: clock()))
    }

    public func impact(_ style: ShinHapticImpactStyle, intensity: CGFloat) {
        events.append(ShinHapticEvent(kind: .impact(style), intensity: intensity, timestamp: clock()))
    }

    public func impactEvents(style: ShinHapticImpactStyle) -> [ShinHapticEvent] {
        events.filter { $0.kind == .impact(style) }
    }

    public func reset() {
        selectionCount = 0
        prepareCount = 0
        events.removeAll()
    }
}

/// The one haptics helper: selection and structured tactile feedback for discrete choices only.
@MainActor
public enum ShinHaptics {
    public static var sink: ShinHapticSink?

    public static func prepare() {
        if let sink {
            sink.prepare()
            return
        }
        #if canImport(UIKit)
        selectionFeedbackGenerator.prepare()
        lightImpactGenerator.prepare()
        rigidImpactGenerator.prepare()
        softImpactGenerator.prepare()
        #endif
    }

    public static func selection() {
        if let sink {
            sink.selectionChanged()
            return
        }
        #if canImport(UIKit)
        selectionFeedbackGenerator.selectionChanged()
        #endif
    }

    public static func impact(_ style: ShinHapticImpactStyle, intensity: CGFloat = 1.0) {
        let clamped = max(0, min(1, intensity))
        if let sink {
            sink.impact(style, intensity: clamped)
            return
        }
        #if canImport(UIKit)
        generator(for: style).impactOccurred(intensity: clamped)
        #endif
    }

    #if canImport(UIKit)
    private static let selectionFeedbackGenerator = UISelectionFeedbackGenerator()
    private static let lightImpactGenerator = UIImpactFeedbackGenerator(style: .light)
    private static let mediumImpactGenerator = UIImpactFeedbackGenerator(style: .medium)
    private static let rigidImpactGenerator = UIImpactFeedbackGenerator(style: .rigid)
    private static let softImpactGenerator = UIImpactFeedbackGenerator(style: .soft)

    private static func generator(for style: ShinHapticImpactStyle) -> UIImpactFeedbackGenerator {
        switch style {
        case .light: return lightImpactGenerator
        case .medium: return mediumImpactGenerator
        case .rigid: return rigidImpactGenerator
        case .soft: return softImpactGenerator
        }
    }
    #endif
}
