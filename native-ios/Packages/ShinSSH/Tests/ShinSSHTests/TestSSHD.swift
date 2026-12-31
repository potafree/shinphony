import Darwin
import Foundation
import XCTest

// Host-only: these start processes (sshd, go, ssh-keygen), which iOS lacks.
#if os(macOS)

/// A throwaway loopback sshd for one test: `TestServer/` (Go, x/crypto/ssh)
/// built once per test run, started per test on 127.0.0.1 with a fresh
/// ed25519 host key, one example user, and stopped in `stop()`.
/// Keys are generated per run with ssh-keygen; nothing real is used.
final class TestSSHD: @unchecked Sendable {
    static let user = "example"
    static let password = "example-password"

    let port: UInt16
    let hostFingerprint: String
    /// Extra host keys (`Options.extraHostKeys`): key algorithm → SHA256 fingerprint.
    let extraHostFingerprints: [String: String]
    let dir: URL
    let home: URL
    let clientKey: String
    let otherKey: String
    private let process: Process
    private let stdinPipe: Pipe
    private let eventsURL: URL

    let authorizedURL: URL

    /// Server modes beyond password + publickey.
    struct Options {
        var publicKeyAlgorithms: [String] = []
        var acceptNone = false
        var keyboardInteractive: [[(question: String, answer: String)]] = []
        var sftpDenied: [String] = []
        /// Delay before each direct-tcpip open is answered (NR-25).
        var tcpipDelayMs = 0
        /// direct-tcpip to this port: "bye", then CLOSE without EOF (NR-25).
        var tcpipClosePort: UInt16 = 0
        /// Host keys besides ed25519 (`ecdsa`), so the negotiated one is observable (#728).
        var extraHostKeys: [String] = []
    }

    static let sftpServer = ["/usr/libexec/sftp-server", "/usr/lib/openssh/sftp-server"]
        .first { FileManager.default.isExecutableFile(atPath: $0) }

    /// `extraAuthorizedKeys`: more OpenSSH public-key lines the server
    /// accepts besides the per-run ed25519 key (SP-06 signer tests).
    init(extraAuthorizedKeys: [String] = [], options: Options = Options()) throws {
        let binary = try TestSSHD.binary()
        dir = try TestSSHD.makeTempDir("shinssh-sshd")
        home = dir.appendingPathComponent("home")
        try FileManager.default.createDirectory(at: home, withIntermediateDirectories: true)
        let keyURL = dir.appendingPathComponent("id_ed25519")
        let otherURL = dir.appendingPathComponent("id_other")
        try TestSSHD.keygen(keyURL)
        try TestSSHD.keygen(otherURL)
        clientKey = try String(contentsOf: keyURL, encoding: .utf8)
        otherKey = try String(contentsOf: otherURL, encoding: .utf8)
        eventsURL = dir.appendingPathComponent("events.log")
        authorizedURL = dir.appendingPathComponent("authorized_keys")
        let ownPub = try String(contentsOf: URL(fileURLWithPath: keyURL.path + ".pub"), encoding: .utf8)
        let lines = [ownPub.trimmingCharacters(in: .whitespacesAndNewlines)] + extraAuthorizedKeys
        try (lines.joined(separator: "\n") + "\n").write(to: authorizedURL, atomically: true, encoding: .utf8)

        process = Process()
        process.executableURL = binary
        process.arguments = [
            "-user", TestSSHD.user,
            "-password", TestSSHD.password,
            "-authorized-key", authorizedURL.path,
            "-events", eventsURL.path,
            "-home", home.path,
        ]
        if !options.publicKeyAlgorithms.isEmpty {
            process.arguments! += ["-pubkey-algos", options.publicKeyAlgorithms.joined(separator: ",")]
        }
        if options.acceptNone { process.arguments! += ["-none"] }
        if let sftp = TestSSHD.sftpServer { process.arguments! += ["-sftp-server", sftp] }
        if !options.sftpDenied.isEmpty {
            process.arguments! += ["-sftp-deny", options.sftpDenied.joined(separator: ",")]
        }
        if options.tcpipDelayMs > 0 { process.arguments! += ["-tcpip-delay-ms", String(options.tcpipDelayMs)] }
        if options.tcpipClosePort != 0 { process.arguments! += ["-tcpip-close-port", String(options.tcpipClosePort)] }
        if !options.extraHostKeys.isEmpty {
            process.arguments! += ["-extra-hostkeys", options.extraHostKeys.joined(separator: ",")]
        }
        if !options.keyboardInteractive.isEmpty {
            let spec = options.keyboardInteractive
                .map { $0.map { "\($0.question)=\($0.answer)" }.joined(separator: "|") }
                .joined(separator: ";")
            process.arguments! += ["-kbd", spec]
        }
        let out = Pipe()
        stdinPipe = Pipe()
        process.standardOutput = out
        process.standardInput = stdinPipe
        process.standardError = FileHandle.standardError
        try process.run()

        let line: String
        do {
            line = try TestSSHD.readLine(out.fileHandleForReading, timeout: 30)
        } catch {
            kill(process.processIdentifier, SIGKILL)
            _ = TestSSHD.waitForExit(process, until: Date().addingTimeInterval(5), reap: true)
            try? FileManager.default.removeItem(at: dir)
            throw error
        }
        // READY port=<n> hostkey=SHA256:<b64>
        var port: UInt16 = 0
        var fp = ""
        var extras: [String: String] = [:]
        for field in line.split(separator: " ") {
            if field.hasPrefix("port=") { port = UInt16(field.dropFirst(5)) ?? 0 }
            if field.hasPrefix("hostkey=") { fp = String(field.dropFirst(8)) }
            if field.hasPrefix("extra=") {
                for pair in field.dropFirst(6).split(separator: ",") {
                    guard let eq = pair.firstIndex(of: "=") else { continue }
                    extras[String(pair[..<eq])] = String(pair[pair.index(after: eq)...])
                }
            }
        }
        guard line.hasPrefix("READY"), port != 0, fp.hasPrefix("SHA256:") else {
            kill(process.processIdentifier, SIGKILL)
            _ = TestSSHD.waitForExit(process, until: Date().addingTimeInterval(5), reap: true)
            throw NSError(domain: "TestSSHD", code: 2, userInfo: [NSLocalizedDescriptionKey: "bad ready line: \(line)"])
        }
        self.port = port
        self.hostFingerprint = fp
        self.extraHostFingerprints = extras
    }

    func stop() {
        try? stdinPipe.fileHandleForWriting.close()
        if process.isRunning { process.terminate() }
        if !TestSSHD.waitForExit(process, until: Date().addingTimeInterval(5), reap: true) {
            kill(process.processIdentifier, SIGKILL)
            _ = TestSSHD.waitForExit(process, until: Date().addingTimeInterval(5), reap: true)
        }
        try? FileManager.default.removeItem(at: dir)
    }

    func killServer() {
        Darwin.kill(process.processIdentifier, SIGKILL)
    }

    func events() -> [String] {
        ((try? String(contentsOf: eventsURL, encoding: .utf8)) ?? "")
            .split(separator: "\n").map(String.init)
    }

    // MARK: - Helpers

    private static let lock = NSLock()
    private static var built: Result<URL, Error>?

    /// Builds TestServer/ once per process (needs a Go toolchain; module
    /// versions are pinned by its go.sum).
    static func binary() throws -> URL {
        lock.lock()
        defer { lock.unlock() }
        if let built { return try built.get() }
        let result = Result { try build() }
        built = result
        return try result.get()
    }

    private static func build() throws -> URL {
        let src = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("TestServer")
        let candidates = (ProcessInfo.processInfo.environment["PATH"] ?? "").split(separator: ":").map { "\($0)/go" }
            + ["/usr/local/go/bin/go", "/opt/homebrew/bin/go", "/usr/local/bin/go"]
        guard let go = candidates.first(where: { FileManager.default.isExecutableFile(atPath: $0) }) else {
            throw NSError(domain: "TestSSHD", code: 1, userInfo: [NSLocalizedDescriptionKey:
                "ShinSSH tests need a Go toolchain to build TestServer/ (not found in PATH or /usr/local/go/bin)"])
        }
        let outDir = try makeTempDir("shinssh-testsshd-bin")
        let out = outDir.appendingPathComponent("shinssh-testsshd")
        var env = ProcessInfo.processInfo.environment
        env["GOTOOLCHAIN"] = "local"
        env["CGO_ENABLED"] = "0"
        try runTool(go, ["build", "-o", out.path, "."], cwd: src, env: env, timeout: 600)
        return out
    }

    static func keygen(_ url: URL) throws {
        try runTool("/usr/bin/ssh-keygen", ["-q", "-t", "ed25519", "-N", "", "-C", "example@shinssh-test", "-f", url.path])
    }

    /// A fresh key pair in a temp dir: (private key text, public key line).
    /// `format` is ssh-keygen's `-m` (`PEM`, `PKCS8`); nil = OpenSSH.
    static func makeKey(type: String, bits: Int? = nil, passphrase: String = "",
                        format: String? = nil) throws -> (privateKey: String, publicLine: String) {
        let dir = try makeTempDir("shinssh-key")
        defer { try? FileManager.default.removeItem(at: dir) }
        let url = dir.appendingPathComponent("id")
        var args = ["-q", "-t", type, "-N", passphrase, "-C", "example@shinssh-test", "-f", url.path]
        if let bits { args += ["-b", String(bits)] }
        if let format { args += ["-m", format] }
        try runTool("/usr/bin/ssh-keygen", args)
        let priv = try String(contentsOf: url, encoding: .utf8)
        let pub = try String(contentsOf: URL(fileURLWithPath: url.path + ".pub"), encoding: .utf8)
        return (priv, pub.trimmingCharacters(in: .whitespacesAndNewlines))
    }

    func setAuthorizedKeys(_ lines: [String]) throws {
        try (lines.joined(separator: "\n") + "\n").write(to: authorizedURL, atomically: true, encoding: .utf8)
    }

    /// Runs a helper tool and returns its stdout+stderr. Bounded: a tool that
    /// outlives `timeout` is killed, and an output pipe still held open by
    /// another process after the tool exited fails too (FU-SSHHANG).
    @discardableResult
    static func runTool(_ path: String, _ args: [String], cwd: URL? = nil, env: [String: String]? = nil,
                        timeout: TimeInterval = 120) throws -> String {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: path)
        p.arguments = args
        if let cwd { p.currentDirectoryURL = cwd }
        if let env { p.environment = env }
        let out = Pipe()
        p.standardOutput = out
        p.standardError = out
        try p.run()
        let data = DataBox()
        let read = DispatchSemaphore(value: 0)
        let reader = out.fileHandleForReading
        DispatchQueue.global().async {
            data.set(reader.readDataToEndOfFile())
            read.signal()
        }
        let deadline = Date().addingTimeInterval(timeout)
        let exited = waitForExit(p, until: deadline)
        if !exited {
            kill(p.processIdentifier, SIGKILL)
            _ = waitForExit(p, until: Date().addingTimeInterval(5))
        }
        let drained = read.wait(timeout: .now() + max(exited ? deadline.timeIntervalSinceNow : 0, 1)) == .success
        let command = ([path] + args).joined(separator: " ")
        guard exited else {
            throw NSError(domain: "TestSSHD", code: 4, userInfo: [NSLocalizedDescriptionKey:
                "\(command) did not finish within \(Self.seconds(timeout)) s (killed)"])
        }
        guard drained else {
            throw NSError(domain: "TestSSHD", code: 5, userInfo: [NSLocalizedDescriptionKey:
                "\(command) exited but its output pipe stayed open for \(Self.seconds(timeout)) s (held by another process)"])
        }
        let text = String(decoding: data.get(), as: UTF8.self)
        guard p.terminationStatus == 0 else {
            throw NSError(domain: "TestSSHD", code: Int(p.terminationStatus),
                          userInfo: [NSLocalizedDescriptionKey: "\(path) \(args): \(text)"])
        }
        return text
    }

    private static func seconds(_ t: TimeInterval) -> String {
        t == t.rounded() ? String(Int(t)) : String(t)
    }

    /// Polls instead of `waitUntilExit()`, which hung when the process was
    /// launched from a concurrency thread (SP-06). True once it has exited.
    /// `reap` also collects the child here (no `terminationStatus` after).
    static func waitForExit(_ process: Process, until deadline: Date, reap: Bool = false) -> Bool {
        let pid = process.processIdentifier
        while process.isRunning {
            if reap {
                var status: Int32 = 0
                let r = waitpid(pid, &status, WNOHANG)
                if r == pid || (r == -1 && errno == ECHILD) { return true }
            }
            if Date() >= deadline { return false }
            usleep(5_000)
        }
        return true
    }

    static func makeTempDir(_ prefix: String) throws -> URL {
        let base = URL(fileURLWithPath: ProcessInfo.processInfo.environment["TMPDIR"] ?? NSTemporaryDirectory())
        let url = base.appendingPathComponent("\(prefix)-\(UUID().uuidString.prefix(8))")
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    private static func readLine(_ h: FileHandle, timeout: TimeInterval) throws -> String {
        let box = LineBox()
        let done = DispatchSemaphore(value: 0)
        DispatchQueue.global().async {
            var buf = Data()
            while true {
                let d = h.availableData
                if d.isEmpty { break }
                buf.append(d)
                if buf.contains(0x0A) { break }
            }
            box.set(String(decoding: buf, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines))
            done.signal()
        }
        guard done.wait(timeout: .now() + timeout) == .success else {
            throw NSError(domain: "TestSSHD", code: 3, userInfo: [NSLocalizedDescriptionKey:
                "test sshd printed no READY line within \(Int(timeout)) s (killed)"])
        }
        return box.get()
    }
}

private final class DataBox: @unchecked Sendable {
    private let lock = NSLock()
    private var value = Data()
    func set(_ v: Data) { lock.lock(); value = v; lock.unlock() }
    func get() -> Data { lock.lock(); defer { lock.unlock() }; return value }
}

private final class LineBox: @unchecked Sendable {
    private let lock = NSLock()
    private var value = ""
    func set(_ v: String) { lock.lock(); value = v; lock.unlock() }
    func get() -> String { lock.lock(); defer { lock.unlock() }; return value }
}

/// A TCP listener on 127.0.0.1 that never accepts or speaks: the kernel
/// completes the TCP handshake, then no SSH banner ever arrives.
final class SilentListener {
    let fd: Int32
    let port: UInt16

    init() throws {
        let fd = socket(AF_INET, SOCK_STREAM, 0)
        self.fd = fd
        var addr = sockaddr_in()
        addr.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
        addr.sin_family = sa_family_t(AF_INET)
        addr.sin_addr.s_addr = inet_addr("127.0.0.1")
        addr.sin_port = 0
        var len = socklen_t(MemoryLayout<sockaddr_in>.size)
        let ok = withUnsafeMutablePointer(to: &addr) { p in
            p.withMemoryRebound(to: sockaddr.self, capacity: 1) { sa in
                bind(fd, sa, len) == 0 && listen(fd, 8) == 0 && getsockname(fd, sa, &len) == 0
            }
        }
        guard ok else { throw NSError(domain: "SilentListener", code: Int(errno)) }
        port = UInt16(bigEndian: addr.sin_port)
    }

    func close() { Darwin.close(fd) }
}

/// Fails the test instead of hanging when `body` takes longer than `seconds`.
/// Returns at the deadline even if `body` ignores cancellation (a task
/// group would wait for it); the abandoned body is cancelled (FU-SSHHANG).
func withTimeout<T: Sendable>(_ seconds: Double, _ body: @escaping @Sendable () async throws -> T) async throws -> T {
    let once = ResumeOnce<T>()
    let work = Task { () -> Void in
        do { once.resume(.success(try await body())) } catch { once.resume(.failure(error)) }
    }
    let timer = Task { () -> Void in
        try? await Task.sleep(nanoseconds: UInt64(seconds * 1e9))
        once.resume(.failure(NSError(domain: "Timeout", code: 1,
                                     userInfo: [NSLocalizedDescriptionKey: "timed out after \(seconds) s"])))
    }
    defer {
        work.cancel()
        timer.cancel()
    }
    return try await withTaskCancellationHandler {
        try await withCheckedThrowingContinuation { once.attach($0) }
    } onCancel: {
        once.resume(.failure(CancellationError()))
    }
}

/// Resumes a continuation exactly once, whichever result arrives first.
private final class ResumeOnce<T>: @unchecked Sendable {
    private let lock = NSLock()
    private var continuation: CheckedContinuation<T, Error>?
    private var early: Result<T, Error>?
    private var done = false

    func attach(_ c: CheckedContinuation<T, Error>) {
        lock.lock()
        if let early {
            self.early = nil
            lock.unlock()
            c.resume(with: early)
            return
        }
        if done { lock.unlock(); return }
        continuation = c
        lock.unlock()
    }

    func resume(_ result: Result<T, Error>) {
        lock.lock()
        guard !done else { lock.unlock(); return }
        done = true
        if let c = continuation {
            continuation = nil
            lock.unlock()
            c.resume(with: result)
        } else {
            early = result
            lock.unlock()
        }
    }
}
#endif
