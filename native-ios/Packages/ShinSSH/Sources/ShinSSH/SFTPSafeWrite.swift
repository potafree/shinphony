import Foundation

protocol SFTPWriteBackend: Sendable {
    associatedtype File: Sendable
    func lstat(_ path: String) async throws -> SFTPAttributes
    func supportsAtomicReplace(beside path: String) async throws -> Bool
    func openExclusive(_ path: String, permissions: UInt32) async throws -> File
    func fstat(_ file: File) async throws -> SFTPAttributes
    func fsetstat(_ file: File, _ attributes: SFTPAttributes) async throws
    func write(_ file: File, _ data: Data, progress: (@Sendable (Int) -> Void)?) async throws
    func fsync(_ file: File) async throws
    func close(_ file: File) async throws
    func renameReplacing(_ from: String, _ to: String) async throws
    func renameNoReplace(_ from: String, _ to: String) async throws
    func remove(_ path: String) async throws
}

/// Writes that never expose a partial file under the destination name.
///
/// Contents go to a sibling `.shinphony-<random>.part` opened with CREATE|EXCL, are fsynced and
/// closed, then renamed onto the destination: posix-rename@openssh.com when replacing, the
/// version-3 RENAME (which refuses an existing target) for a new name. A failure or cancellation
/// removes only that temporary file. Existing files are never truncated or removed first.
enum SFTPSafeWrite {
    static func temporaryPath(for path: String) -> String {
        var rng = SystemRandomNumberGenerator()
        let suffix = (0..<16).map { _ in String(format: "%02x", UInt8.random(in: 0...255, using: &rng)) }.joined()
        let name = ".shinphony-\(suffix).part"
        guard let slash = path.lastIndex(of: "/") else { return name }
        return String(path[...slash]) + name
    }

    static func createExclusively<B: SFTPWriteBackend, S: AsyncSequence>(
        _ backend: B, path: String, contents: S, permissions: UInt32 = 0o644,
        progress: (@Sendable (Int) -> Void)? = nil
    ) async throws where S.Element == Data {
        let file = try await backend.openExclusive(path, permissions: permissions)
        do {
            try await fill(backend, file, contents, progress)
        } catch {
            try? await backend.remove(path)
            throw error
        }
    }

    static func write<B: SFTPWriteBackend, S: AsyncSequence>(
        _ backend: B, path: String, contents: S, replaceExisting: Bool = false,
        permissions: UInt32 = 0o644, progress: (@Sendable (Int) -> Void)? = nil
    ) async throws where S.Element == Data {
        let original: SFTPAttributes?
        do {
            original = try await backend.lstat(path)
        } catch SFTPError.status(.noSuchFile, _) {
            original = nil
        }
        if let original {
            guard replaceExisting else { throw SFTPError.fileExists(path: path) }
            guard original.type == .regular else { throw SFTPError.notRegularFile(path: path) }
            guard try await backend.supportsAtomicReplace(beside: path) else {
                throw SFTPError.atomicReplaceUnsupported(path: path)
            }
        }
        let temporary = temporaryPath(for: path)
        let file = try await backend.openExclusive(temporary, permissions: original == nil ? permissions : 0o600)
        do {
            if let original {
                do {
                    try await adopt(original, backend, file)
                } catch {
                    try? await backend.close(file)
                    throw error
                }
            }
            try await fill(backend, file, contents, progress)
            if original != nil {
                try await backend.renameReplacing(temporary, path)
            } else {
                try await publish(backend, temporary, path)
            }
        } catch {
            try? await backend.remove(temporary)
            throw error
        }
    }

    private static func adopt<B: SFTPWriteBackend>(_ original: SFTPAttributes, _ backend: B, _ file: B.File) async throws {
        let current = try await backend.fstat(file)
        if (original.uid != nil && original.uid != current.uid) || (original.gid != nil && original.gid != current.gid) {
            try await backend.fsetstat(file, SFTPAttributes(uid: original.uid ?? current.uid,
                                                            gid: original.gid ?? current.gid))
        }
        if let mode = original.permissions {
            try await backend.fsetstat(file, SFTPAttributes(permissions: mode & 0o7777))
        }
    }

    static func publish<B: SFTPWriteBackend>(_ backend: B, _ temporary: String, _ path: String) async throws {
        do {
            try await backend.renameNoReplace(temporary, path)
        } catch SFTPError.status(let code, let reported) where code != .noSuchFile {
            if (try? await backend.lstat(path)) != nil { throw SFTPError.fileExists(path: path) }
            throw SFTPError.status(code, path: reported)
        }
    }

    private static func fill<B: SFTPWriteBackend, S: AsyncSequence>(
        _ backend: B, _ file: B.File, _ contents: S, _ progress: (@Sendable (Int) -> Void)?
    ) async throws where S.Element == Data {
        do {
            var total = 0
            for try await chunk in contents {
                try Task.checkCancellation()
                if chunk.isEmpty { continue }
                let base = total
                try await backend.write(file, chunk, progress: progress.map { report in { @Sendable in report(base + $0) } })
                total += chunk.count
            }
            try Task.checkCancellation()
            try await backend.fsync(file)
        } catch {
            try? await backend.close(file)
            throw error
        }
        try await backend.close(file)
    }
}
