import Foundation

/// Outcome of probing a host for Rex (status command + binary path + server status).
public struct RexProbeResult: Equatable, Sendable {
    public let server: RexServerStatus
    public let binary: String?
    public let nativeWindows: Bool

    public init(server: RexServerStatus, binary: String?, nativeWindows: Bool) {
        self.server = server
        self.binary = binary
        self.nativeWindows = nativeWindows
    }
}

/// Port of Dart `openRexChannel` (`lib/src/rex_transport.dart`) and the
/// Windows/POSIX dial-stdio & probe orchestration for `Sessions/Rex`.
public enum RexTransport {
    public typealias UnixForwarder = @Sendable (String) async throws -> RexByteStream
    public typealias CommandExecutor = @Sendable (String) async throws -> RexByteStream
    public typealias StatusRunner = @Sendable (String) async throws -> (exitCode: Int?, denied: Bool, output: String)

    /// Opens one byte stream to the Rex server the status probe reported:
    /// a Unix socket is forwarded directly; a Windows named pipe is reached
    /// through `rex __internal dial-stdio` on an exec channel.
    public static func openChannel(
        socket: String,
        binary: String? = nil,
        forwardUnix: UnixForwarder,
        execute: CommandExecutor
    ) async throws -> RexByteStream {
        guard RexTarget.isPipe(socket) else {
            return try await forwardUnix(socket)
        }
        guard let binary else {
            throw RexFailure("not_installed")
        }
        let command = try RexProvider.dialCommand(binary: binary, pipe: socket)
        return try await execute(command)
    }

    public static func streamOpener(
        socket: String,
        binary: String? = nil,
        forwardUnix: @escaping UnixForwarder,
        execute: @escaping CommandExecutor
    ) -> RexStreamOpener {
        { try await openChannel(socket: socket, binary: binary, forwardUnix: forwardUnix, execute: execute) }
    }

    /// Unified `dial-stdio` exec command for either a Windows named pipe
    /// (encoded PowerShell) or a POSIX Unix socket.
    public static func dialCommand(socket: String, binary: String? = nil) throws -> String {
        if RexTarget.isPipe(socket) {
            guard let binary else {
                throw RexFailure("not_installed")
            }
            return try RexProvider.dialCommand(binary: binary, pipe: socket)
        }
        return try RexProvider.posixDialCommand(socket: socket)
    }

    public static func execStreamOpener(
        socket: String,
        binary: String? = nil,
        execute: @escaping CommandExecutor
    ) throws -> RexStreamOpener {
        let command = try dialCommand(socket: socket, binary: binary)
        return { try await execute(command) }
    }

    /// Probes a host for Rex status, automatically choosing native Windows mode
    /// when `nativeWindows` is true or `expectedSocket` is a Windows named pipe.
    public static func probe(
        expectedSocket: String? = nil,
        nativeWindows: Bool = false,
        run: StatusRunner
    ) async throws -> RexProbeResult {
        let windows = RexProvider.resolveNativeWindows(expectedSocket: expectedSocket, nativeWindows: nativeWindows)
        let command = try RexProvider.statusCommand(socket: expectedSocket, nativeWindows: windows)
        let raw = try await run(command)
        return try RexProvider.parseProbe(
            exitCode: raw.exitCode,
            denied: raw.denied,
            output: raw.output,
            expectedSocket: expectedSocket,
            nativeWindows: windows
        )
    }

    /// Runs status probe, opens a control stream over `openChannel`, lists all
    /// Rex terminal targets, and closes the control stream.
    public static func discover(
        expectedSocket: String? = nil,
        nativeWindows: Bool = false,
        run: StatusRunner,
        forwardUnix: UnixForwarder,
        execute: CommandExecutor,
        now: Date = Date()
    ) async throws -> [RexTarget] {
        let probed = try await probe(expectedSocket: expectedSocket, nativeWindows: nativeWindows, run: run)
        let stream = try await openChannel(
            socket: probed.server.socket,
            binary: probed.binary,
            forwardUnix: forwardUnix,
            execute: execute
        )
        let control = try await RexControl.connect(over: stream)
        do {
            let targets = try await RexProvider.listTargets(control, server: probed.server, now: now)
            await control.close()
            return targets
        } catch {
            await control.close()
            throw error
        }
    }
}
