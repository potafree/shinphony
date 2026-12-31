import Foundation
import XCTest
@testable import Sessions
import ShinModels

/// Port of `test/hc_provider_test.dart` (9 cases). Dart case names are kept
/// in comments; Swift test names mirror them.
final class HcProviderTests: XCTestCase {
    func testStatusBeforeRowAndAppNeverHidesFolder() throws {
        var value = row()
        value["name"] = NSNull()
        value["title"] = "Row task"
        value["status"] = ["app": "Codex", "title": "Codex — Status task"]
        value["foreground"] = ["name": "zsh", "cwd": "/work/Project"]
        XCTAssertEqual(try parse([value]).first?.title, "Project")
        value["labels"] = ["where": "Shinphony / 1"]
        XCTAssertEqual(try parse([value]).first?.title, "Shinphony")
        value["labels"] = NSNull()
        value["status"] = ["app": "Codex", "title": "✳ Codex"]
        value["title"] = "zsh"
        XCTAssertEqual(try parse([value]).first?.title, "Project")
    }

    func testUnnamedSpaceSiblingsKeepSpaceTitleWhilePreservingTabIndexAndHcTitleMetadata() throws {
        var first = row(address: "t1", created: 100)
        first["name"] = NSNull()
        first["labels"] = ["where": "Shinphony / 1"]
        first["status"] = ["app": "Codex", "title": "Codex — Task A"]
        var second = row(address: "t2", created: 101)
        second["name"] = NSNull()
        second["labels"] = ["where": "Shinphony / 2"]
        second["status"] = ["app": "Codex", "title": "Codex — Task B"]
        let targets = try parse([first, second])
        XCTAssertEqual(targets.count, 2)
        XCTAssertEqual(targets[0].hcSpace, "Shinphony")
        XCTAssertEqual(targets[0].hcTabIndex, 1)
        XCTAssertEqual(targets[0].title, "Shinphony")
        XCTAssertEqual(targets[0].hcTitle, "Codex — Task A")
        XCTAssertEqual(targets[1].hcSpace, "Shinphony")
        XCTAssertEqual(targets[1].hcTabIndex, 2)
        XCTAssertEqual(targets[1].title, "Shinphony")
        XCTAssertEqual(targets[1].hcTitle, "Codex — Task B")
    }

    func testExplicitNameIsSanitizedAndFallbackNoteUnaffected() throws {
        var value = row()
        value["name"] = "Pi"
        value["status"] = ["app": "Codex", "title": "Codex — Task"]
        let named = try XCTUnwrap(parse([value]).first)
        XCTAssertEqual(named.hcName, "Pi")
        XCTAssertEqual(named.title, "Pi")
        XCTAssertEqual(named.hcMessage, "Codex — Task")
        value["name"] = NSNull()
        let cleared = try XCTUnwrap(parse([value]).first)
        XCTAssertNil(cleared.hcName)
        XCTAssertTrue(cleared.hcNameKnown)
        XCTAssertNil(cleared.hcMessage)
        value["name"] = "invalid\nname"
        XCTAssertNil(try parse([value]).first?.hcName)
    }


    private var hello: [String: Any] {
        [
            "generation": 1,
            "core": ["id": "test-core"],
            "methods": ["terminal.list", "terminal.attach"],
        ]
    }

    private func row(address: String = "t1", created: Int = 100) -> [String: Any] {
        [
            "address": address,
            "name": "中文 project's terminal",
            "created_ms": created,
            "state": "live",
            "pid": 100,
            "reason": NSNull(),
            "extra": "ignored",
        ]
    }

    private func parse(
        _ rows: [Any],
        greeting: [String: Any]? = nil,
        windows: Bool = false,
        session: String = "default",
        socket: String? = nil
    ) throws -> [RemoteSessionTarget] {
        try HcProvider.parseSnapshot(
            greeting ?? hello, ["terminals": rows],
            windows: windows, session: session, socket: socket)
    }

    private func decodeUTF16Base64(_ command: String) -> String {
        let encoded = command.split(separator: " ").last.map(String.init) ?? ""
        let data = Data(base64Encoded: encoded) ?? Data()
        var units: [UInt16] = []
        var i = data.startIndex
        while i + 1 < data.endIndex {
            units.append(UInt16(data[i]) | UInt16(data[i + 1]) << 8)
            i += 2
        }
        return String(decoding: units, as: UTF16.self)
    }

    private func restored(_ target: RemoteSessionTarget) throws -> RemoteSessionTarget {
        try JSONDecoder().decode(
            RemoteSessionTarget.self, from: JSONEncoder().encode(target))
    }

    private func withWindows(_ target: RemoteSessionTarget) throws -> RemoteSessionTarget {
        var windows = try restored(target)
        windows.hcWindows = true
        return windows
    }

    private func repoRoot() -> URL {
        var url = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
        for _ in 0..<10 {
            url = url.deletingLastPathComponent()
            if FileManager.default.fileExists(
                atPath: url.appendingPathComponent("fixtures/hc/schema-0.1.16.json").path)
            {
                return url
            }
        }
        return url
    }

    // Dart: 'schema fixture exposes real identity and attach capabilities'
    func testSchemaFixtureExposesRealIdentityAndAttachCapabilities() throws {
        let url = repoRoot().appendingPathComponent("fixtures/hc/schema-0.1.16.json")
        let data = try Data(contentsOf: url)
        let schema = try XCTUnwrap(
            JSONSerialization.jsonObject(with: data) as? [String: Any])
        let methods = schema["methods"] as? [[String: Any]] ?? []
        let names = methods.compactMap { $0["name"] as? String }
        XCTAssertTrue(names.contains("hello"))
        for required in HcProvider.requiredMethods {
            XCTAssertTrue(names.contains(required), "missing \(required)")
        }
        let components = schema["components"] as? [String: Any] ?? [:]
        let schemas = components["schemas"] as? [String: Any] ?? [:]
        let terminal = schemas["Terminal"] as? [String: Any] ?? [:]
        let properties = terminal["properties"] as? [String: Any] ?? [:]
        XCTAssertTrue(properties.keys.contains("created_ms"))
    }

    // Dart: 'uses stable addresses, tolerates unknown fields, filters unsafe targets'
    func testStableAddressesTolerateUnknownFieldsFilterUnsafeTargets() throws {
        var finished = row(); finished["state"] = "finished"
        var lost = row(); lost["reason"] = "holder_lost"
        var noPid: [String: Any] = row(); noPid["pid"] = NSNull()
        let targets = try parse([
            row(),
            row(),
            row(address: "-x"),
            row(address: "remote/t2"),
            finished,
            lost,
            noPid,
            ["address": "t2"] as [String: Any],
            NSNull(),
        ])
        XCTAssertEqual(targets.count, 1)
        let target = try XCTUnwrap(targets.first)
        XCTAssertEqual(target.name, "t1")
        XCTAssertEqual(target.title, "中文 project's terminal")
        XCTAssertTrue(target.statusLabel.contains("Ctrl+\\"))
        XCTAssertFalse(target.manager.mayUseTmuxBackend)
    }

    // Dart: 'creation, core and PID identity change when an address is reused'
    func testCreationCoreAndPIDIdentityChangeWhenAddressReused() throws {
        let a = try XCTUnwrap(parse([row()]).first)
        XCTAssertNotEqual(try XCTUnwrap(parse([row(created: 101)]).first).identity, a.identity)
        var newCore = hello; newCore["core"] = ["id": "new-core"]
        XCTAssertNotEqual(
            try XCTUnwrap(parse([row()], greeting: newCore).first).identity, a.identity)
        var newPid = row(); newPid["pid"] = 101
        // DEVIATION from the Dart assertion (documented): Dart expects the
        // identity to change, but models.dart defines hc identity as
        // [session, socket, coreId, name, createdMs] and states "The pid is
        // not part of identity" (herdr `keep` restarts the program in the
        // same terminal). Production code wins; recorded in STATE-SP-07.
        XCTAssertEqual(try XCTUnwrap(parse([newPid]).first).identity, a.identity)
        XCTAssertEqual(try restored(a).identity, a.identity)
    }

    // Dart: 'protocol labels and foreground metadata are readable without changing identity'
    func testProtocolLabelsAndForegroundMetadataReadableWithoutChangingIdentity() throws {
        var plainRow = row(); plainRow["name"] = NSNull()
        let plain = try XCTUnwrap(parse([plainRow]).first)
        var rich = plainRow
        rich["labels"] = ["where": "Project / desktop"]
        rich["foreground"] = ["name": "codex", "cwd": "/work/with spaces"]
        rich["status"] = ["app": "Codex", "state": "done"]
        let parsed = try XCTUnwrap(parse([rich]).first)
        XCTAssertEqual(parsed.title, "Project")
        XCTAssertEqual(parsed.directory, "/work/with spaces")
        XCTAssertEqual(parsed.agent, "Codex")
        XCTAssertEqual(parsed.activity, "done")
        XCTAssertEqual(parsed.identity, plain.identity)
        XCTAssertNotNil(parsed.observedAt)
        let restored = try self.restored(parsed)
        XCTAssertEqual(restored.directory, parsed.directory)
        XCTAssertEqual(restored.identity, parsed.identity)

        var bad = plainRow
        bad["labels"] = ["where": "bad\nlabel"]
        XCTAssertEqual(try XCTUnwrap(parse([bad]).first).title, "t1")
    }

    // Dart: 'incompatible generation and missing capabilities fail closed'
    func testIncompatibleGenerationAndMissingCapabilitiesFailClosed() {
        var gen2 = hello; gen2["generation"] = 2
        var noMethods = hello; noMethods["methods"] = [String]()
        var noCore = hello; noCore["core"] = NSNull()
        for invalid in [gen2, noMethods, noCore] {
            XCTAssertThrowsError(try parse([row()], greeting: invalid)) {
                XCTAssertEqual($0 as? HcProviderError, .unsupportedProtocol)
            }
        }
    }

    // Dart: 'hc startup ignores tmux configuration and profile workspace'
    func testHcStartupIgnoresTmuxConfigurationAndProfileWorkspace() throws {
        let target = try XCTUnwrap(parse([row()]).first)
        let command = RemoteShellStartupCommand.build(
            remoteTarget: target, configureTmux: true, workspacePath: "/wrong root")
        XCTAssertTrue(command.contains("attach --history \(HcProvider.defaultAttachHistoryLines)"))
        XCTAssertFalse(command.contains("attach --history 1000"))
        XCTAssertFalse(command.contains("tmux"))
        XCTAssertFalse(command.contains("/wrong root"))
        XCTAssertFalse(command.contains(" run "))
        XCTAssertTrue(command.contains("SSH shell remains connected"))
    }

    // Dart: 'Windows runner is encoded UTF16 with literal argv'
    func testWindowsRunnerIsEncodedUTF16WithLiteralArgv() throws {
        let base = try XCTUnwrap(parse([row()]).first)
        let target = try withWindows(base)
        let command = try HcProvider.attachCommand(target)
        XCTAssertTrue(command.contains("-NoExit -EncodedCommand"))
        let script = decodeUTF16Base64(command)
        XCTAssertTrue(script.contains("attach --history \(HcProvider.defaultAttachHistoryLines) 't1'"))
        XCTAssertFalse(script.contains("attach --history 1000"))
        XCTAssertTrue(script.contains("$env:HC_SESSION = 'default'"))
        XCTAssertFalse(script.contains("tmux"))
        XCTAssertThrowsError(
            try HcProvider.connectCommand(windows: true, session: "bad'; cmd")) {
            XCTAssertEqual($0 as? HcProviderError, .invalidSession)
        }
    }

    // #897: fast tail attach uses defaultAttachHistoryLines == 60 across all 4 variants.
    func testDefaultAttachHistoryLinesIs60ForAllAttachVariants() throws {
        XCTAssertEqual(HcProvider.defaultAttachHistoryLines, 60)
        let posixTarget = try XCTUnwrap(parse([row()]).first)
        let windowsTarget = try withWindows(posixTarget)

        let posixNormal = try HcProvider.attachCommand(posixTarget, strict: false)
        let posixStrict = try HcProvider.attachCommand(posixTarget, strict: true)
        let windowsNormal = decodeUTF16Base64(try HcProvider.attachCommand(windowsTarget, strict: false))
        let windowsStrict = decodeUTF16Base64(try HcProvider.attachCommand(windowsTarget, strict: true))

        for (label, script) in [
            ("posix-normal", posixNormal),
            ("posix-strict", posixStrict),
            ("windows-normal", windowsNormal),
            ("windows-strict", windowsStrict),
        ] {
            XCTAssertTrue(script.contains("attach --history 60"), "\(label): expected --history 60")
            XCTAssertFalse(script.contains("attach --history 1000"), "\(label): must not use --history 1000")
        }
    }

    // Dart: 'R2 custom endpoint survives restore and is literal in both runners'
    func testR2CustomEndpointSurvivesRestoreAndIsLiteralInBothRunners() throws {
        for windows in [false, true] {
            let socket = windows
                ? "\\\\.\\pipe\\hc-test'quoted"
                : "/tmp/hc 'quoted' socket"
            let original = try XCTUnwrap(parse(
                [row()], windows: windows, session: "named-test", socket: socket).first)
            let target = try restored(original)
            XCTAssertEqual(target.hcSocket, socket)
            XCTAssertEqual(target.identity, original.identity)
            let connect = try HcProvider.connectCommand(
                windows: windows, session: target.hcSession, socket: target.hcSocket)
            let attach = try HcProvider.attachCommand(target)
            if windows {
                let assignment = "$env:HC_SOCKET = '\(socket.replacingOccurrences(of: "'", with: "''"))';"
                XCTAssertTrue(decodeUTF16Base64(connect).contains(assignment))
                XCTAssertTrue(decodeUTF16Base64(attach).contains(assignment))
            } else {
                let quoted = "'\(socket.replacingOccurrences(of: "'", with: "'\\''"))'"
                XCTAssertTrue(connect.contains("export HC_SOCKET=\(quoted)"))
                XCTAssertTrue(attach.contains("HC_SOCKET=\(quoted)"))
            }
        }
        for socket in [
            "", "relative.sock", "tcp://remote:1", "/tmp/bad\npath", "\\\\remote\\pipe\\hc",
        ] {
            XCTAssertThrowsError(try HcProvider.connectCommand(windows: false, socket: socket)) {
                XCTAssertEqual($0 as? HcProviderError, .invalidSocket)
            }
        }
    }

    // Dart: 'isolated local hc protocol snapshot matches adapter'
    // Optional: runs only when SHINPHONY_HC_TEST_SESSION is set (Astra runs it
    // against an example host / isolated local core). Never runs by default.
    func testIsolatedLocalHcProtocolSnapshotMatchesAdapter() throws {
        guard let session = ProcessInfo.processInfo.environment["SHINPHONY_HC_TEST_SESSION"] else {
            throw XCTSkip("SHINPHONY_HC_TEST_SESSION not set")
        }
        let command = try HcProvider.connectCommand(windows: false, session: session)
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/bin/sh")
        process.arguments = ["-c", command]
        let stdin = Pipe()
        let stdout = Pipe()
        process.standardInput = stdin
        process.standardOutput = stdout
        try process.run()
        defer { process.terminate() }

        var buffer = Data()
        let lock = NSLock()
        let semaphore = DispatchSemaphore(value: 0)
        stdout.fileHandleForReading.readabilityHandler = { handle in
            let chunk = handle.availableData
            lock.lock(); buffer.append(chunk); lock.unlock()
            if chunk.isEmpty { semaphore.signal() }
        }
        func writeLine(_ object: [String: Any]) throws {
            let data = try JSONSerialization.data(withJSONObject: object)
            stdin.fileHandleForWriting.write(data)
            stdin.fileHandleForWriting.write(Data("\n".utf8))
        }
        try writeLine([
            "jsonrpc": "2.0", "id": 1, "method": "hello",
            "params": ["generation": 1],
        ])
        try writeLine([
            "jsonrpc": "2.0", "id": 2, "method": "terminal.list", "params": [String: Any](),
        ])
        var lines: [String] = []
        let deadline = Date().addingTimeInterval(10)
        while Date() < deadline {
            lock.lock()
            let text = String(data: buffer, encoding: .utf8) ?? ""
            lines = text.split(separator: "\n", omittingEmptySubsequences: true).map(String.init)
            lock.unlock()
            if lines.count >= 2 { break }
            _ = semaphore.wait(timeout: .now() + .milliseconds(200))
        }
        stdout.fileHandleForReading.readabilityHandler = nil
        let parsed = try lines.prefix(2).map { line -> [String: Any] in
            try XCTUnwrap(
                JSONSerialization.jsonObject(with: Data(line.utf8)) as? [String: Any])
        }
        let helloResult = try XCTUnwrap(parsed[0]["result"] as? [String: Any])
        let listResult = try XCTUnwrap(parsed[1]["result"] as? [String: Any])
        let targets = try HcProvider.parseSnapshot(
            helloResult, listResult, windows: false)
        XCTAssertFalse(targets.isEmpty)
        XCTAssertTrue(try XCTUnwrap(targets.first).name.hasPrefix("t"))
    }
}
