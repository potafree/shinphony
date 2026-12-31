/// Host-only stand-in for ActivityKit's `ActivityAttributes` (same shape as the SDK's declaration), so
/// `swift test` on the Mac runs the widget's real ContentState decoder. Never linked into an iOS build.
public protocol ActivityAttributes: Decodable, Encodable {
    associatedtype ContentState: Decodable, Encodable, Hashable
}
