import ShinModels
import Foundation
import XCTest
@testable import Sessions

final class RemoteShellPlatformTests: XCTestCase {
    func testNonPosixLoginShellPreservesUnameDarwinAndLinuxPlatform() async {
        for name in ["Darwin", "Linux"] {
            let capabilities = await detect(uname: name, posix: false, windows: false)
            XCTAssertEqual(capabilities.platform, name)
            XCTAssertFalse(capabilities.supportsPosix)
        }
    }


    private struct ProbeFailure: Error {}

    private func detect(
        uname: String = "", unameExit: Int = 0,
        posix: Bool = false, windows: Bool = false, failUname: Bool = false
    ) async -> RemoteShellCapabilities {
        await RemoteShellCapabilities.detect { command in
            if command == "uname -s" {
                if failUname { throw ProbeFailure() }
                return RemotePlatformCommandResult(exitCode: unameExit, stdout: uname)
            }
            if command == RemoteShellCapabilities.posixProbeCommand {
                return RemotePlatformCommandResult(
                    exitCode: posix ? 0 : 1,
                    stdout: posix ? RemoteShellCapabilities.posixMarker : "")
            }
            if command == RemoteShellCapabilities.windowsProbeCommand {
                return RemotePlatformCommandResult(
                    exitCode: windows ? 0 : 1,
                    stdout: windows ? RemoteShellCapabilities.windowsMarker : "")
            }
            throw ProbeFailure()
        }
    }

    func testNativeWindowsWithoutUnameUsesEncodedRunner() async {
        let capabilities = await detect(unameExit: 127, windows: true)
        XCTAssertTrue(capabilities.usesPowerShell)
        XCTAssertFalse(capabilities.supportsPosix)
    }

    func testNativeWindowsWithMINGWUnameUsesEncodedRunner() async {
        let capabilities = await detect(uname: "MINGW64_NT-10.0-26100", windows: true)
        XCTAssertTrue(capabilities.usesPowerShell)
        XCTAssertFalse(capabilities.supportsPosix)
    }

    func testNativeWindowsWithMSYSUnameUsesEncodedRunner() async {
        let capabilities = await detect(uname: "MSYS_NT-10.0-26100", windows: true)
        XCTAssertTrue(capabilities.usesPowerShell)
        XCTAssertFalse(capabilities.supportsPosix)
    }

    func testNativeWindowsWithCYGWINUnameUsesEncodedRunner() async {
        let capabilities = await detect(uname: "CYGWIN_NT-10.0", windows: true)
        XCTAssertTrue(capabilities.usesPowerShell)
        XCTAssertFalse(capabilities.supportsPosix)
    }

    func testGitMSYSPosixShellCanEnumerateLegacyTools() async {
        let capabilities = await detect(uname: "MINGW64_NT-10.0", posix: true, windows: true)
        XCTAssertTrue(capabilities.usesPowerShell)
        XCTAssertTrue(capabilities.supportsPosix)
    }

    func testDarwinWithWindowsInteropUsesPosixRunner() async {
        let capabilities = await detect(uname: "Darwin", posix: true, windows: true)
        XCTAssertFalse(capabilities.usesPowerShell)
        XCTAssertTrue(capabilities.supportsPosix)
    }

    func testLinuxWithWindowsInteropUsesPosixRunner() async {
        let capabilities = await detect(uname: "Linux", posix: true, windows: true)
        XCTAssertFalse(capabilities.usesPowerShell)
        XCTAssertTrue(capabilities.supportsPosix)
    }

    func testUnavailableUnameCannotAbortShellCapabilityProbes() async {
        let capabilities = await detect(posix: true, failUname: true)
        XCTAssertTrue(capabilities.supportsPosix)
        XCTAssertFalse(capabilities.usesPowerShell)
    }

    func testBannersAndFailedProbeOutputCannotEstablishShell() async {
        let capabilities = await RemoteShellCapabilities.detect { command in
            if command == "uname -s" {
                return RemotePlatformCommandResult(exitCode: 0, stdout: "MINGW64_NT")
            }
            if command == RemoteShellCapabilities.posixProbeCommand {
                return RemotePlatformCommandResult(
                    exitCode: 0, stdout: "echo __SHINPHONY_POSIX_SHELL__")
            }
            return RemotePlatformCommandResult(
                exitCode: 1, stdout: RemoteShellCapabilities.windowsMarker)
        }
        XCTAssertFalse(capabilities.supportsPosix)
        XCTAssertFalse(capabilities.usesPowerShell)
    }

    func testFailedWindowsProbePreservesVerifiedPosixFallback() async {
        let capabilities = await RemoteShellCapabilities.detect { command in
            if command == RemoteShellCapabilities.posixProbeCommand {
                return RemotePlatformCommandResult(
                    exitCode: 0, stdout: "banner\r\n__SHINPHONY_POSIX_SHELL__\r\n")
            }
            throw ProbeFailure()
        }
        XCTAssertTrue(capabilities.supportsPosix)
        XCTAssertFalse(capabilities.usesPowerShell)
    }

    func testLegacyFailureCannotHideAvailableHcProvider() async {
        var windowsSeen: Bool?
        let result = await RemoteSessionDiscovery.collect(
            capabilities: RemoteShellCapabilities(usesPowerShell: false, supportsPosix: true),
            loadLegacy: { throw ProbeFailure() },
            loadHc: { windows in
                windowsSeen = windows
                return [RemoteSessionTarget(
                    manager: .hc, name: "t1", hcCoreId: "core", hcCreatedMs: 1, hcPid: 42)]
            })
        XCTAssertEqual(windowsSeen, false)
        XCTAssertEqual(result.sessions.first?.manager, .hc)
        XCTAssertTrue(result.availableManagers.contains(.hc))
    }

    func testUnavailableHcPreservesExistingTmuxResults() async {
        let result = await RemoteSessionDiscovery.collect(
            capabilities: RemoteShellCapabilities(usesPowerShell: false, supportsPosix: true),
            loadLegacy: {
                "__SHINPHONY_REMOTE_TMUX__\n__SHINPHONY_AVAILABLE__\nsafe__SHINPHONY_FIELD__0__SHINPHONY_FIELD__1\n"
            },
            loadHc: { _ in throw ProbeFailure() })
        XCTAssertEqual(result.sessions.first?.manager, .tmux)
    }

    func testProviderExplainingFailureIsShownNotCouldNotBeDetected() async {
        let result = await RemoteSessionDiscovery.collect(
            capabilities: RemoteShellCapabilities(usesPowerShell: false, supportsPosix: true),
            loadLegacy: { "" },
            loadHc: { _ in
                throw RemoteProviderException(failure: hcErrorFailure([
                    "code": -32603,
                    "message": "cannot save terminals: registry writer stopped",
                ]))
            },
            loadRex: { _ in
                throw RemoteProviderException(failure: RemoteProviderFailure(
                    .unavailable, "Rex is not accepting sessions: more sessions are already running."))
            })
        let hcMessage = result.failures[.hc]?.message ?? ""
        XCTAssertTrue(hcMessage.contains("registry writer stopped"))
        XCTAssertTrue(hcMessage.contains("hc server restart"))
        XCTAssertFalse(hcMessage.contains("could not be detected"))
        XCTAssertTrue((result.failures[.rex]?.message ?? "").contains("more sessions"))
    }

    func testHcErrorTextBoundedToOnePrintableLine() {
        let failure = hcErrorFailure(["message": "line1\nline2\u{7}\(String(repeating: "x", count: 400))"])
        XCTAssertFalse(failure.message.contains("\n"))
        XCTAssertLessThan(failure.message.count, 320)
        XCTAssertTrue(hcErrorFailure([:]).message.contains("an internal error"))
    }

    func testProbesThatNeverAnswerDoNotHideTmux() async {
        let capabilities = await RemoteShellCapabilities.detect { _ in throw ProbeFailure() }
        XCTAssertTrue(capabilities.supportsPosix)
        XCTAssertFalse(capabilities.usesPowerShell)
    }

    func testProbeAnsweringNoStillMeansNotPosix() async {
        let capabilities = await detect(uname: "MINGW64_NT", posix: false, windows: false)
        XCTAssertFalse(capabilities.supportsPosix)
    }

    func rexNativeWindowsCalls(_ capabilities: RemoteShellCapabilities) async -> [Bool] {
        var calls: [Bool] = []
        _ = await RemoteSessionDiscovery.collect(
            capabilities: capabilities,
            loadLegacy: { "" },
            loadHc: { _ in [] },
            loadRex: { nativeWindows in
                calls.append(nativeWindows)
                return []
            })
        return calls
    }

    func testLinuxHostWithPwshLoginShellIsNotWindows() async {
        let capabilities = await detect(uname: "Linux", posix: false, windows: false)
        XCTAssertFalse(capabilities.nativeWindows)
        let calls = await rexNativeWindowsCalls(capabilities)
        XCTAssertFalse(calls.contains(true))
    }

    func testMacOSHostWithPwshLoginShellIsNotWindows() async {
        let capabilities = await detect(uname: "Darwin", posix: false, windows: false)
        XCTAssertFalse(capabilities.nativeWindows)
        let calls = await rexNativeWindowsCalls(capabilities)
        XCTAssertFalse(calls.contains(true))
    }

    func testWindowsHostWithGitMSYSUnameIsWindows() async {
        let capabilities = await detect(uname: "MINGW64_NT-10.0-26200", windows: true)
        XCTAssertTrue(capabilities.nativeWindows)
        let calls = await rexNativeWindowsCalls(capabilities)
        XCTAssertEqual(calls, [true])
    }

    func testWSLHostIsLinux() async {
        let capabilities = await detect(uname: "Linux", posix: true, windows: true)
        XCTAssertFalse(capabilities.nativeWindows)
        let calls = await rexNativeWindowsCalls(capabilities)
        XCTAssertEqual(calls, [false])
    }
}
