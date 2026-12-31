import Foundation
import ShinModels
import XCTest
@testable import Sessions

/// Port of `test/rex_windows_test.dart` (16 cases) plus NR-90 Windows Rex
/// protocol coverage (PowerShell quoting, probe/discovery, create, attach,
/// control/resize/list, path handling, and failure mapping).
final class RexWindowsTests: XCTestCase {
    static let pipe = #"\\.\pipe\rex-S-1-5-21-1-2-3-1001"#
    static let endpoint = "npipe:////./pipe/rex-S-1-5-21-1-2-3-1001"
    static let binary = #"C:\Program Files\Rex Server\rex.exe"#
    static let instanceId = "9ee8cfaf-871a-4c91-8dd7-90ff0b9526e6"
    static let hostId = "79de2d99-d57c-40a0-b6ce-b7241c160171"
    static let sessionId = "session:01a2175a-3f61-792f-b654-b049b17763a4"
    static let blockId = "block:01a2175a-3f61-7b5a-8db9-f85873473502"

    static func status(_ endpoint: String = endpoint, revision: Int = 24) -> [String: Any] {
        [
            "endpoint": endpoint,
            "instance_id": instanceId,
            "host_id": hostId,
            "api_revision": revision,
        ]
    }

    static func jsonString(_ object: [String: Any]) throws -> String {
        let data = try JSONSerialization.data(withJSONObject: object, options: [.withoutEscapingSlashes])
        return String(decoding: data, as: UTF8.self)
    }

    static func windowsView(
        session: String = sessionId,
        label: String = "win-dev",
        windowLabel: String = "main",
        blocks: [String] = [blockId]
    ) -> [String: Any] {
        [
            "revision": 1,
            "session_id": session,
            "label": label,
            "windows": [[
                "label": windowLabel,
                "layers": [[
                    "kind": "tiled",
                    "blocks": blocks.map { [
                        "block_id": $0,
                        "label": "shell",
                        "creator_name": RexProvider.terminalCreator,
                        "flavor": RexProvider.shellFlavor,
                        "host_id": hostId,
                    ] },
                ]],
            ]],
        ]
    }

    // MARK: - Status probe on a native Windows host (Dart tests 1–4)

    // Dart: status probe on a native Windows host — is an encoded PowerShell script that finds the msi install
    func testStatusProbeIsAnEncodedPowerShellScriptThatFindsTheMSIInstall() throws {
        let command = try RexProvider.statusCommand(nativeWindows: true)
        XCTAssertTrue(command.hasPrefix("powershell.exe -NoLogo -NoProfile "))
        let script = try XCTUnwrap(RexProvider.decodePowerShell(command))
        XCTAssertTrue(script.contains("Get-Command rex -CommandType Application"))
        XCTAssertTrue(script.contains(#"$env:ProgramFiles\Rex Server\rex.exe"#))
        XCTAssertTrue(script.contains("exit 127"))
        XCTAssertTrue(script.contains("--autostart=false --timeout 3s server status --json"))
        XCTAssertTrue(script.contains(RexProvider.binaryMarker))
        XCTAssertTrue(script.contains(#"exit $LASTEXITCODE"#))
        XCTAssertFalse(script.contains("command -v"))
    }

    // Dart: status probe on a native Windows host — names a saved pipe as Rex prints its endpoint
    func testStatusProbeNamesASavedPipeAsRexPrintsItsEndpoint() throws {
        let command = try RexProvider.statusCommand(socket: Self.pipe, nativeWindows: true)
        let script = try XCTUnwrap(RexProvider.decodePowerShell(command))
        XCTAssertTrue(script.contains("--server '\(Self.endpoint)' server status --json"))
    }

    // Dart: status probe on a native Windows host — refuses a Unix socket on Windows and a pipe elsewhere
    func testStatusProbeRefusesAUnixSocketOnWindowsAndAPipeElsewhere() {
        XCTAssertThrowsError(try RexProvider.statusCommand(socket: "/tmp/example/rex.sock", nativeWindows: true)) {
            XCTAssertEqual(($0 as? RexFailure)?.code, "invalid_target")
        }
        XCTAssertThrowsError(try RexProvider.statusCommand(socket: Self.pipe, nativeWindows: false)) {
            XCTAssertEqual(($0 as? RexFailure)?.code, "invalid_target")
        }
    }

    // Dart: status probe on a native Windows host — the POSIX probe is unchanged for other hosts
    func testThePOSIXProbeIsUnchangedForOtherHosts() throws {
        let command = try RexProvider.statusCommand()
        XCTAssertTrue(command.contains("command -v rex"))
        XCTAssertFalse(command.contains("powershell.exe"))
    }

    // MARK: - Status output (Dart tests 5–7)

    // Dart: status output — Windows output carries the found binary, then the status
    func testWindowsStatusOutputCarriesTheFoundBinaryThenTheStatus() throws {
        let raw = "\(RexProvider.binaryMarker) \(Self.binary)\r\n\(try Self.jsonString(Self.status()))\r\n"
        let parsed = try RexProvider.statusOutput(raw, nativeWindows: true)
        XCTAssertEqual(parsed.binary, Self.binary)
        let map = try XCTUnwrap(parsed.status as? [String: Any])
        XCTAssertEqual(map["endpoint"] as? String, Self.endpoint)
    }

    // Dart: status output — a binary path cmd could expand or split is refused
    func testABinaryPathCmdCouldExpandOrSplitIsRefused() throws {
        let statusJSON = try Self.jsonString(Self.status())
        let badPaths = [
            #"C:\Users\a"b\rex.exe"#,
            #"C:\Users\%USERNAME%\rex.exe"#,
            #"C:\Users\a&b\rex.exe"#,
            #"relative\rex.exe"#,
            #"C:\Program Files\Rex Server\other.exe"#,
            "C:\\Users\\a\u{2018}\\rex.exe",
            "C:\\Users\\a\u{2019}\\rex.exe",
            "C:\\Users\\a\u{201A}\\rex.exe",
            "C:\\Users\\a\u{201B}\\rex.exe",
        ]
        for bad in badPaths {
            XCTAssertFalse(RexProvider.isValidWindowsBinary(bad), bad)
            XCTAssertThrowsError(
                try RexProvider.statusOutput("\(RexProvider.binaryMarker) \(bad)\n\(statusJSON)", nativeWindows: true),
                bad
            ) {
                XCTAssertEqual(($0 as? RexFailure)?.code, "invalid_status")
            }
        }
        // Trailing newline injection must also be refused by binary validation.
        XCTAssertFalse(RexProvider.isValidWindowsBinary(Self.binary + "\n"))
        XCTAssertTrue(RexProvider.isValidWindowsBinary(Self.binary))
    }

    // Dart: status output — POSIX output is the status alone
    func testPOSIXStatusOutputIsTheStatusAlone() throws {
        let raw = try Self.jsonString(Self.status("unix:///tmp/example/rex.sock"))
        let parsed = try RexProvider.statusOutput(raw, nativeWindows: false)
        XCTAssertNil(parsed.binary)
        let map = try XCTUnwrap(parsed.status as? [String: Any])
        XCTAssertEqual(map["endpoint"] as? String, "unix:///tmp/example/rex.sock")
    }

    // MARK: - Endpoint check (Dart tests 8–11)

    // Dart: endpoint check — a native Windows host accepts its named pipe
    func testANativeWindowsHostAcceptsItsNamedPipe() throws {
        let parsed = try RexProvider.serverStatus(Self.status(), nativeWindows: true)
        XCTAssertEqual(parsed.socket, Self.pipe)
        XCTAssertEqual(parsed.instance, Self.instanceId)
        XCTAssertEqual(parsed.host, Self.hostId)
    }

    // Dart: endpoint check — a named pipe is refused on a non-Windows host
    func testANamedPipeIsRefusedOnANonWindowsHost() {
        XCTAssertThrowsError(try RexProvider.serverStatus(Self.status(), nativeWindows: false)) { error in
            guard let failure = error as? RexFailure else {
                return XCTFail("expected RexFailure, got \(error)")
            }
            XCTAssertEqual(failure.code, "local_socket_required")
            XCTAssertEqual(failure.providerFailure.kind, .unsupported)
            XCTAssertEqual(failure.providerFailure.message, "Rex must listen on a local Unix socket.")
        }
    }

    // Dart: endpoint check — a Unix socket is refused on a native Windows host
    func testAUnixSocketIsRefusedOnANativeWindowsHost() {
        XCTAssertThrowsError(
            try RexProvider.serverStatus(Self.status("unix:///tmp/example/rex.sock"), nativeWindows: true)
        ) { error in
            guard let failure = error as? RexFailure else {
                return XCTFail("expected RexFailure, got \(error)")
            }
            XCTAssertEqual(failure.code, "local_pipe_required")
            XCTAssertEqual(failure.providerFailure.kind, .unsupported)
            XCTAssertEqual(failure.providerFailure.message, "Rex must listen on a local named pipe.")
        }
    }

    // Dart: endpoint check — a pipe name with path or quote characters is refused
    func testAPipeNameWithPathOrQuoteCharactersIsRefused() {
        let badEndpoints = [
            "npipe:////./pipe/rex/../x",
            "npipe:////./pipe/rex'x",
            "npipe:////./pipe/",
            "npipe:////remote/pipe/rex-1",
            "npipe:////./pipe/rex x",
            "npipe:////./pipe/rex-1\n",
        ]
        for bad in badEndpoints {
            XCTAssertThrowsError(try RexProvider.serverStatus(Self.status(bad), nativeWindows: true), bad) {
                XCTAssertEqual(($0 as? RexFailure)?.code, "local_pipe_required")
            }
        }
    }

    // MARK: - Valid saved route (Dart test 12)

    // Dart: a Windows Rex terminal is a valid, saved route
    func testAWindowsRexTerminalIsAValidSavedRoute() throws {
        let target = RemoteSessionTarget(
            manager: .rex,
            name: Self.blockId,
            rexInstanceId: Self.instanceId,
            rexSessionId: Self.sessionId,
            rexSocket: Self.pipe
        )
        XCTAssertTrue(target.hasRexRoute)
        XCTAssertTrue(target.hasRexIdentity)
        XCTAssertTrue(target.isValid)

        let encoded = try JSONEncoder().encode(target)
        let restored = try JSONDecoder().decode(RemoteSessionTarget.self, from: encoded)
        XCTAssertTrue(restored.sameIdentity(target))

        let badTarget = RemoteSessionTarget(
            manager: .rex,
            name: Self.blockId,
            rexSocket: #"\\.\pipe\rex x"#
        )
        XCTAssertFalse(badTarget.hasRexRoute)

        let rexTarget = try XCTUnwrap(RexTarget(target))
        XCTAssertTrue(rexTarget.hasRoute)
        XCTAssertTrue(rexTarget.hasIdentity)
        XCTAssertTrue(rexTarget.isValid)
        XCTAssertTrue(rexTarget.sameTerminal(try XCTUnwrap(RexTarget(restored))))
        XCTAssertFalse(RexTarget(block: Self.blockId, socket: #"\\.\pipe\rex x"#).hasRoute)
        XCTAssertFalse(RexTarget(block: Self.blockId, socket: Self.pipe).hasIdentity)
    }

    // MARK: - Dial command (Dart test 13)

    // Dart: the dial command runs the found binary on the reported pipe
    func testTheDialCommandRunsTheFoundBinaryOnTheReportedPipe() throws {
        let command = try RexProvider.dialCommand(binary: Self.binary, pipe: Self.pipe)
        XCTAssertTrue(command.hasPrefix("powershell.exe -NoLogo -NoProfile "))
        XCTAssertEqual(
            RexProvider.decodePowerShell(command),
            "& '\(Self.binary)' __internal dial-stdio --server \(Self.endpoint)"
        )
        XCTAssertThrowsError(try RexProvider.dialCommand(binary: #"C:\Users\dev'neil\rex.exe"#, pipe: Self.pipe)) {
            XCTAssertEqual(($0 as? RexFailure)?.code, "invalid_target")
        }
        XCTAssertThrowsError(try RexProvider.dialCommand(binary: Self.binary + "\n", pipe: Self.pipe)) {
            XCTAssertEqual(($0 as? RexFailure)?.code, "invalid_target")
        }
        XCTAssertThrowsError(try RexProvider.dialCommand(binary: Self.binary, pipe: Self.pipe + "\n")) {
            XCTAssertEqual(($0 as? RexFailure)?.code, "invalid_target")
        }

        // Unified RexTransport.dialCommand dispatches both Windows pipes and POSIX sockets.
        XCTAssertEqual(try RexTransport.dialCommand(socket: Self.pipe, binary: Self.binary), command)
        let posixDial = try RexTransport.dialCommand(socket: "/Users/alice/Library/Application Support/rex/server.sock")
        XCTAssertTrue(posixDial.contains("__internal dial-stdio --server 'unix:///Users/alice/Library/Application%20Support/rex/server.sock'"))
    }

    // MARK: - Transport (Dart tests 14–16)

    private final class RecordedCommands: @unchecked Sendable {
        private let lock = NSLock()
        private var commands: [String] = []
        private var forwarded: [String] = []
        func addCommand(_ command: String) { lock.withLock { commands.append(command) } }
        func addForwarded(_ path: String) { lock.withLock { forwarded.append(path) } }
        var allCommands: [String] { lock.withLock { commands } }
        var allForwarded: [String] { lock.withLock { forwarded } }
    }

    // Dart: transport — a named pipe is reached through dial-stdio on an exec channel
    func testANamedPipeIsReachedThroughDialStdioOnAnExecChannel() async throws {
        let recorded = RecordedCommands()
        let fake = RexFakeControl { _, method, _ in
            .payload(["method": method])
        }
        let expectedDial = try RexProvider.dialCommand(binary: Self.binary, pipe: Self.pipe)
        let stream = try await RexTransport.openChannel(
            socket: Self.pipe,
            binary: Self.binary,
            forwardUnix: { _ in
                XCTFail("no Unix forward on Windows")
                throw RexFailure("unexpected")
            },
            execute: { command in
                recorded.addCommand(command)
                let (client, server) = PipeEnd.pair()
                let peer = FakeWebSocketPeer(server)
                Task {
                    try? await peer.acceptHandshake(protocol: RexControl.subprotocol)
                    _ = try? await peer.nextText()
                    try? await peer.sendJSON([
                        "type": "welcome",
                        "protocol": "rex.control.v1",
                        "api_revision": 24,
                    ])
                    while let event = try? await peer.nextEvent() {
                        if case .close(let code, _) = event {
                            try? await peer.sendClose(code ?? 1000)
                            break
                        }
                        guard case .message(.text(let text)) = event,
                              let row = try? JSONSerialization.jsonObject(with: Data(text.utf8)) as? [String: Any],
                              let id = row["id"] as? String,
                              let method = row["method"] as? String else { continue }
                        try? await peer.sendJSON([
                            "type": "response",
                            "id": id,
                            "payload": ["method": method],
                        ])
                    }
                }
                return client
            }
        )
        _ = fake
        let control = try await RexControl.connect(over: stream)
        let reply = try await control.call("session.list")
        XCTAssertEqual(reply["method"] as? String, "session.list")
        XCTAssertEqual(recorded.allCommands, [expectedDial])
        XCTAssertTrue(recorded.allForwarded.isEmpty)
        await control.close()
    }

    // Dart: transport — a Unix socket keeps the direct forward
    func testAUnixSocketKeepsTheDirectForward() async throws {
        let recorded = RecordedCommands()
        let (client, _) = PipeEnd.pair()
        let stream = try await RexTransport.openChannel(
            socket: "/tmp/example/rex.sock",
            forwardUnix: { path in
                recorded.addForwarded(path)
                return client
            },
            execute: { _ in
                XCTFail("no exec for Unix sockets")
                throw RexFailure("unexpected")
            }
        )
        XCTAssertEqual(recorded.allForwarded, ["/tmp/example/rex.sock"])
        XCTAssertTrue(recorded.allCommands.isEmpty)
        await stream.close()
    }

    // Dart: transport — a named pipe without a found binary is not installed
    func testANamedPipeWithoutAFoundBinaryIsNotInstalled() async {
        do {
            _ = try await RexTransport.openChannel(
                socket: Self.pipe,
                binary: nil,
                forwardUnix: { _ in throw RexFailure("unused") },
                execute: { _ in throw RexFailure("unused") }
            )
            XCTFail("expected not_installed")
        } catch {
            XCTAssertEqual((error as? RexFailure)?.code, "not_installed")
        }
    }

    // MARK: - NR-90 Windows Rex protocol extensions (quoting, probe, discovery, create, attach, failure mapping)

    func testPowerShellQuotingDoublesASCIIAndSmartSingleQuotes() {
        XCTAssertEqual(RexProvider.quotePowerShell("plain"), "'plain'")
        XCTAssertEqual(RexProvider.quotePowerShell("dev'neil"), "'dev''neil'")
        for unit: UInt16 in [0x0027, 0x2018, 0x2019, 0x201A, 0x201B] {
            XCTAssertTrue(RexProvider.isPowerShellSingleQuote(unit))
            let scalar = String(UnicodeScalar(unit)!)
            XCTAssertEqual(RexProvider.quotePowerShell("a\(scalar); calc.exe"), "'a\(scalar)\(scalar); calc.exe'")
        }
        XCTAssertFalse(RexProvider.isPowerShellSingleQuote(0x0022)) // double quote
        XCTAssertEqual(RexProvider.decodePowerShell("echo not-powershell"), nil)
    }

    func testProbeDetectsNativeWindowsFromSavedPipeAndMapsTargetChangedAndFailures() async throws {
        XCTAssertTrue(RexProvider.resolveNativeWindows(expectedSocket: Self.pipe, nativeWindows: false))
        XCTAssertTrue(RexProvider.resolveNativeWindows(expectedSocket: nil, nativeWindows: true))
        XCTAssertFalse(RexProvider.resolveNativeWindows(expectedSocket: "/tmp/example/rex.sock", nativeWindows: false))

        let statusJSON = try Self.jsonString(Self.status())
        let probe = try await RexTransport.probe(
            expectedSocket: Self.pipe,
            nativeWindows: false,
            run: { command in
                let script = try XCTUnwrap(RexProvider.decodePowerShell(command))
                XCTAssertTrue(script.contains("--server '\(Self.endpoint)'"))
                return (0, false, "\u{FEFF}\(RexProvider.binaryMarker) \(Self.binary)\r\n\(statusJSON)\r\n")
            }
        )
        XCTAssertTrue(probe.nativeWindows)
        XCTAssertEqual(probe.binary, Self.binary)
        XCTAssertEqual(probe.server.socket, Self.pipe)

        // target_changed when reported pipe differs from saved pipe.
        let otherPipeJSON = try Self.jsonString(Self.status("npipe:////./pipe/rex-other"))
        XCTAssertThrowsError(
            try RexProvider.parseProbe(
                exitCode: 0, denied: false,
                output: "\(RexProvider.binaryMarker) \(Self.binary)\r\n\(otherPipeJSON)\r\n",
                expectedSocket: Self.pipe, nativeWindows: true
            )
        ) {
            XCTAssertEqual(($0 as? RexFailure)?.code, "target_changed")
        }

        // Exit code 127 -> not_installed, denied -> permission_denied, other non-zero -> server_stopped.
        XCTAssertThrowsError(
            try RexProvider.parseProbe(exitCode: 127, denied: false, output: "", nativeWindows: true)
        ) { XCTAssertEqual(($0 as? RexFailure)?.code, "not_installed") }
        XCTAssertThrowsError(
            try RexProvider.parseProbe(exitCode: 1, denied: true, output: "", nativeWindows: true)
        ) { XCTAssertEqual(($0 as? RexFailure)?.code, "permission_denied") }
        XCTAssertThrowsError(
            try RexProvider.parseProbe(exitCode: 1, denied: false, output: "", nativeWindows: true)
        ) { XCTAssertEqual(($0 as? RexFailure)?.code, "server_stopped") }
    }

    func testWindowsDiscoveryListsTargetsThroughDialStdioAndPreservesPipeRoute() async throws {
        let recorded = RecordedCommands()
        let statusJSON = try Self.jsonString(Self.status())
        let fake = FakeRexServer(views: [Self.sessionId: Self.windowsView()]) { _ in }
        let targets = try await RexTransport.discover(
            nativeWindows: true,
            run: { command in
                recorded.addCommand(command)
                return (0, false, "\(RexProvider.binaryMarker) \(Self.binary)\r\n\(statusJSON)\r\n")
            },
            forwardUnix: { _ in
                XCTFail("discovery on Windows must not forward Unix sockets")
                throw RexFailure("unexpected")
            },
            execute: { command in
                recorded.addCommand(command)
                return try await fake.opener()
            }
        )
        XCTAssertEqual(targets.count, 1)
        let target = try XCTUnwrap(targets.first)
        XCTAssertEqual(target.block, Self.blockId)
        XCTAssertEqual(target.socket, Self.pipe)
        XCTAssertEqual(target.instanceId, Self.instanceId)
        XCTAssertEqual(target.sessionId, Self.sessionId)
        XCTAssertEqual(target.sessionLabel, "win-dev")
        XCTAssertTrue(target.hasRoute)
        XCTAssertTrue(target.hasIdentity)
        XCTAssertEqual(recorded.allCommands.count, 2)
        XCTAssertEqual(recorded.allCommands[1], try RexProvider.dialCommand(binary: Self.binary, pipe: Self.pipe))
    }

    func testWindowsCreatePassesWindowsCwdAndIsIdempotentOnRetry() async throws {
        let server = RexServerStatus(socket: Self.pipe, instance: Self.instanceId, host: Self.hostId)
        let request = RexCreateRequest(name: "win-build", operationId: "op-win-1", directory: #"C:\Users\dev\repo"#)

        final class Store: @unchecked Sendable {
            let lock = NSLock()
            var sessions: [String: [String: Any]] = [:]
            var sent = 0
        }
        let store = Store()
        let fake = RexFakeControl { _, method, payload in
            store.lock.withLock {
                switch method {
                case "session.list":
                    return .payload(["sessions": store.sessions.map { id, view in
                        ["session_id": id, "label": view["label"] ?? NSNull()]
                    }])
                case "session.attach":
                    guard let view = store.sessions[payload["session_id"] as? String ?? ""] else {
                        return .error("session_not_found")
                    }
                    return .payload(["view": view])
                case "session.create":
                    let windows = payload["initial_windows"] as? [[String: Any]] ?? []
                    store.sessions[Self.sessionId] = Self.windowsView(
                        session: Self.sessionId,
                        label: payload["label"] as? String ?? "",
                        windowLabel: windows.first?["window_label"] as? String ?? "",
                        blocks: [Self.blockId]
                    )
                    return .payload(["session_id": Self.sessionId])
                default:
                    return .error("not_found")
                }
            }
        }

        let control = try await fake.connect()
        let first = try await RexProvider.create(request, control: control, server: server, markSent: {
            store.lock.withLock { store.sent += 1 }
        })
        XCTAssertEqual(first.socket, Self.pipe)
        XCTAssertEqual(first.block, Self.blockId)
        XCTAssertTrue(first.hasIdentity)
        XCTAssertEqual(store.sent, 1)

        let createPayload = try XCTUnwrap(fake.payloads("session.create").first)
        let window = try XCTUnwrap((createPayload["initial_windows"] as? [[String: Any]])?.first)
        let block = (window["layout"] as? [String: Any])?["block"] as? [String: Any]
        XCTAssertEqual((block?["options"] as? [String: Any])?["cwd"] as? String, #"C:\Users\dev\repo"#)

        // Retry finds the same operation and sends no second session.create.
        let retry = try await RexProvider.create(request, control: control, server: server, markSent: {
            store.lock.withLock { store.sent += 1 }
        })
        XCTAssertEqual(retry.block, Self.blockId)
        XCTAssertEqual(retry.socket, Self.pipe)
        XCTAssertEqual(store.sent, 1)
        XCTAssertEqual(fake.payloads("session.create").count, 1)
        await control.close()
    }

    func testWindowsTerminalSourceAttachResizeWriteAndSnapshotOverDialStdio() async throws {
        let recorded = RecordedCommands()
        let snapshot = RexProtocolTests.envelope()
        let live = Data("PS C:\\Users\\dev> 中文\r\n".utf8)
        let fake = FakeRexServer(views: [Self.sessionId: Self.windowsView()]) { peer in
            try await peer.sendBinary(snapshot)
            try await peer.sendBinary(live)
        }
        let server = RexServerStatus(socket: Self.pipe, instance: Self.instanceId, host: Self.hostId)
        let target = RexTarget(
            block: Self.blockId, socket: Self.pipe, instanceId: Self.instanceId, sessionId: Self.sessionId
        )
        let opener = RexTransport.streamOpener(
            socket: Self.pipe,
            binary: Self.binary,
            forwardUnix: { _ in
                XCTFail("no Unix forward on Windows")
                throw RexFailure("unexpected")
            },
            execute: { command in
                recorded.addCommand(command)
                return try await fake.opener()
            }
        )
        final class OutputBox: @unchecked Sendable {
            let lock = NSLock()
            var data = Data()
            func append(_ chunk: Data) { lock.withLock { data.append(chunk) } }
            var text: String { lock.withLock { String(decoding: data, as: UTF8.self) } }
        }
        let output = OutputBox()
        let source = RexTerminalSource(
            target: target, server: server, columns: 100, rows: 30,
            openStream: opener,
            convert: { bytes in
                guard bytes == snapshot else { throw RexFailure("unexpected_snapshot") }
                return Data("RESTORED_WIN\r\n".utf8)
            },
            delivery: DispatchQueue(label: "rex-windows-source-test")
        )
        source.onOutput = output.append
        source.start()

        let ready = await eventually(timeout: 5) {
            output.text == "RESTORED_WIN\r\nPS C:\\Users\\dev> 中文\r\n"
        }
        XCTAssertTrue(ready, output.text)
        XCTAssertEqual(source.resolvedTarget?.socket, Self.pipe)
        XCTAssertEqual(recorded.allCommands.count, 2) // control + data dial-stdio
        let expectedDial = try RexProvider.dialCommand(binary: Self.binary, pipe: Self.pipe)
        XCTAssertEqual(Set(recorded.allCommands), [expectedDial])

        source.send(Data("Write-Host 'ok'\r".utf8))
        let wrote = await eventually(timeout: 5) { fake.payloads(RexTerminalSource.terminalWrite).count == 1 }
        XCTAssertTrue(wrote)
        let resizeArgs = fake.payloads(RexTerminalSource.terminalResize).first?["args"] as? [String: Int]
        XCTAssertEqual(resizeArgs, ["columns": 100, "rows": 30])
        source.stop()
    }

    func testWindowsFailureMappingToRemoteProviderFailureCoversAllCodes() {
        let cases: [(RexFailure, RemoteProviderFailureKind, String, Bool)] = [
            (RexFailure("not_installed"), .unavailable, "Rex is not installed.", false),
            (RexFailure("permission_denied"), .permissionDenied, "Permission to the Rex server was denied.", false),
            (RexFailure("server_stopped"), .unavailable,
             "The Rex server is stopped or inaccessible. Start it on the server, then refresh.", false),
            (RexFailure("timeout"), .timeout, "Rex did not answer in time. Retry when ready.", true),
            (RexFailure("update_required"), .unsupported,
             "Update Rex to \(RexControl.minimumVersion) or later on the server.", false),
            (RexFailure("local_pipe_required"), .unsupported, "Rex must listen on a local named pipe.", false),
            (RexFailure("local_socket_required"), .unsupported, "Rex must listen on a local Unix socket.", false),
            (RexFailure("target_changed"), .unavailable,
             "The Rex session changed while loading. Refresh to try again.", true),
            (RexFailure("view_unavailable", cause: "conflict"), .unavailable,
             "Rex could not show this session right now (Rex: conflict). Refresh to try again.", true),
        ]
        for (failure, kind, message, retryable) in cases {
            XCTAssertEqual(failure.providerFailure.kind, kind, failure.code)
            XCTAssertEqual(failure.providerFailure.message, message, failure.code)
            XCTAssertEqual(failure.providerException.failure, failure.providerFailure, failure.code)
            XCTAssertEqual(failure.retryable, retryable, failure.code)
        }
    }
}
