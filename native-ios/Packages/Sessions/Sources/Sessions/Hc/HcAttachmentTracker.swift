import Foundation

/// Watches a byte stream for the hc detach marker. The marker can split
/// across chunks, so a tail of the previous chunk is kept (port of Dart's
/// `HcAttachmentTracker`, hc_notification.dart).
public final class HcAttachmentTracker {
    public let marker: String
    public private(set) var active = true
    private var tail = ""

    public init(marker: String) {
        self.marker = marker
    }

    public func observe(_ data: Data) {
        observe(String(data: data, encoding: .utf8) ?? "")
    }

    public func observe(_ data: String) {
        let joined = tail + data
        if !marker.isEmpty, joined.contains(marker) { active = false }
        let keep = min(marker.count, joined.count)
        tail = keep == 0 ? "" : String(joined.suffix(keep))
    }
}

