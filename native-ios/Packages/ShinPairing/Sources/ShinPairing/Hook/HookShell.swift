import Foundation
import ShinConnect

/// One command's result on the host. `code` is nil when the host sent no exit status.
public struct HookShellResult: Equatable, Sendable {
    public let code: Int32?
    public let output: String
    public let error: String

    public init(code: Int32?, output: String, error: String) {
        self.code = code
        self.output = output
        self.error = error
    }
}

/// The host side of every Hook check and install: one shell command with optional stdin, and an upload for the
/// offline package. Network failures throw (`HookShellError.connection` for the real ones).
public protocol HookShell: Sendable {
    func run(_ command: String, input: String?) async throws -> HookShellResult
    func upload(_ path: String, _ bytes: Data) async throws
}

public enum HookShellError: Error, Equatable, Sendable {
    /// The connection dropped or timed out: a transport failure, never a Hook answer.
    case connection
    case outputLimit
    case uploadUnavailable
    case readOnly
}

/// `HookShell` on the open connection's exec channel (ShinConnect `ChainConnection.exec`, which ShinConnectSSH runs
/// on ShinSSH `SSHSession.exec`). Output is capped at 64 KiB per stream; downloads get 240 s, service installs 90 s,
/// everything else 20 s. Never opens or authenticates a connection of its own.
public struct ChainHookShell: HookShell {
    public typealias Upload = @Sendable (String, Data) async throws -> Void
    private let connection: any ChainConnection
    private let uploader: Upload?
    private let commandLimit: Duration?
    static let outputLimit = 65_536

    public init(connection: any ChainConnection, upload: Upload? = nil) {
        self.init(connection: connection, upload: upload, commandLimit: nil)
    }

    /// `commandLimit` replaces the per-command limit (tests).
    init(connection: any ChainConnection, upload: Upload? = nil, commandLimit: Duration?) {
        self.connection = connection
        uploader = upload
        self.commandLimit = commandLimit
    }

    public func run(_ command: String, input: String?) async throws -> HookShellResult {
        let channel: any ByteChannel
        do {
            channel = try await withTimeout(.seconds(15)) { try await connection.exec(command) }
        } catch is CancellationError {
            throw CancellationError()
        } catch {
            throw HookShellError.connection
        }
        defer { Task { await channel.close() } }
        let seconds: Int64 = command.contains("SHINPHONY_DOWNLOAD") || command.contains("-EncodedCommand")
            ? 240 : command.contains("ensure-service") ? 90 : 20
        do {
            return try await withTimeout(commandLimit ?? .seconds(seconds)) {
                async let output = Self.collect(channel.output)
                async let errors = Self.collect(channel.errors)
                if let input { try await channel.write(Data(input.utf8)) }
                await channel.closeInput()
                let (out, err) = try await (output, errors)
                let status = await channel.exitStatus()
                return HookShellResult(code: status, output: String(decoding: out, as: UTF8.self),
                                       error: String(decoding: err, as: UTF8.self))
            }
        } catch HookShellError.outputLimit {
            throw HookShellError.outputLimit
        } catch is CancellationError {
            throw CancellationError()
        } catch {
            throw HookShellError.connection
        }
    }

    public func upload(_ path: String, _ bytes: Data) async throws {
        guard let uploader else { throw HookShellError.uploadUnavailable }
        try await uploader(path, bytes)
    }

    static func collect(_ stream: AsyncThrowingStream<Data, any Error>) async throws -> Data {
        var data = Data()
        for try await chunk in stream {
            if data.count + chunk.count > outputLimit { throw HookShellError.outputLimit }
            data.append(chunk)
        }
        return data
    }
}

/// Runs `body`, throwing `HookShellError.connection` when it outlasts `limit`. Returns at the limit (or when the
/// caller is cancelled) even if `body` ignores cancellation; the abandoned body is cancelled.
func withTimeout<T: Sendable>(_ limit: Duration, _ body: @escaping @Sendable () async throws -> T) async throws -> T {
    let outcome = FirstOutcome<T>()
    let work = Task {
        do { outcome.settle(.success(try await body())) } catch { outcome.settle(.failure(error)) }
    }
    let timer = Task {
        try? await Task.sleep(for: limit)
        outcome.settle(.failure(HookShellError.connection))
    }
    defer {
        work.cancel()
        timer.cancel()
    }
    return try await withTaskCancellationHandler {
        try await outcome.value()
    } onCancel: {
        outcome.settle(.failure(CancellationError()))
    }
}

/// The first of several racing results; later ones are dropped.
private final class FirstOutcome<T: Sendable>: @unchecked Sendable {
    private let lock = NSLock()
    private var result: Result<T, any Error>?
    private var waiter: CheckedContinuation<T, any Error>?

    func settle(_ value: Result<T, any Error>) {
        let resume: CheckedContinuation<T, any Error>? = lock.withLock {
            guard result == nil else { return nil }
            result = value
            defer { waiter = nil }
            return waiter
        }
        resume?.resume(with: value)
    }

    func value() async throws -> T {
        try await withCheckedThrowingContinuation { cont in
            let ready: Result<T, any Error>? = lock.withLock {
                if let result { return result }
                waiter = cont
                return nil
            }
            if let ready { cont.resume(with: ready) }
        }
    }
}

/// `HookCommandRunner` (NR-57) on a `HookShell`: maps `pairing-status`, `pair`, `pairings --stdin`, `status` and
/// the install commands (`ensure-service`, `install-service`, `setup`, `setup-latest`, `configure-updates`, …) to the
/// installed Hook's real command line, POSIX or encoded PowerShell, with `--state-dir` and `--credentials-dir`.
public struct HookShellCommandRunner: HookCommandRunner {
    public let shell: any HookShell
    public let binary: String
    public let platform: HookPlatform

    public init(shell: any HookShell, binary: String, platform: HookPlatform) throws {
        guard HookRelease.isHash(binary) else { throw HookCommandError.invalidIdentity }
        self.shell = shell
        self.binary = binary
        self.platform = platform
    }

    /// The command line for `arguments`, exactly as the Flutter installer's installed-binary path builds it.
    public func commandLine(_ arguments: [String]) throws -> String {
        let all = ["--state-dir", platform.stateDirectory, "--credentials-dir", platform.directory] + arguments
        if platform.windows {
            return HookShellSyntax.powerShell(
                try HookBinary.command(binary, all.map(HookShellSyntax.psQuote).joined(separator: " "), windows: true)
                    + "; exit $LASTEXITCODE"
            )
        }
        return try HookBinary.command(binary, all.map(HookShellSyntax.quote).joined(separator: " "))
    }

    public func run(_ command: [String], input: String?) async throws -> HookCommandResult {
        let result = try await shell.run(try commandLine(command), input: input)
        return HookCommandResult(exitCode: result.code ?? -1, stdout: result.output, stderr: result.error)
    }
}
