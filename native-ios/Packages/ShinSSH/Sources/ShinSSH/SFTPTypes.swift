import Foundation

/// An SFTP status code (draft-ietf-secsh-filexfer-02 §7) returned by the server.
public struct SFTPStatusCode: RawRepresentable, Hashable, Sendable, CustomStringConvertible {
    public let rawValue: UInt32
    public init(rawValue: UInt32) { self.rawValue = rawValue }

    public static let endOfFile = SFTPStatusCode(rawValue: 1)
    public static let noSuchFile = SFTPStatusCode(rawValue: 2)
    public static let permissionDenied = SFTPStatusCode(rawValue: 3)
    public static let failure = SFTPStatusCode(rawValue: 4)
    public static let badMessage = SFTPStatusCode(rawValue: 5)
    public static let opUnsupported = SFTPStatusCode(rawValue: 8)

    public var description: String {
        switch self {
        case .endOfFile: return "end of file"
        case .noSuchFile: return "no such file"
        case .permissionDenied: return "permission denied"
        case .failure: return "failure"
        case .badMessage: return "bad message"
        case .opUnsupported: return "operation unsupported"
        default: return "status \(rawValue)"
        }
    }
}

public enum SFTPError: Error, Sendable, Equatable, CustomStringConvertible {
    /// The server answered a request on `path` with a non-OK status.
    case status(SFTPStatusCode, path: String)
    /// A new file would replace an existing one; the caller did not confirm replacement.
    case fileExists(path: String)
    /// Safe replacement only replaces regular files (never a symlink's target or a directory).
    case notRegularFile(path: String)
    /// The server cannot rename over an existing file atomically (no posix-rename@openssh.com);
    /// nothing was written.
    case atomicReplaceUnsupported(path: String)
    case tooLarge(path: String, limit: Int)

    public var description: String {
        switch self {
        case let .status(code, path): return "SFTP \(code): \(path)"
        case let .fileExists(path): return "a file named \(path) already exists"
        case let .notRegularFile(path):
            return "safe replacement requires a regular file: \(path); open the real file or use a new name"
        case let .atomicReplaceUnsupported(path):
            return "this server cannot replace files safely; \(path) is unchanged, save under a new name"
        case let .tooLarge(path, limit): return "\(path) is larger than \(limit) bytes"
        }
    }
}

extension SFTPError: LocalizedError {
    /// Human-readable text for `error.localizedDescription`. Without this, a Swift error bridges to NSError with
    /// code 0 and reads as "The operation couldn't be completed. (ShinSSH.SFTPError error 0.)", hiding the path.
    public var errorDescription: String? {
        switch self {
        case let .status(code, path):
            switch code {
            case .noSuchFile: return "File not found: \(path)"
            case .permissionDenied: return "Permission denied: \(path)"
            default: return description
            }
        case .fileExists, .notRegularFile, .atomicReplaceUnsupported, .tooLarge:
            return description
        }
    }
}

public enum SFTPFileType: Sendable, Equatable {
    case regular, directory, symlink, other
}

public struct SFTPAttributes: Sendable, Equatable {
    public var size: UInt64?
    public var uid: UInt32?
    public var gid: UInt32?
    /// st_mode: file type bits and permission bits.
    public var permissions: UInt32?
    public var modified: Date?

    public init(size: UInt64? = nil, uid: UInt32? = nil, gid: UInt32? = nil,
                permissions: UInt32? = nil, modified: Date? = nil) {
        self.size = size
        self.uid = uid
        self.gid = gid
        self.permissions = permissions
        self.modified = modified
    }

    public var type: SFTPFileType? {
        guard let permissions else { return nil }
        switch permissions & 0o170000 {
        case 0o100000: return .regular
        case 0o040000: return .directory
        case 0o120000: return .symlink
        default: return .other
        }
    }
}

public struct SFTPDirectoryEntry: Sendable, Equatable {
    public var name: String
    public var attributes: SFTPAttributes

    public init(name: String, attributes: SFTPAttributes) {
        self.name = name
        self.attributes = attributes
    }
}
