#if os(macOS)
import Darwin
import XCTest
import Sessions
@testable import RexSnapshot

/// Opt-in: a real handshake with a throwaway local Rex server. Skipped
/// unless SHINPHONY_REX_SOCKET names the server's Unix socket. Steps are in
/// docs/iterations/iter-20261210-native-ios/round-01/STATE-SP-08.md.
final class RexLiveTests: XCTestCase {
    func testRealRexRestoresTheScreenThenStreamsLiveOutput() async throws {
        guard let path = ProcessInfo.processInfo.environment["SHINPHONY_REX_SOCKET"] else {
            throw XCTSkip("Set SHINPHONY_REX_SOCKET to a throwaway Rex server socket")
        }
        let started = Date()
        let control = try await RexControl.connect(over: try UnixSocketStream(path: path))
        let version = try await control.call("server.version")
        XCTAssertGreaterThanOrEqual((version["api_revision"] as? Int) ?? 0, RexControl.revision)
        let created = try await control.call("session.create", [
            "label": "shinphony-native-contract",
            "initial_windows": [[
                "layout": ["block": [
                    "flavor": "com.superlogical.terminal.shell",
                    "options": ["cwd": NSTemporaryDirectory()],
                ]],
            ]],
        ])
        let session = try XCTUnwrap(created["session_id"] as? String)
        let windows = try XCTUnwrap(created["initial_windows"] as? [[String: Any]])
        let block = try XCTUnwrap((windows.first?["block_ids"] as? [String])?.first)
        let view = try await RexProvider.readView(control, session: session)
        let blocks = ((view["windows"] as? [[String: Any]])?.first?["layers"] as? [[String: Any]])?
            .first?["blocks"] as? [[String: Any]]
        let host = try XCTUnwrap(blocks?.first { $0["block_id"] as? String == block }?["host_id"] as? String)
        let scope: [String: Any] = ["session_id": session, "block_id": block]
        _ = try await control.call("session.own_block", ["session_id": session, "block_ids": [block], "mode": "take"])
        _ = try await control.call(RexTerminalSource.terminalResize, scope.merging(["args": ["columns": 80, "rows": 24]]) { a, _ in a })
        _ = try await control.call(RexTerminalSource.terminalWrite, scope.merging([
            "args": ["data": "printf '\\033[31mSHINPHONY_REX_RESTORED\\033[0m\\n'\r"],
        ]) { a, _ in a })
        try await Task.sleep(nanoseconds: 500_000_000)

        let output = Collected()
        let source = RexTerminalSource(
            target: RexTarget(block: block, socket: path, sessionId: session),
            server: RexServerStatus(socket: path, instance: UUID().uuidString.lowercased(), host: host),
            columns: 80, rows: 24,
            openStream: { try UnixSocketStream(path: path) },
            convert: RexSnapshot.converter,
            delivery: DispatchQueue(label: "rex-live"))
        source.onOutput = output.add
        source.start()
        let restored = await waitFor(10) { output.text.contains("SHINPHONY_REX_RESTORED") }
        XCTAssertTrue(restored, output.text)
        let restoredAt = Date()
        source.send(Data("printf 'SHINPHONY_REX_LIVE\\n'\r".utf8))
        let live = await waitFor(10) { output.text.contains("SHINPHONY_REX_LIVE\r\n") }
        XCTAssertTrue(live, output.text)
        XCTAssertFalse(output.text.contains("GHOSTSNP"))
        XCTAssertFalse(output.text.contains("rex1;"))
        XCTAssertEqual(source.state, .running)
        print("SP08-LIVE api_revision=\(version["api_revision"] ?? "?") restore_ms=\(Int(restoredAt.timeIntervalSince(started) * 1000)) live_ms=\(Int(Date().timeIntervalSince(restoredAt) * 1000)) bytes=\(output.count)")
        source.stop()
        await control.close()
    }
}

private func waitFor(_ timeout: TimeInterval, _ condition: () -> Bool) async -> Bool {
    let deadline = Date().addingTimeInterval(timeout)
    while !condition() && Date() < deadline { try? await Task.sleep(nanoseconds: 10_000_000) }
    return condition()
}

/// Blocking Unix-socket byte stream for the opt-in live test only.
final class UnixSocketStream: RexByteStream, @unchecked Sendable {
    let incoming: AsyncThrowingStream<Data, Error>
    private let fd: Int32
    private let lock = NSLock()
    private var closed = false

    init(path: String) throws {
        let fd = socket(AF_UNIX, SOCK_STREAM, 0)
        guard fd >= 0 else { throw RexFailure("socket") }
        var address = sockaddr_un()
        address.sun_family = sa_family_t(AF_UNIX)
        let capacity = MemoryLayout.size(ofValue: address.sun_path)
        guard path.utf8.count < capacity else {
            Darwin.close(fd)
            throw RexFailure("socket_path")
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
            throw RexFailure("server_stopped")
        }
        self.fd = fd
        var sink: AsyncThrowingStream<Data, Error>.Continuation!
        incoming = AsyncThrowingStream { sink = $0 }
        let descriptor = fd
        Thread.detachNewThread { [sink] in
            var buffer = [UInt8](repeating: 0, count: 65536)
            while true {
                let count = read(descriptor, &buffer, buffer.count)
                if count > 0 {
                    sink!.yield(Data(buffer[0..<count]))
                } else {
                    sink!.finish()
                    return
                }
            }
        }
    }

    func write(_ data: Data) async throws {
        try lock.withLock {
            guard !closed else { throw RexFailure("disconnected") }
            var offset = 0
            let bytes = [UInt8](data)
            while offset < bytes.count {
                let written = bytes[offset...].withUnsafeBytes { Darwin.write(fd, $0.baseAddress, $0.count) }
                guard written > 0 else { throw RexFailure("disconnected") }
                offset += written
            }
        }
    }

    func close() async {
        let shouldClose: Bool = lock.withLock {
            defer { closed = true }
            return !closed
        }
        if shouldClose {
            shutdown(fd, SHUT_RDWR)
            Darwin.close(fd)
        }
    }
}
#endif
