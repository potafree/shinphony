#if os(macOS)
import Darwin
import XCTest
@testable import Sessions

/// Tier H, opt-in: a throwaway local Rex is restarted under an attached tab,
/// which must be attached again within 10 s. Skipped unless
/// SHINPHONY_REX_SOCKET names the server socket and SHINPHONY_REX_RESTART is
/// a shell command that restarts that server with its state kept. Steps are
/// in docs/iterations/iter-20261211-native-rewrite/state/STATE-NR-32.md.
@MainActor
final class RexRestartLiveTests: XCTestCase {
    static let reconnectBudget: TimeInterval = 10

    private final class Output: @unchecked Sendable {
        private let lock = NSLock()
        private var bytes = Data()
        func add(_ data: Data) { lock.withLock { bytes.append(data) } }
        var text: String { lock.withLock { String(decoding: bytes, as: UTF8.self) } }
    }

    func testARestartedRexIsAttachedAgainWithinTenSeconds() async throws {
        let env = ProcessInfo.processInfo.environment
        guard let path = env["SHINPHONY_REX_SOCKET"], let restart = env["SHINPHONY_REX_RESTART"] else {
            throw XCTSkip("Set SHINPHONY_REX_SOCKET and SHINPHONY_REX_RESTART for a throwaway Rex server")
        }
        let control = try await RexControl.connect(over: try LiveUnixSocket(path: path))
        let created = try await control.call("session.create", [
            "label": "shinphony-nr32-restart",
            "initial_windows": [["layout": ["block": [
                "flavor": RexProvider.shellFlavor, "options": ["cwd": NSTemporaryDirectory()],
            ]]]],
        ])
        let session = try XCTUnwrap(created["session_id"] as? String)
        let block = try XCTUnwrap(((created["initial_windows"] as? [[String: Any]])?.first?["block_ids"] as? [String])?.first)
        let view = try await RexProvider.readView(control, session: session)
        let host = try XCTUnwrap(((((view["windows"] as? [[String: Any]])?.first?["layers"] as? [[String: Any]])?
            .first?["blocks"] as? [[String: Any]])?.first { $0["block_id"] as? String == block })?["host_id"] as? String)
        await control.close()

        let server = RexServerStatus(socket: path, instance: UUID().uuidString.lowercased(), host: host)
        let saved = RexTarget(block: block, socket: path, sessionId: session).remoteSessionTarget
        let output = Output()
        var current: RexTerminalSource?
        let tab = RexTabConnection(target: saved, address: "localhost", baseDelay: 0.25, attach: { target, events in
            let source = RexTerminalSource(
                target: RexTarget(target) ?? RexTarget(block: block), server: server, columns: 80, rows: 24,
                openStream: { try LiveUnixSocket(path: path) }, convert: { _ in Data() },
                delivery: DispatchQueue(label: "rex-restart-live"))
            source.onOutput = output.add
            source.onStateChange = { state in
                if state == .stopped { events.failed(source.failure ?? RexFailure("disconnected")) }
                if state == .finished { events.closed() }
            }
            source.start()
            let deadline = Date().addingTimeInterval(8)
            while source.resolvedTarget == nil && source.state == .running && Date() < deadline {
                try await Task.sleep(nanoseconds: 20_000_000)
            }
            guard source.resolvedTarget != nil, source.state == .running else {
                source.stop()
                throw source.failure ?? RexFailure("timeout")
            }
            current = source
            return RexAttachment(connectedMessage: "[Rex connected]", resolved: target, close: { source.stop() })
        })
        let first = await tab.connect()
        XCTAssertTrue(first.connected, first.message ?? "")

        let restarted = Process()
        restarted.executableURL = URL(fileURLWithPath: "/bin/sh")
        restarted.arguments = ["-c", restart]
        try restarted.run()
        restarted.waitUntilExit()
        XCTAssertEqual(restarted.terminationStatus, 0)
        let started = Date()
        while tab.status == .connected && Date().timeIntervalSince(started) < Self.reconnectBudget {
            try await Task.sleep(nanoseconds: 20_000_000)
        }
        let marker = "SHINPHONY_NR32_BACK"
        var echoed = false
        while Date().timeIntervalSince(started) < Self.reconnectBudget {
            if tab.status == .connected, let source = current, source.state == .running {
                source.send(Data("printf '\(marker)\\n'\r".utf8))
                try await Task.sleep(nanoseconds: 300_000_000)
                if output.text.contains(marker + "\r\n") {
                    echoed = true
                    break
                }
            } else {
                try await Task.sleep(nanoseconds: 50_000_000)
            }
        }
        let elapsed = Date().timeIntervalSince(started)
        print("NR32-H reconnect_ms=\(Int(elapsed * 1000)) status=\(tab.status.rawValue) echoed=\(echoed)")
        XCTAssertTrue(echoed, "status \(tab.status) after \(elapsed) s: \(tab.lastError ?? "")")
        XCTAssertLessThanOrEqual(elapsed, Self.reconnectBudget)
        await tab.disconnect()
    }
}

final class LiveUnixSocket: RexByteStream, @unchecked Sendable {
    let incoming: AsyncThrowingStream<Data, Error>
    private let fd: Int32
    private let lock = NSLock()
    private var closed = false

    init(path: String) throws {
        let fd = socket(AF_UNIX, SOCK_STREAM, 0)
        guard fd >= 0 else { throw RexFailure("unavailable") }
        var address = sockaddr_un()
        address.sun_family = sa_family_t(AF_UNIX)
        guard path.utf8.count < MemoryLayout.size(ofValue: address.sun_path) else {
            Darwin.close(fd)
            throw RexFailure("invalid_target")
        }
        withUnsafeMutableBytes(of: &address.sun_path) { raw in
            raw.copyBytes(from: path.utf8)
            raw[path.utf8.count] = 0
        }
        let connected = withUnsafePointer(to: &address) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                connect(fd, $0, socklen_t(MemoryLayout<sockaddr_un>.size))
            }
        }
        guard connected == 0 else {
            Darwin.close(fd)
            throw RexFailure("unavailable")
        }
        self.fd = fd
        var sink: AsyncThrowingStream<Data, Error>.Continuation!
        incoming = AsyncThrowingStream { sink = $0 }
        Thread.detachNewThread { [sink] in
            var buffer = [UInt8](repeating: 0, count: 65536)
            while true {
                let count = read(fd, &buffer, buffer.count)
                guard count > 0 else {
                    sink!.finish()
                    return
                }
                sink!.yield(Data(buffer[0..<count]))
            }
        }
    }

    func write(_ data: Data) async throws {
        try lock.withLock {
            guard !closed else { throw RexFailure("disconnected") }
            let bytes = [UInt8](data)
            var offset = 0
            while offset < bytes.count {
                let written = bytes[offset...].withUnsafeBytes { Darwin.write(fd, $0.baseAddress, $0.count) }
                guard written > 0 else { throw RexFailure("disconnected") }
                offset += written
            }
        }
    }

    func close() async {
        let open: Bool = lock.withLock {
            defer { closed = true }
            return !closed
        }
        if open {
            shutdown(fd, SHUT_RDWR)
            Darwin.close(fd)
        }
    }
}
#endif
