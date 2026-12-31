import CoreGraphics
import Foundation
#if canImport(UIKit)
import UIKit
#endif

/// Screen edge where a floating control capsule docks.
public enum ScreenControlDockEdge: String, CaseIterable, Sendable, Equatable {
    case top
    case bottom
    case left
    case right
}

/// Persisted dock placement (`edge,along`) for the floating control pill.
public struct ScreenControlDock: Sendable, Equatable {
    public var edge: ScreenControlDockEdge
    public var along: Double

    public init(edge: ScreenControlDockEdge, along: Double) {
        self.edge = edge
        self.along = min(1.0, max(0.0, along))
    }

    public func encode() -> String {
        String(format: "%@,%.3f", edge.rawValue, along)
    }

    public static func decode(_ raw: String?) -> ScreenControlDock? {
        guard let raw, raw != "-" else { return nil }
        let parts = raw.split(separator: ",", omittingEmptySubsequences: false)
        guard parts.count == 2,
              let edge = ScreenControlDockEdge(rawValue: String(parts[0])),
              let along = Double(parts[1]) else {
            return nil
        }
        return ScreenControlDock(edge: edge, along: along)
    }

    public static func == (lhs: ScreenControlDock, rhs: ScreenControlDock) -> Bool {
        lhs.edge == rhs.edge && abs(lhs.along - rhs.along) < 0.001
    }
}

/// U24 (`remoteScreen.controls.<server>`) per-server control preferences.
public struct ScreenControlSettings: Sendable, Equatable {
    public static let keyPrefix = "remoteScreen.controls."

    public var inputMode: ScreenInputMode
    public var speed: Double
    public var statsVisible: Bool
    public var preset: ScreenQualityPreset
    public var resolution: ScreenResolutionPreset
    public var maxMbps: Int?
    public var dock: ScreenControlDock?
    public var zoomLock: Bool
    public var pointerSize: ScreenPointerSize
    /// "UDP Acceleration" (#939): try the direct UDP video path; off = SSH tunnel only.
    public var udpAcceleration: Bool

    public init(
        inputMode: ScreenInputMode = .trackpad,
        speed: Double = 1.0,
        statsVisible: Bool = false,
        preset: ScreenQualityPreset = .auto,
        resolution: ScreenResolutionPreset = .auto,
        maxMbps: Int? = nil,
        dock: ScreenControlDock? = nil,
        zoomLock: Bool = false,
        pointerSize: ScreenPointerSize = .small,
        udpAcceleration: Bool = true
    ) {
        self.inputMode = inputMode
        self.speed = speed
        self.statsVisible = statsVisible
        self.preset = preset
        self.resolution = resolution
        self.maxMbps = maxMbps
        self.dock = dock
        self.zoomLock = zoomLock
        self.pointerSize = pointerSize
        self.udpAcceleration = udpAcceleration
    }

    public static func storageKey(forServer server: String) -> String {
        "\(keyPrefix)\(server)"
    }

    public func encode() -> String {
        let presetToken: String = switch preset {
        case .auto: "auto"
        case .best: "best"
        case .dataSaver: "dataSaver"
        }
        let statsToken = statsVisible ? "stats" : "hidden"
        let mbpsToken = maxMbps.map(String.init) ?? "auto"
        let dockToken = dock?.encode() ?? "-"
        let zoomToken = zoomLock ? "zoomlock" : "zoom"
        // A tenth field only when UDP Acceleration is off, so every value stored before #939 stays byte-identical.
        let udpSuffix = udpAcceleration ? "" : ":sshonly"
        return "\(inputMode.rawValue):\(String(speed)):\(statsToken):\(presetToken):\(resolution.rawValue):\(mbpsToken):\(dockToken):\(zoomToken):\(pointerSize.rawValue)\(udpSuffix)"
    }

    public static func decode(_ raw: String?) -> ScreenControlSettings? {
        guard let raw else { return nil }
        let parts = raw.split(separator: ":", omittingEmptySubsequences: false).map(String.init)
        guard [2, 3, 6, 7, 9, 10].contains(parts.count),
              let mode = ScreenInputMode(rawValue: parts[0]),
              let speed = Double(parts[1]),
              speed > 0 else {
            return nil
        }

        let statsVisible = parts.count >= 3 && parts[2] == "stats"
        let preset: ScreenQualityPreset
        let resolution: ScreenResolutionPreset
        let maxMbps: Int?

        if parts.count >= 6 {
            preset = switch parts[3] {
            case "best": .best
            case "dataSaver": .dataSaver
            default: .auto
            }
            resolution = ScreenResolutionPreset(rawValue: parts[4]) ?? .auto
            maxMbps = Int(parts[5])
        } else {
            preset = .auto
            resolution = .auto
            maxMbps = nil
        }

        let dock = parts.count >= 7 ? ScreenControlDock.decode(parts[6]) : nil
        let zoomLock = parts.count >= 9 && parts[7] == "zoomlock"
        let pointerSize = parts.count >= 9 ? (ScreenPointerSize(rawValue: parts[8]) ?? .small) : .small
        let udpAcceleration = parts.count == 10 ? parts[9] != "sshonly" : true

        return ScreenControlSettings(
            inputMode: mode,
            speed: speed,
            statsVisible: statsVisible,
            preset: preset,
            resolution: resolution,
            maxMbps: maxMbps,
            dock: dock,
            zoomLock: zoomLock,
            pointerSize: pointerSize,
            udpAcceleration: udpAcceleration
        )
    }
}

/// Splits long transcripts or pasted strings into `<= maxUTF16Units` chunks without splitting Swift characters.
public enum ScreenTextChunker {
    public static func chunk(_ text: String, maxUTF16Units: Int = 200) -> [String] {
        guard !text.isEmpty else { return [] }
        let limit = max(1, maxUTF16Units)
        var chunks: [String] = []
        var current = ""
        var currentUnits = 0

        for character in text {
            let units = character.utf16.count
            if currentUnits + units > limit && !current.isEmpty {
                chunks.append(current)
                current = ""
                currentUnits = 0
            }
            current.append(character)
            currentUnits += units
        }
        if !current.isEmpty {
            chunks.append(current)
        }
        return chunks
    }
}

/// Seam for reading and writing the device pasteboard without coupling tests to `UIPasteboard.general`.
@MainActor
public protocol ScreenClipboardProviding: AnyObject {
    func readString() -> String?
    func writeString(_ text: String)
}

/// Deterministic in-memory clipboard store for unit and UIKit tests.
@MainActor
public final class InMemoryScreenClipboard: ScreenClipboardProviding {
    public var currentText: String?
    public private(set) var writeHistory: [String] = []

    public init(initialText: String? = nil) {
        self.currentText = initialText
    }

    public func readString() -> String? {
        currentText
    }

    public func writeString(_ text: String) {
        currentText = text
        writeHistory.append(text)
    }
}

#if canImport(UIKit)
/// System `UIPasteboard.general` implementation of `ScreenClipboardProviding`.
@MainActor
public final class SystemScreenClipboard: ScreenClipboardProviding {
    public init() {}

    public func readString() -> String? {
        UIPasteboard.general.string
    }

    public func writeString(_ text: String) {
        UIPasteboard.general.string = text
    }
}
#endif

/// Floating controls toolbar state and action coordinator (`NR-89`).
@MainActor
public final class ScreenControlsController {
    public let session: ScreenSessionController
    public var clipboard: any ScreenClipboardProviding

    public private(set) var inputMode: ScreenInputMode
    public private(set) var isCollapsed = false
    public private(set) var isKeyStripVisible = false
    public private(set) var qualityChoice: ScreenQualityChoice
    public private(set) var stickyModifiers = ScreenStickyModifiers()

    public var onInputModeChanged: ((ScreenInputMode) -> Void)?
    public var onStateChanged: (() -> Void)?
    public var onClipboardSent: ((String) -> Void)?
    public var onRemoteClipboardReceived: ((String) -> Void)?
    public var onVoiceRequested: ((@escaping @MainActor (String) -> Void) -> Void)?
    public var onZoomResetRequested: (() -> Void)?
    public var onDisconnectRequested: (() -> Void)?

    public init(
        session: ScreenSessionController,
        clipboard: any ScreenClipboardProviding = InMemoryScreenClipboard(),
        initialMode: ScreenInputMode = .trackpad
    ) {
        self.session = session
        self.clipboard = clipboard
        self.inputMode = initialMode
        self.qualityChoice = session.qualityChoice
        session.onRemoteClipboard = { [weak self] text in
            guard let self else { return }
            self.clipboard.writeString(text)
            self.onRemoteClipboardReceived?(text)
        }
    }

    public func setCollapsed(_ collapsed: Bool) {
        guard isCollapsed != collapsed else { return }
        isCollapsed = collapsed
        onStateChanged?()
    }

    public func toggleCollapsed() {
        setCollapsed(!isCollapsed)
    }

    public func setInputMode(_ mode: ScreenInputMode) {
        guard inputMode != mode else { return }
        inputMode = mode
        onInputModeChanged?(mode)
        onStateChanged?()
    }

    public func toggleInputMode() {
        setInputMode(inputMode == .trackpad ? .directTouch : .trackpad)
    }

    public func setKeyStripVisible(_ visible: Bool) {
        guard isKeyStripVisible != visible else { return }
        isKeyStripVisible = visible
        onStateChanged?()
    }

    public func toggleKeyStrip() {
        setKeyStripVisible(!isKeyStripVisible)
    }

    public func selectQuality(_ choice: ScreenQualityChoice) {
        qualityChoice = choice
        session.setQualityChoice(choice)
        onStateChanged?()
    }

    public func tapSpecialKey(_ key: ScreenSpecialKey, nowMicros: Int64 = 0) {
        if key.isModifier {
            stickyModifiers.tap(keysym: key.keysym, nowMicros: nowMicros)
            onStateChanged?()
            return
        }
        let mods = stickyModifiers.consume()
        for event in ScreenKeyChordBuilder.chord(modifiers: mods, keysym: key.keysym) {
            session.sendKey(keysym: event.keysym, down: event.down)
        }
        onStateChanged?()
    }

    public func longPressSpecialKey(_ key: ScreenSpecialKey) {
        if key.isModifier {
            stickyModifiers.lock(keysym: key.keysym)
            onStateChanged?()
            return
        }
        tapSpecialKey(key)
    }

    @discardableResult
    public func syncClipboardToRemote() -> String? {
        guard let text = clipboard.readString(), !text.isEmpty else { return nil }
        session.sendClipboard(text)
        onClipboardSent?(text)
        return text
    }

    public func requestVoiceInput() {
        onVoiceRequested? { [weak self] transcript in
            self?.deliverVoiceTranscript(transcript)
        }
    }

    public func deliverVoiceTranscript(_ transcript: String) {
        for piece in ScreenTextChunker.chunk(transcript, maxUTF16Units: 200) where !piece.isEmpty {
            session.sendText(piece)
        }
    }

    public func resetZoomToFit() {
        session.requestRegion(nil)
        onZoomResetRequested?()
        onStateChanged?()
    }

    public func disconnect() {
        stickyModifiers.clear()
        session.close()
        onDisconnectRequested?()
        onStateChanged?()
    }
}
