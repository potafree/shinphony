import Foundation
import ShinL10n

/// Why a new entry name is not acceptable on the host.
public enum RemoteEntryNameError: Error, Equatable, Sendable {
    case empty
    case dot
    case dotDot
    case pathSeparator
    case controlCharacter
    case tooLong(utf8Bytes: Int)

    public var message: String {
        switch self {
        case .empty: return L10n.Logic.nameEmpty
        case .dot, .dotDot: return L10n.Logic.nameDots
        case .pathSeparator: return L10n.Logic.nameSeparator
        case .controlCharacter: return L10n.Logic.nameControl
        case .tooLong(let bytes): return L10n.Logic.nameTooLong(bytes)
        }
    }
}

/// Strict validation for a single remote entry name.
///
/// A name is the last path component only: it must not be empty, `.`, `..`,
/// contain a path separator (`/`, `\`), NUL or any other control character,
/// and must fit the POSIX `NAME_MAX` budget of 255 UTF-8 bytes.
public enum RemoteEntryName {
    public static let maxUTF8Bytes = 255

    public static func validate(_ name: String) throws {
        if name.isEmpty { throw RemoteEntryNameError.empty }
        if name == "." { throw RemoteEntryNameError.dot }
        if name == ".." { throw RemoteEntryNameError.dotDot }
        for scalar in name.unicodeScalars {
            if scalar == "/" || scalar == "\\" { throw RemoteEntryNameError.pathSeparator }
            if scalar.value < 0x20 || scalar.value == 0x7F { throw RemoteEntryNameError.controlCharacter }
        }
        if name.utf8.count > maxUTF8Bytes { throw RemoteEntryNameError.tooLong(utf8Bytes: maxUTF8Bytes) }
    }

    public static func isValid(_ name: String) -> Bool {
        (try? validate(name)) != nil
    }
}

/// How a raw backend error should be presented for entry creation.
public enum RemoteEntryCreationFailureKind: Sendable, Equatable {
    case alreadyExists
    case permissionDenied
    case transport
}

/// Adopted by error types whose semantics the creation flow can classify
/// without the upper layers importing a concrete transport.
public protocol RemoteEntryCreationErrorMapping {
    var remoteEntryCreationFailure: RemoteEntryCreationFailureKind? { get }
}

extension ShinFilesError: RemoteEntryCreationErrorMapping {
    public var remoteEntryCreationFailure: RemoteEntryCreationFailureKind? {
        switch self {
        case .fileExists, .notRegularFile: return .alreadyExists
        case .notAbsoluteCanonical: return .transport
        }
    }
}

/// The clean, UI-presentable outcome of a create-file / create-folder call.
public enum RemoteEntryCreationError: Error, Equatable, Sendable {
    case invalidName(RemoteEntryNameError)
    case alreadyExists(path: String)
    case permissionDenied(path: String)
    case unsupported
    case transport(message: String)

    public var message: String {
        switch self {
        case .invalidName(let error): return error.message
        case .alreadyExists: return L10n.Logic.itemExists
        case .permissionDenied: return L10n.Logic.createPermissionDenied
        case .unsupported: return L10n.Logic.folderCannotCreate
        case .transport(let message): return message
        }
    }

    /// Classifies `error` at `path`. Known transport errors map to their stable
    /// case; anything else becomes a transport message, never a raw libssh error.
    public static func from(_ error: Error, path: String) -> RemoteEntryCreationError {
        if let error = error as? RemoteEntryCreationError { return error }
        if let error = error as? RemoteEntryNameError { return .invalidName(error) }
        if let kind = (error as? any RemoteEntryCreationErrorMapping)?.remoteEntryCreationFailure {
            switch kind {
            case .alreadyExists: return .alreadyExists(path: path)
            case .permissionDenied: return .permissionDenied(path: path)
            case .transport: return .transport(message: String(describing: error))
            }
        }
        return .transport(message: String(describing: error))
    }
}

/// A backend that can atomically create a new file or a new directory at a
/// full path. `createFile` must never truncate or replace an existing entry;
/// `createDirectory` must fail when something is already there.
public protocol RemoteEntryCreationBackend: Sendable {
    func createFile(at path: String) async throws
    func createDirectory(at path: String) async throws
}
