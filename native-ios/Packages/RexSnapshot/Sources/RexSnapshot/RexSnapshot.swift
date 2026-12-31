import CRexSnapshot
import Foundation

public enum RexSnapshotError: Error, Equatable, Sendable {
    case limit
    case invalid
}

/// Offline Ghostty snapshot -> VT through `native/rex_snapshot`'s bridge,
/// whose `ghostty_*` calls resolve to the one libghostty-vt the app links
/// (M95).
public enum RexSnapshot {
    public static let maxBytes = 4 * 1024 * 1024

    /// The converter `RexTerminalDecoder` / `RexTerminalSource` take; decodes
    /// off the caller's task.
    public static let converter: @Sendable (Data) async throws -> Data = { snapshot in
        try await Task.detached { try decode(snapshot) }.value
    }

    public static func decode(_ snapshot: Data) throws -> Data {
        guard snapshot.count <= maxBytes else { throw RexSnapshotError.limit }
        var output: UnsafeMutablePointer<UInt8>?
        var length = 0
        var consumed = 0
        let result = snapshot.withUnsafeBytes { raw in
            sp_rex_snapshot_vt(raw.bindMemory(to: UInt8.self).baseAddress, raw.count, &output, &length, &consumed)
        }
        defer { if let output { sp_rex_free(output) } }
        guard result == 0, consumed == snapshot.count, length <= maxBytes, let output else {
            throw RexSnapshotError.invalid
        }
        return Data(bytes: output, count: length)
    }
}
