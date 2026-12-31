import Foundation

/// Keeps one active overlay (attachment flow, voice flow, tool presenter) per open session. Closing the session
/// removes it; none of the overlays hold their terminal page strongly.
@MainActor public final class M5SessionOverlayStore<Overlay: AnyObject> {
    private var values: [String: Overlay] = [:]

    public init() {}

    public var count: Int { values.count }

    public func put(_ overlay: Overlay, for sessionID: String) {
        values[sessionID] = overlay
    }

    public func remove(_ sessionID: String) {
        values.removeValue(forKey: sessionID)
    }

    public func removeAll() {
        values.removeAll()
    }

    public func overlay(for sessionID: String) -> Overlay? {
        values[sessionID]
    }

    public func sessionIDs() -> [String] {
        Array(values.keys)
    }
}
