import Foundation
import ShinAuth
import ShinModels
import XCTest
@testable import ShinPairing

final class DeviceKeyInstallerTests: XCTestCase {
    private let id = DeviceKeyID("se-p256:12345678-1234-1234-1234-123456789abc")!
    private var key: PublicDeviceKey { PublicDeviceKey(id: id, publicKey: ScriptedDeviceKeys.line(id)) }
    private let target = ServerProfile(id: "h", name: "My computer", host: "example.invalid", port: 22, username: "alex")

    func testThePrecheckAndPreviewOnlyReadOnPosixAndWindows() async throws {
        for platform in [FakeHookHost.Platform.posix, .windowsAdministrator] {
            let host = FakeHookHost(platform)
            let installer = DeviceKeyInstaller(runner: host)
            let listed = try await installer.precheck()
            XCTAssertEqual(listed, [])
            let preview = try await installer.preview(key, on: target)
            let writes = await host.writes
            XCTAssertEqual(writes.count, 0, "\(platform)")
            let reads = await host.reads
            XCTAssertFalse(reads.isEmpty)
            let commands = await host.commands.map(\.argv)
            XCTAssertTrue(commands.allSatisfy(DeviceKeyInstaller.readOnlyCommands.contains), "\(commands)")
            XCTAssertEqual(preview.addition, key.publicKey + " shinphony:" + id.rawValue)
            try await installer.install(key)
            let afterInstall = await host.writes
            XCTAssertEqual(afterInstall.sorted(), [host.journalFile, host.keysFile].sorted())
        }
    }

    func testThePreviewSaysWhatWhereAndForWhichUserBeforeAnyWrite() async throws {
        let host = FakeHookHost()
        let preview = try await DeviceKeyInstaller(runner: host).preview(key, on: target)
        XCTAssertEqual(preview.keyID, id)
        XCTAssertEqual(preview.fingerprint, "SHA256:fixture")
        XCTAssertEqual(preview.addition, key.publicKey + " shinphony:" + id.rawValue)
        XCTAssertEqual(preview.host, "example.invalid")
        XCTAssertEqual(preview.user, "alex")
        XCTAssertTrue(preview.fileDescription.contains("authorized_keys"))
        XCTAssertTrue(preview.fileDescription.contains("alex"))
        let writes = await host.writes
        XCTAssertEqual(writes, [])
    }

    func testTheClientInvokesTheHookKeysCommandWithTheExactArgv() async throws {
        let host = FakeHookHost()
        let installer = DeviceKeyInstaller(runner: host)
        _ = try await installer.precheck()
        _ = try await installer.preview(key, on: target)
        try await installer.install(key)
        let commands = await host.commands
        XCTAssertEqual(commands.map(\.argv), [["keys", "list"], ["keys", "preview"], ["keys", "install"]])
        XCTAssertNil(commands[0].input)
        let expected: JSONValue = .object(["id": .string(id.rawValue), "publicKey": .string(key.publicKey)])
        XCTAssertEqual(commands[1].input.flatMap(PairJSON.parse), expected)
        XCTAssertEqual(commands[2].input.flatMap(PairJSON.parse), expected)
    }

    func testAPreviewForAnotherLineIsRefusedAndAHookErrorStaysBounded() async throws {
        struct Lying: HookCommandRunner {
            let reply: HookCommandResult
            func run(_ command: [String], input: String?) async throws -> HookCommandResult { reply }
        }
        let other = #"{"schema":1,"id":"se-p256:12345678-1234-1234-1234-123456789abc","fingerprint":"x","addition":"ssh-ed25519 AAAA other"}"#
        do {
            _ = try await DeviceKeyInstaller(runner: Lying(reply: HookCommandResult(exitCode: 0, stdout: other, stderr: "")))
                .preview(key, on: target)
            XCTFail("accepted another line")
        } catch {
            XCTAssertEqual(error as? DeviceKeySetupError, .hook(code: "keys_invalid_response"))
        }
        for (stderr, code) in [("keys_already_authorized_elsewhere", "keys_already_authorized_elsewhere"),
                               ("bash: line 1: secret-ish text", "keys_operation_failed")] {
            do {
                try await DeviceKeyInstaller(runner: Lying(reply: HookCommandResult(exitCode: 1, stdout: "", stderr: stderr)))
                    .install(key)
                XCTFail("install succeeded")
            } catch {
                XCTAssertEqual(error as? DeviceKeySetupError, .hook(code: code))
            }
        }
        let host = FakeHookHost()
        await host.setListUnsupported(true)
        do {
            _ = try await DeviceKeyInstaller(runner: host).precheck()
            XCTFail("old Hook accepted")
        } catch {
            XCTAssertEqual(error as? DeviceKeySetupError, .hook(code: "hardware_key_helper_update_required"))
        }
    }

    func testRevocationCanReuseAPreviouslyPhoneVerifiedLocalHelperWithoutTheCdn() async throws {
        let host = FakeHookHost()
        let installer = DeviceKeyInstaller(runner: host)
        _ = try await installer.precheck()
        _ = try await installer.preview(key, on: target)
        try await installer.install(key)
        let commands = await host.commands.map(\.argv)
        XCTAssertTrue(commands.allSatisfy { $0.first == "keys" })
        XCTAssertFalse(commands.joined().contains { $0.contains("curl") || $0.contains("download") || $0.contains("install-hook") })
    }

    func testKeyMaterialNeverAppearsInLogsErrorsOrDescription() async throws {
        let h = await KeySetupHarness()
        let failures: [DeviceKeySetupError] = [
            .duplicateHopIDs, .hopMissing, .routeChanged, .serverChangedDuringSetup, .removalPending, .keyChanged,
            .notPasswordRoute, .noMatchingSetupRecord, .deviceUnsupported, .busy, .recoveryPending, .targetNotProven,
            .saveNotConfirmed, .slotNotSaved, .cleanupPending, .invalidRecoveryRecord, .invalidHelperHash,
            .journalUnreadable, .choiceRequired, .loginNotSaved, .consentCancelled,
            .deviceKey(stage: "create", outcome: .cancelled, reason: "user_cancelled"), .hook(code: "keys_operation_failed"),
        ]
        var seen: [String] = failures.flatMap { [$0.description, String(describing: $0), String(reflecting: $0)] }
        await h.network.set(upstreamOnly: true)
        do { try await h.enroll() } catch { seen += [String(describing: error), error.localizedDescription] }
        let createdRead = await h.scripted.created.first?.id
        let created = try XCTUnwrap(createdRead)
        let line = ScriptedDeviceKeys.line(created)
        let keyValue = PublicDeviceKey(id: created, publicKey: line)
        seen += [keyValue.description, String(reflecting: keyValue), "\(keyValue)"]
        let setup = h.setup
        seen.append(String(describing: setup))
        let blob = line.split(separator: " ").last.map(String.init) ?? line
        for text in seen {
            XCTAssertFalse(text.contains(blob), text)
            XCTAssertFalse(text.contains("target-secret"), text)
            XCTAssertFalse(text.contains("hop-secret"), text)
        }
        let sources = Fixtures.repoRoot.appendingPathComponent("native-ios/Packages/ShinPairing/Sources/ShinPairing/Keys")
        for file in try FileManager.default.contentsOfDirectory(atPath: sources.path) {
            let text = try String(contentsOf: sources.appendingPathComponent(file), encoding: .utf8)
            for call in ["print(", "NSLog(", "os_log(", "Logger(", "debugPrint(", "dump("] {
                XCTAssertFalse(text.contains(call), "\(file) uses \(call)")
            }
        }
    }
}
