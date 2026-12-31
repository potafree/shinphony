import Foundation
import XCTest
@testable import Sessions

/// Port of `test/rex_windows_contract_test.dart` (1 live env-gated contract
/// case plus a deterministic loopback contract exercising the full Windows
/// probe -> dial-stdio -> create -> attach -> own_block -> resize -> write ->
/// data.connect -> snapshot + live UTF-8 flow).
final class RexWindowsContractTests: XCTestCase {
    private static let pipe = #"\\.\pipe\rex-S-1-5-21-1-2-3-1001"#
    private static let endpoint = "npipe:////./pipe/rex-S-1-5-21-1-2-3-1001"
    private static let binary = #"C:\Program Files\Rex Server\rex.exe"#
    private static let instanceId = "9ee8cfaf-871a-4c91-8dd7-90ff0b9526e6"
    private static let hostId = "79de2d99-d57c-40a0-b6ce-b7241c160171"
    private static let sessionId = "session:01a2175a-3f61-792f-b654-b049b17763a4"
    private static let blockId = "block:01a2175a-3f61-7b5a-8db9-f85873473502"

    /// Deterministic end-to-end contract matching every step of Dart
    /// `test/rex_windows_contract_test.dart`.
    func testWindowsRexFullProtocolContractThroughStatusProbeAndDialStdio() async throws {
        let statusPayload: [String: Any] = [
            "endpoint": Self.endpoint,
            "instance_id": Self.instanceId,
            "host_id": Self.hostId,
            "api_revision": 24,
        ]
        let statusJSON = String(
            decoding: try JSONSerialization.data(withJSONObject: statusPayload, options: [.withoutEscapingSlashes]),
            as: UTF8.self
        )
        let probeCommand = try RexProvider.statusCommand(nativeWindows: true)
        let decodedProbe = try XCTUnwrap(RexProvider.decodePowerShell(probeCommand))
        XCTAssertTrue(decodedProbe.contains("server status --json"))

        let probeStdout = "\(RexProvider.binaryMarker) \(Self.binary)\r\n\(statusJSON)\r\n"
        let output = try RexProvider.statusOutput(probeStdout, nativeWindows: true)
        let status = try RexProvider.serverStatus(output.status, nativeWindows: true)
        XCTAssertEqual(output.binary, Self.binary)
        XCTAssertEqual(status.socket, Self.pipe)

        let targetedProbe = try RexProvider.statusCommand(socket: status.socket, nativeWindows: true)
        let decodedTargeted = try XCTUnwrap(RexProvider.decodePowerShell(targetedProbe))
        XCTAssertTrue(decodedTargeted.contains("--server '\(Self.endpoint)' server status --json"))

        final class ContractServer: @unchecked Sendable {
            let lock = NSLock()
            var dataPeer: FakeWebSocketPeer?
            var createdLabel: String?
            var dialCommands: [String] = []
            var resized: [String: Int]?
            var writes: [String] = []

            func serve(_ peer: FakeWebSocketPeer, isControl: Bool) async {
                do {
                    if isControl {
                        try await peer.acceptHandshake(protocol: RexControl.subprotocol)
                        _ = try await peer.nextText()
                        try await peer.sendJSON(["type": "welcome", "protocol": "rex.control.v1", "api_revision": 24])
                        while let event = try await peer.nextEvent() {
                            if case .close(let code, _) = event {
                                try await peer.sendClose(code ?? 1000)
                                return
                            }
                            guard case .message(.text(let text)) = event,
                                  let row = try JSONSerialization.jsonObject(with: Data(text.utf8)) as? [String: Any],
                                  let id = row["id"] as? String,
                                  let method = row["method"] as? String else { continue }
                            let payload = row["payload"] as? [String: Any] ?? [:]
                            var response: [String: Any] = ["type": "response", "id": id]
                            switch method {
                            case "server.version":
                                response["payload"] = ["api_revision": 24, "version": RexControl.minimumVersion]
                            case "session.create":
                                lock.withLock { createdLabel = payload["label"] as? String }
                                response["payload"] = [
                                    "session_id": RexWindowsContractTests.sessionId,
                                    "initial_windows": [["block_ids": [RexWindowsContractTests.blockId]]],
                                ]
                            case "session.attach":
                                let label = lock.withLock { createdLabel } ?? "contract"
                                response["payload"] = [
                                    "view": RexWindowsTests.windowsView(
                                        session: RexWindowsContractTests.sessionId,
                                        label: label,
                                        blocks: [RexWindowsContractTests.blockId]
                                    ),
                                ]
                            case "session.own_block":
                                response["payload"] = ["owned": [RexWindowsContractTests.blockId]]
                            case RexTerminalSource.terminalResize:
                                lock.withLock { resized = payload["args"] as? [String: Int] }
                                response["payload"] = [String: Any]()
                            case RexTerminalSource.terminalWrite:
                                let data = (payload["args"] as? [String: String])?["data"] ?? ""
                                let activePeer: FakeWebSocketPeer? = lock.withLock {
                                    writes.append(data)
                                    return dataPeer
                                }
                                response["payload"] = [String: Any]()
                                if data.contains("SP_W2_' + 'LIVE"), let activePeer {
                                    try await activePeer.sendBinary(Data("SP_W2_LIVE 中文\r\n".utf8))
                                }
                            case "data.connect":
                                response["payload"] = ["ticket": RexDataStreamTests.ticket]
                            default:
                                response["payload"] = [String: Any]()
                            }
                            try await peer.sendJSON(response)
                        }
                    } else {
                        try await peer.acceptHandshake(protocol: RexDataStream.subprotocol)
                        _ = try await peer.nextEvent()
                        try await peer.sendBinary(RexDataStreamTests.welcome(nonce: FakeRexServer.nonce))
                        lock.withLock { dataPeer = peer }
                        try await peer.sendBinary(RexProtocolTests.envelope())
                        while let event = try await peer.nextEvent() {
                            if case .close(let code, _) = event {
                                try await peer.sendClose(code ?? 1000)
                                return
                            }
                        }
                    }
                } catch {}
            }
        }

        let server = ContractServer()
        let openStream = RexTransport.streamOpener(
            socket: status.socket,
            binary: output.binary,
            forwardUnix: { _ in
                XCTFail("no Unix socket on Windows")
                throw RexFailure("unexpected")
            },
            execute: { command in
                let isControl: Bool = server.lock.withLock {
                    server.dialCommands.append(command)
                    return server.dialCommands.count == 1
                }
                let (client, srv) = PipeEnd.pair()
                let peer = FakeWebSocketPeer(srv)
                Task { await server.serve(peer, isControl: isControl) }
                return client
            }
        )

        let control = try await RexControl.connect(over: try await openStream())
        let version = try await control.call("server.version")
        XCTAssertEqual(version["api_revision"] as? Int, 24)

        let label = "sp-w2-contract-test"
        let created = try await control.call("session.create", [
            "label": label,
            "initial_windows": [[
                "layout": ["block": ["flavor": RexProvider.shellFlavor]],
            ]],
        ])
        let session = try XCTUnwrap(created["session_id"] as? String)
        let block = try XCTUnwrap(((created["initial_windows"] as? [[String: Any]])?.first?["block_ids"] as? [String])?.first)

        let attached = try await control.call("session.attach", ["session_id": session])
        let view = try XCTUnwrap(attached["view"] as? [String: Any])
        let targets = try RexProvider.targets(view: view, socket: status.socket, instance: status.instance, host: status.host)
        XCTAssertTrue(targets.map(\.block).contains(block))
        XCTAssertTrue(targets.allSatisfy(\.hasIdentity))

        let scope: [String: Any] = ["session_id": session, "block_id": block]
        _ = try await control.call("session.own_block", [
            "session_id": session, "block_ids": [block], "mode": "take",
        ])
        _ = try await control.call(RexTerminalSource.terminalResize, scope.merging([
            "args": ["columns": 100, "rows": 30],
        ]) { a, _ in a })
        _ = try await control.call(RexTerminalSource.terminalWrite, scope.merging([
            "args": ["data": "Write-Host ('SP_W2_' + 'BEFORE')\r"],
        ]) { a, _ in a })

        final class SnapshotRecorder: @unchecked Sendable {
            let lock = NSLock()
            var snapshotBytes = 0
            var output = Data()
            func recordSnapshot(_ count: Int) { lock.withLock { snapshotBytes = count } }
            func append(_ data: Data) { lock.withLock { output.append(data) } }
            var text: String { lock.withLock { String(decoding: output, as: UTF8.self) } }
        }
        let recorder = SnapshotRecorder()
        let decoder = RexTerminalDecoder(onControl: { _ in }, convert: { bytes in
            recorder.recordSnapshot(bytes.count)
            XCTAssertEqual(String(decoding: bytes.prefix(8), as: UTF8.self), "GHOSTSNP")
            return Data("SP_W2_BEFORE\r\n".utf8)
        })
        let drain = Task {
            for try await chunk in decoder.output { recorder.append(chunk) }
        }

        let ticket = try await control.call("data.connect", scope.merging([
            "data_ref_id": "terminal", "subprotocol": RexDataStream.subprotocol,
        ]) { a, _ in a })
        let dataStream = try await RexDataStream.open(
            over: try await openStream(),
            ticket: try XCTUnwrap(ticket["ticket"] as? String)
        )
        decoder.nonce = dataStream.nonceString
        let pump = Task {
            for try await chunk in dataStream.bytes { decoder.add(chunk) }
        }

        try await decoder.ready()
        XCTAssertGreaterThan(recorder.lock.withLock { recorder.snapshotBytes }, 18)
        let beforeSeen = await eventually(timeout: 5) { recorder.text.contains("SP_W2_BEFORE") }
        XCTAssertTrue(beforeSeen, recorder.text)

        _ = try await control.call(RexTerminalSource.terminalWrite, scope.merging([
            "args": ["data": "Write-Host ('SP_W2_' + 'LIVE ' + '中文')\r"],
        ]) { a, _ in a })
        let liveSeen = await eventually(timeout: 5) { recorder.text.contains("SP_W2_LIVE 中文") }
        XCTAssertTrue(liveSeen, recorder.text)
        XCTAssertFalse(recorder.text.contains("\u{FFFD}"))
        XCTAssertEqual(server.lock.withLock { server.resized }, ["columns": 100, "rows": 30])
        XCTAssertEqual(
            Set(server.lock.withLock { server.dialCommands }),
            [try RexProvider.dialCommand(binary: Self.binary, pipe: Self.pipe)]
        )

        decoder.close()
        await dataStream.close()
        await control.close()
        pump.cancel()
        drain.cancel()
    }

    #if os(macOS)
    /// Tier H live contract (port of `test/rex_windows_contract_test.dart`):
    /// opt-in, skipped unless `SHINPHONY_REX_WINDOWS_HOST=user@host` is set.
    func testLiveWindowsHostRexThroughStatusProbeAndDialStdio() async throws {
        guard let host = ProcessInfo.processInfo.environment["SHINPHONY_REX_WINDOWS_HOST"], !host.isEmpty else {
            throw XCTSkip("set SHINPHONY_REX_WINDOWS_HOST=user@host")
        }
        let sshOptions = ["-o", "BatchMode=yes", "-o", "ConnectTimeout=10"]
        let label = "sp-w2-contract-\(Int(Date().timeIntervalSince1970 * 1000))"

        @Sendable func runSSH(_ command: String) throws -> (exitCode: Int32, stdout: String, stderr: String) {
            let process = Process()
            process.executableURL = URL(fileURLWithPath: "/usr/bin/ssh")
            process.arguments = sshOptions + [host, command]
            let outPipe = Pipe()
            let errPipe = Pipe()
            process.standardOutput = outPipe
            process.standardError = errPipe
            try process.run()
            process.waitUntilExit()
            let stdout = String(decoding: outPipe.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
            let stderr = String(decoding: errPipe.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
            return (process.terminationStatus, stdout, stderr)
        }

        defer { _ = try? runSSH("rex --autostart=false kill \(label)") }

        let probe = try runSSH(try RexProvider.statusCommand(nativeWindows: true))
        if probe.exitCode == 1 {
            throw XCTSkip("the Rex server on the host is not running")
        }
        XCTAssertEqual(probe.exitCode, 0, probe.stderr)
        let output = try RexProvider.statusOutput(probe.stdout, nativeWindows: true)
        let status = try RexProvider.serverStatus(output.status, nativeWindows: true)
        let binary = try XCTUnwrap(output.binary)

        let again = try runSSH(try RexProvider.statusCommand(socket: status.socket, nativeWindows: true))
        XCTAssertEqual(again.exitCode, 0, again.stderr)

        let openStream = RexTransport.streamOpener(
            socket: status.socket,
            binary: binary,
            forwardUnix: { _ in throw RexFailure("unexpected") },
            execute: { command in try ProcessSSHStream(host: host, options: sshOptions, command: command) }
        )

        let control = try await RexControl.connect(over: try await openStream())
        let version = try await control.call("server.version")
        let versionJSON = String(
            decoding: try JSONSerialization.data(withJSONObject: version), as: UTF8.self
        )
        XCTAssertTrue(versionJSON.contains("24"), versionJSON)

        let created = try await control.call("session.create", [
            "label": label,
            "initial_windows": [["layout": ["block": ["flavor": RexProvider.shellFlavor]]]],
        ])
        let session = try XCTUnwrap(created["session_id"] as? String)
        let block = try XCTUnwrap(((created["initial_windows"] as? [[String: Any]])?.first?["block_ids"] as? [String])?.first)
        let attached = try await control.call("session.attach", ["session_id": session])
        let targets = try RexProvider.targets(
            view: try XCTUnwrap(attached["view"] as? [String: Any]),
            socket: status.socket, instance: status.instance, host: status.host
        )
        XCTAssertTrue(targets.map(\.block).contains(block))
        XCTAssertTrue(targets.allSatisfy(\.hasIdentity))

        let scope: [String: Any] = ["session_id": session, "block_id": block]
        _ = try await control.call("session.own_block", [
            "session_id": session, "block_ids": [block], "mode": "take",
        ])
        _ = try await control.call(RexTerminalSource.terminalResize, scope.merging([
            "args": ["columns": 100, "rows": 30],
        ]) { a, _ in a })
        _ = try await control.call(RexTerminalSource.terminalWrite, scope.merging([
            "args": ["data": "Write-Host ('SP_W2_' + 'BEFORE')\r"],
        ]) { a, _ in a })
        try await Task.sleep(nanoseconds: 2_000_000_000)

        final class LiveRecorder: @unchecked Sendable {
            let lock = NSLock()
            var snapshotBytes = 0
            var output = Data()
            func recordSnapshot(_ count: Int) { lock.withLock { snapshotBytes = count } }
            func append(_ data: Data) { lock.withLock { output.append(data) } }
            var text: String { lock.withLock { String(decoding: output, as: UTF8.self) } }
        }
        let recorder = LiveRecorder()
        let decoder = RexTerminalDecoder(onControl: { _ in }, convert: { bytes in
            recorder.recordSnapshot(bytes.count)
            XCTAssertEqual(String(decoding: bytes.prefix(8), as: UTF8.self), "GHOSTSNP")
            return Data()
        })
        let drain = Task {
            for try await chunk in decoder.output { recorder.append(chunk) }
        }
        let ticket = try await control.call("data.connect", scope.merging([
            "data_ref_id": "terminal", "subprotocol": RexDataStream.subprotocol,
        ]) { a, _ in a })
        let dataStream = try await RexDataStream.open(
            over: try await openStream(),
            ticket: try XCTUnwrap(ticket["ticket"] as? String)
        )
        decoder.nonce = dataStream.nonceString
        let pump = Task {
            for try await chunk in dataStream.bytes { decoder.add(chunk) }
        }
        try await decoder.ready()
        XCTAssertGreaterThan(recorder.lock.withLock { recorder.snapshotBytes }, 18)

        _ = try await control.call(RexTerminalSource.terminalWrite, scope.merging([
            "args": ["data": "Write-Host ('SP_W2_' + 'LIVE ' + '中文')\r"],
        ]) { a, _ in a })
        let liveSeen = await eventually(timeout: 10) { recorder.text.contains("SP_W2_LIVE 中文") }
        XCTAssertTrue(liveSeen, recorder.text)
        XCTAssertFalse(recorder.text.contains("\u{FFFD}"))

        decoder.close()
        await dataStream.close()
        await control.close()
        pump.cancel()
        drain.cancel()
    }
    #endif
}

#if os(macOS)
private final class ProcessSSHStream: RexByteStream, @unchecked Sendable {
    let incoming: AsyncThrowingStream<Data, Error>
    private let process: Process
    private let stdinHandle: FileHandle
    private let lock = NSLock()
    private var closed = false

    init(host: String, options: [String], command: String) throws {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/ssh")
        process.arguments = options + [host, command]
        let stdinPipe = Pipe()
        let stdoutPipe = Pipe()
        let stderrPipe = Pipe()
        process.standardInput = stdinPipe
        process.standardOutput = stdoutPipe
        process.standardError = stderrPipe
        try process.run()
        self.process = process
        self.stdinHandle = stdinPipe.fileHandleForWriting

        var sink: AsyncThrowingStream<Data, Error>.Continuation!
        incoming = AsyncThrowingStream { sink = $0 }
        let readHandle = stdoutPipe.fileHandleForReading
        Thread.detachNewThread { [sink] in
            while true {
                let chunk = readHandle.availableData
                if chunk.isEmpty {
                    sink!.finish()
                    return
                }
                sink!.yield(chunk)
            }
        }
    }

    func write(_ data: Data) async throws {
        try lock.withLock {
            guard !closed else { throw RexFailure("disconnected") }
            try stdinHandle.write(contentsOf: data)
        }
    }

    func close() async {
        let shouldClose: Bool = lock.withLock {
            defer { closed = true }
            return !closed
        }
        guard shouldClose else { return }
        try? stdinHandle.close()
        if process.isRunning { process.terminate() }
    }
}
#endif
