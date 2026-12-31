import CLibssh2
import Darwin
import Foundation

extension SSHSession {
    /// Starts the `sftp` subsystem on this session (one channel).
    public func openSFTP() async throws -> SFTPClient {
        let core = self.core
        let handle: SFTPState = try await core.run(exclusive: true) {
            guard let s = core.session else { throw SSHError.closed }
            guard let sftp = libssh2_sftp_init(s) else {
                if libssh2_session_last_errno(s) == LIBSSH2_ERROR_EAGAIN { return nil }
                throw core.lastError(phase: .channel)
            }
            return SFTPState(sftp)
        }
        return SFTPClient(session: self, state: handle)
    }
}

final class SFTPState: @unchecked Sendable {
    var sftp: OpaquePointer?
    var callOwner: AnyObject?
    init(_ sftp: OpaquePointer) { self.sftp = sftp }
}

final class SFTPFileRef: @unchecked Sendable {
    var handle: OpaquePointer?
    let path: String
    init(_ handle: OpaquePointer, path: String) {
        self.handle = handle
        self.path = path
    }
}

final class ByteBuffer: @unchecked Sendable {
    let base: UnsafeMutableRawPointer
    let count: Int

    init(count: Int) {
        self.count = count
        base = .allocate(byteCount: max(count, 1), alignment: 16)
    }

    convenience init(copying data: Data) {
        self.init(count: data.count)
        data.copyBytes(to: base.assumingMemoryBound(to: UInt8.self), count: data.count)
    }

    var chars: UnsafeMutablePointer<CChar> { base.assumingMemoryBound(to: CChar.self) }

    func data(_ n: Int) -> Data { Data(bytes: base, count: n) }

    deinit { base.deallocate() }
}

final class AttributesBox: @unchecked Sendable {
    let ptr: UnsafeMutablePointer<LIBSSH2_SFTP_ATTRIBUTES>

    init(_ value: SFTPAttributes = SFTPAttributes()) {
        ptr = .allocate(capacity: 1)
        ptr.initialize(to: LIBSSH2_SFTP_ATTRIBUTES())
        if let size = value.size {
            ptr.pointee.flags |= UInt(LIBSSH2_SFTP_ATTR_SIZE)
            ptr.pointee.filesize = size
        }
        if let uid = value.uid, let gid = value.gid {
            ptr.pointee.flags |= UInt(LIBSSH2_SFTP_ATTR_UIDGID)
            ptr.pointee.uid = UInt(uid)
            ptr.pointee.gid = UInt(gid)
        }
        if let permissions = value.permissions {
            ptr.pointee.flags |= UInt(LIBSSH2_SFTP_ATTR_PERMISSIONS)
            ptr.pointee.permissions = UInt(permissions)
        }
    }

    var value: SFTPAttributes {
        let a = ptr.pointee
        var out = SFTPAttributes()
        if a.flags & UInt(LIBSSH2_SFTP_ATTR_SIZE) != 0 { out.size = a.filesize }
        if a.flags & UInt(LIBSSH2_SFTP_ATTR_UIDGID) != 0 {
            out.uid = UInt32(truncatingIfNeeded: a.uid)
            out.gid = UInt32(truncatingIfNeeded: a.gid)
        }
        if a.flags & UInt(LIBSSH2_SFTP_ATTR_PERMISSIONS) != 0 {
            out.permissions = UInt32(truncatingIfNeeded: a.permissions)
        }
        if a.flags & UInt(LIBSSH2_SFTP_ATTR_ACMODTIME) != 0 {
            out.modified = Date(timeIntervalSince1970: TimeInterval(a.mtime))
        }
        return out
    }

    deinit { ptr.deallocate() }
}

/// SFTP (version 3) over one channel of an `SSHSession`.
///
/// Calls may run concurrently; their libssh2 requests go out one at a time on the session queue,
/// interleaved with the session's other channels. Unlike other session calls, cancelling a task
/// in an SFTP call does not close the session: transfers stop at the next acknowledged block,
/// close their handle and remove their temporary file, then throw `CancellationError`.
public final class SFTPClient: @unchecked Sendable {
    public let session: SSHSession
    let core: SessionCore
    let state: SFTPState

    static let transferBlock = 4 << 20
    static let readBlock = 1 << 20

    init(session: SSHSession, state: SFTPState) {
        self.session = session
        self.core = session.core
        self.state = state
    }

    deinit {
        let core = self.core
        let state = self.state
        core.queue.async {
            guard core.session != nil, let sftp = state.sftp else { return }
            state.sftp = nil
            core.enqueueInternal({
                libssh2_sftp_shutdown(sftp) == LIBSSH2_ERROR_EAGAIN ? .pending : .finished
            }, fail: { _ in })
            core.pump()
        }
    }

    func call<T>(_ body: @escaping (OpaquePointer) throws -> T?) async throws -> T {
        let core = self.core
        let state = self.state
        let me = CancelToken()
        return try await core.run(cancel: .ignore) { () throws -> T? in
            guard core.session != nil, let sftp = state.sftp else { throw SSHError.closed }
            if let owner = state.callOwner, owner !== me { return nil }
            state.callOwner = me
            let value: T?
            do {
                value = try body(sftp)
            } catch {
                state.callOwner = nil
                throw error
            }
            if value != nil { state.callOwner = nil }
            return value
        }
    }

    func failure(_ rc: Int, _ sftp: OpaquePointer, path: String) -> Error {
        if rc == Int(LIBSSH2_ERROR_SFTP_PROTOCOL) {
            return SFTPError.status(SFTPStatusCode(rawValue: UInt32(truncatingIfNeeded: libssh2_sftp_last_error(sftp))),
                                    path: path)
        }
        return core.lastError(phase: .other, code: Int32(truncatingIfNeeded: rc))
    }

    private func status(_ path: String, _ op: @escaping (OpaquePointer) -> Int32) async throws {
        try await call { sftp -> Void? in
            let rc = op(sftp)
            if rc == LIBSSH2_ERROR_EAGAIN { return nil }
            if rc < 0 { throw self.failure(Int(rc), sftp, path: path) }
            // libssh2 1.11.1 sftp.c sftp_posix_rename returns LIBSSH2_FX_OP_UNSUPPORTED (positive)
            // when the server's SSH_FXP_VERSION did not list posix-rename@openssh.com.
            if rc > 0 { throw SFTPError.status(SFTPStatusCode(rawValue: UInt32(rc)), path: path) }
            return ()
        }
    }

    func openFile(_ path: String, flags: Int32, mode: Int, type: Int32) async throws -> SFTPFileRef {
        let p = CString(path)
        let core = self.core
        return try await call { sftp in
            guard let h = libssh2_sftp_open_ex(sftp, p.ptr, p.length32, UInt(flags), mode, type) else {
                let rc = core.session.map { libssh2_session_last_errno($0) } ?? LIBSSH2_ERROR_SOCKET_DISCONNECT
                if rc == LIBSSH2_ERROR_EAGAIN { return nil }
                throw self.failure(Int(rc), sftp, path: path)
            }
            return SFTPFileRef(h, path: path)
        }
    }

    func readBlock(_ file: SFTPFileRef, into buffer: ByteBuffer, limit: Int = .max) async throws -> Int {
        try await call { sftp in
            guard let h = file.handle else { throw SSHError.closed }
            let rc = libssh2_sftp_read(h, buffer.chars, min(buffer.count, limit))
            if rc == Int(LIBSSH2_ERROR_EAGAIN) { return nil }
            if rc < 0 { throw self.failure(rc, sftp, path: file.path) }
            return rc
        }
    }

    /// SSH_FXP_REALPATH: the canonical absolute form of `path` (`.` is the login directory).
    public func realPath(_ path: String) async throws -> String {
        let p = CString(path)
        let buffer = ByteBuffer(count: 4096)
        return try await call { sftp in
            let rc = libssh2_sftp_symlink_ex(sftp, p.ptr, p.length32, buffer.chars, UInt32(buffer.count),
                                             LIBSSH2_SFTP_REALPATH)
            if rc == LIBSSH2_ERROR_EAGAIN { return nil }
            if rc < 0 { throw self.failure(Int(rc), sftp, path: path) }
            return String(decoding: buffer.data(Int(rc)), as: UTF8.self)
        }
    }

    public func attributes(_ path: String, followSymlinks: Bool = true) async throws -> SFTPAttributes {
        let p = CString(path)
        let box = AttributesBox()
        let kind = followSymlinks ? LIBSSH2_SFTP_STAT : LIBSSH2_SFTP_LSTAT
        try await status(path) { libssh2_sftp_stat_ex($0, p.ptr, p.length32, kind, box.ptr) }
        return box.value
    }

    /// Directory entries in server order, without `.` and `..`.
    public func list(_ path: String) async throws -> [SFTPDirectoryEntry] {
        let dir = try await openFile(path, flags: 0, mode: 0, type: LIBSSH2_SFTP_OPENDIR)
        let name = ByteBuffer(count: 4096)
        let box = AttributesBox()
        var entries: [SFTPDirectoryEntry] = []
        do {
            while true {
                let n: Int = try await call { sftp in
                    guard let h = dir.handle else { throw SSHError.closed }
                    let rc = libssh2_sftp_readdir_ex(h, name.chars, name.count, nil, 0, box.ptr)
                    if rc == LIBSSH2_ERROR_EAGAIN { return nil }
                    if rc < 0 { throw self.failure(Int(rc), sftp, path: path) }
                    return Int(rc)
                }
                if n == 0 { break }
                let entry = String(decoding: name.data(n), as: UTF8.self)
                if entry != "." && entry != ".." {
                    entries.append(SFTPDirectoryEntry(name: entry, attributes: box.value))
                }
            }
        } catch {
            try? await close(dir)
            throw error
        }
        try await close(dir)
        return entries
    }

    /// The whole file; throws `.tooLarge` past `limit` bytes.
    public func read(_ path: String, limit: Int = 16 << 20) async throws -> Data {
        let file = try await openFile(path, flags: LIBSSH2_FXF_READ, mode: 0, type: LIBSSH2_SFTP_OPENFILE)
        let buffer = ByteBuffer(count: limit < SFTPClient.readBlock ? limit + 1 : SFTPClient.readBlock)
        var out = Data()
        do {
            while true {
                try Task.checkCancellation()
                let n = try await readBlock(file, into: buffer)
                if n == 0 { break }
                out.append(buffer.data(n))
                if out.count > limit { throw SFTPError.tooLarge(path: path, limit: limit) }
            }
        } catch {
            try? await close(file)
            throw error
        }
        try await close(file)
        return out
    }

    /// Creates `path` with CREATE|EXCL and writes `contents`; an existing file is never opened.
    public func createExclusively<S: AsyncSequence>(
        _ path: String, contents: S, permissions: UInt32 = 0o644, progress: (@Sendable (Int) -> Void)? = nil
    ) async throws where S.Element == Data {
        try await SFTPSafeWrite.createExclusively(self, path: path, contents: contents,
                                                  permissions: permissions, progress: progress)
    }

    /// Atomic write: temporary sibling → fsync → rename. An existing destination is replaced only
    /// with `replaceExisting` (keeping its owner and mode); otherwise `.fileExists`.
    public func write<S: AsyncSequence>(
        _ path: String, contents: S, replaceExisting: Bool = false, permissions: UInt32 = 0o644,
        progress: (@Sendable (Int) -> Void)? = nil
    ) async throws where S.Element == Data {
        try await SFTPSafeWrite.write(self, path: path, contents: contents, replaceExisting: replaceExisting,
                                      permissions: permissions, progress: progress)
    }

    public func write(_ data: Data, to path: String, replaceExisting: Bool = false,
                      permissions: UInt32 = 0o644) async throws {
        try await write(path, contents: AsyncThrowingStream { c in
            c.yield(data)
            c.finish()
        }, replaceExisting: replaceExisting, permissions: permissions)
    }

    /// SSH_FXP_RENAME; never replaces an existing `to` (`.fileExists`).
    public func rename(_ from: String, to: String) async throws {
        try await SFTPSafeWrite.publish(self, from, to)
    }

    public func remove(_ path: String) async throws {
        let p = CString(path)
        try await status(path) { libssh2_sftp_unlink_ex($0, p.ptr, p.length32) }
    }

    public func makeDirectory(_ path: String, permissions: UInt32 = 0o755) async throws {
        let p = CString(path)
        try await status(path) { libssh2_sftp_mkdir_ex($0, p.ptr, p.length32, Int(permissions)) }
    }

    public func removeDirectory(_ path: String) async throws {
        let p = CString(path)
        try await status(path) { libssh2_sftp_rmdir_ex($0, p.ptr, p.length32) }
    }

    /// Ends the subsystem channel; the session stays open. Holds the call
    /// slot from the first shutdown step, so no other call runs on a
    /// half-closed subsystem.
    public func close() async {
        let core = self.core
        let state = self.state
        let me = CancelToken()
        _ = try? await core.run(cancel: .ignore) { () throws -> Void? in
            guard core.session != nil, let sftp = state.sftp else { return () }
            if let owner = state.callOwner, owner !== me { return nil }
            state.callOwner = me
            if libssh2_sftp_shutdown(sftp) == LIBSSH2_ERROR_EAGAIN { return nil }
            state.sftp = nil
            state.callOwner = nil
            return ()
        }
    }
}

extension SFTPClient: SFTPWriteBackend {
    func lstat(_ path: String) async throws -> SFTPAttributes {
        try await attributes(path, followSymlinks: false)
    }

    func supportsAtomicReplace(beside path: String) async throws -> Bool {
        let probe = CString(SFTPSafeWrite.temporaryPath(for: path))
        do {
            try await status(path) {
                libssh2_sftp_posix_rename_ex($0, probe.ptr, probe.length, probe.ptr, probe.length)
            }
            return true
        } catch SFTPError.status(let code, _) {
            return code == .noSuchFile
        }
    }

    func openExclusive(_ path: String, permissions: UInt32) async throws -> SFTPFileRef {
        try await openFile(path, flags: LIBSSH2_FXF_WRITE | LIBSSH2_FXF_CREAT | LIBSSH2_FXF_EXCL,
                           mode: Int(permissions), type: LIBSSH2_SFTP_OPENFILE)
    }

    func fstat(_ file: SFTPFileRef) async throws -> SFTPAttributes {
        let box = AttributesBox()
        try await status(file.path) { _ in
            guard let h = file.handle else { return LIBSSH2_ERROR_BAD_USE }
            return libssh2_sftp_fstat_ex(h, box.ptr, 0)
        }
        return box.value
    }

    func fsetstat(_ file: SFTPFileRef, _ attributes: SFTPAttributes) async throws {
        let box = AttributesBox(attributes)
        try await status(file.path) { _ in
            guard let h = file.handle else { return LIBSSH2_ERROR_BAD_USE }
            return libssh2_sftp_fstat_ex(h, box.ptr, 1)
        }
    }

    func write(_ file: SFTPFileRef, _ data: Data, progress: (@Sendable (Int) -> Void)?) async throws {
        let buffer = ByteBuffer(copying: data)
        var done = 0
        while done < buffer.count {
            try Task.checkCancellation()
            let start = done
            let n: Int = try await call { sftp in
                guard let h = file.handle else { throw SSHError.closed }
                let rc = libssh2_sftp_write(h, buffer.chars + start, buffer.count - start)
                if rc == Int(LIBSSH2_ERROR_EAGAIN) || rc == 0 { return nil }
                if rc < 0 { throw self.failure(rc, sftp, path: file.path) }
                return rc
            }
            done += n
            progress?(done)
        }
    }

    func fsync(_ file: SFTPFileRef) async throws {
        do {
            try await status(file.path) { _ in
                guard let h = file.handle else { return LIBSSH2_ERROR_BAD_USE }
                return libssh2_sftp_fsync(h)
            }
        } catch SFTPError.status(.opUnsupported, _) {
            return
        }
    }

    func close(_ file: SFTPFileRef) async throws {
        try await call { sftp -> Void? in
            guard let h = file.handle else { return () }
            let rc = libssh2_sftp_close_handle(h)
            if rc == LIBSSH2_ERROR_EAGAIN { return nil }
            file.handle = nil
            if rc < 0 { throw self.failure(Int(rc), sftp, path: file.path) }
            return ()
        }
    }

    func renameReplacing(_ from: String, _ to: String) async throws {
        let f = CString(from)
        let t = CString(to)
        try await status(from) { libssh2_sftp_posix_rename_ex($0, f.ptr, f.length, t.ptr, t.length) }
    }

    func renameNoReplace(_ from: String, _ to: String) async throws {
        let f = CString(from)
        let t = CString(to)
        try await status(from) { libssh2_sftp_rename_ex($0, f.ptr, f.length32, t.ptr, t.length32, 0) }
    }
}
