import Foundation
import ScreenUI
import ShinphonyRemoteScreen
import XCTest

@MainActor
final class ScreenControlsAndLabTests: XCTestCase {
    private func makeConnectedPair() async throws -> (FakeByteTransport, ScreenSessionController) {
        let transport = FakeByteTransport()
        let session = ScreenSessionController(
            serverName: "Studio Mac",
            maxScreenSidePixels: 1704,
            networkMonitor: ManualScreenNetworkMonitor(),
            dialer: { ScreenDialEndpoint(transport: transport, token: "tok-ctrl") }
        )
        session.connect()
        try await waitUntilMain { !transport.outboundMessages.isEmpty }
        transport.pushFromHost(.welcome(version: 1, width: 1440, height: 900, codec: .hevc))
        try await waitUntilMain { session.state == .connected }
        return (transport, session)
    }

    /// 1. Toolbar collapse/expand, key strip toggle, and Touch/Trackpad mode toggle notify observers cleanly.
    func testToolbarCollapseKeyStripAndInputModeTransitions() async throws {
        let (_, session) = try await makeConnectedPair()
        let controls = ScreenControlsController(session: session, initialMode: .trackpad)
        var modeHistory: [ScreenInputMode] = []
        var stateCount = 0
        controls.onInputModeChanged = { modeHistory.append($0) }
        controls.onStateChanged = { stateCount += 1 }

        XCTAssertFalse(controls.isCollapsed)
        XCTAssertFalse(controls.isKeyStripVisible)
        XCTAssertEqual(controls.inputMode, .trackpad)

        controls.toggleCollapsed()
        XCTAssertTrue(controls.isCollapsed)
        controls.setCollapsed(false)
        XCTAssertFalse(controls.isCollapsed)

        controls.toggleKeyStrip()
        XCTAssertTrue(controls.isKeyStripVisible)

        controls.toggleInputMode()
        XCTAssertEqual(controls.inputMode, .directTouch)
        controls.toggleInputMode()
        XCTAssertEqual(controls.inputMode, .trackpad)

        XCTAssertEqual(modeHistory, [.directTouch, .trackpad])
        XCTAssertGreaterThanOrEqual(stateCount, 4)
        session.close()
    }

    /// 2. Special key strip taps emit press+release X11 keysyms for Esc, Tab, and Arrow keys.
    func testSpecialKeyStripEmitsEscTabAndArrowKeyFrames() async throws {
        let (transport, session) = try await makeConnectedPair()
        let controls = ScreenControlsController(session: session)

        controls.tapSpecialKey(.escape)
        controls.tapSpecialKey(.tab)
        controls.tapSpecialKey(.left)
        controls.tapSpecialKey(.up)
        controls.tapSpecialKey(.down)
        controls.tapSpecialKey(.right)

        let sent = transport.outboundMessages
        for keysym in [
            ScreenKeysym.escape,
            ScreenKeysym.tab,
            ScreenKeysym.left,
            ScreenKeysym.up,
            ScreenKeysym.down,
            ScreenKeysym.right
        ] {
            XCTAssertTrue(sent.contains(.key(keysym: keysym, down: true)))
            XCTAssertTrue(sent.contains(.key(keysym: keysym, down: false)))
        }
        session.close()
    }

    /// 3. Sticky modifiers support one-shot, double-tap/long-press lock, and ordered chord wrapping.
    func testStickyModifiersOneShotLockedAndChordWrapping() async throws {
        let (transport, session) = try await makeConnectedPair()
        let controls = ScreenControlsController(session: session)

        controls.tapSpecialKey(.command, nowMicros: 10_000)
        XCTAssertEqual(controls.stickyModifiers.state(of: ScreenKeysym.command), .once)
        controls.tapSpecialKey(.tab, nowMicros: 50_000)
        XCTAssertEqual(
            controls.stickyModifiers.state(of: ScreenKeysym.command),
            .off,
            "one-shot modifier clears after next key chord"
        )

        let expectedChord: [ScreenHostMessage] = [
            .key(keysym: ScreenKeysym.command, down: true),
            .key(keysym: ScreenKeysym.tab, down: true),
            .key(keysym: ScreenKeysym.tab, down: false),
            .key(keysym: ScreenKeysym.command, down: false)
        ]
        let keyMessages = transport.outboundMessages.filter {
            if case .key = $0 { return true }
            return false
        }
        XCTAssertEqual(Array(keyMessages.prefix(4)), expectedChord)

        controls.longPressSpecialKey(.control)
        XCTAssertEqual(controls.stickyModifiers.state(of: ScreenKeysym.control), .locked)
        controls.tapSpecialKey(.up, nowMicros: 200_000)
        XCTAssertEqual(
            controls.stickyModifiers.state(of: ScreenKeysym.control),
            .locked,
            "locked modifier stays active across chords until tapped again"
        )
        controls.tapSpecialKey(.control, nowMicros: 300_000)
        XCTAssertEqual(controls.stickyModifiers.state(of: ScreenKeysym.control), .off)

        session.close()
    }

    /// 4. Quality picker (`Auto`, `Sharp`, `Balanced`, `Data saver`) resolves limits and sends Engine C `.settings`.
    func testQualityPickerChoicesResolveLimitsAndPushWireSettings() async throws {
        let (transport, session) = try await makeConnectedPair()
        let controls = ScreenControlsController(session: session)

        controls.selectQuality(.sharp)
        XCTAssertEqual(controls.qualityChoice, .sharp)
        XCTAssertEqual(session.qualityChoice, .sharp)
        XCTAssertTrue(
            transport.outboundMessages.contains(
                .settings(preset: 1, maxBitsPerSecond: 12_000_000, maxFps: 60, maxWidth: 0, maxHeight: 0)
            )
        )

        controls.selectQuality(.balanced)
        XCTAssertEqual(controls.qualityChoice, .balanced)
        XCTAssertTrue(
            transport.outboundMessages.contains(
                .settings(preset: 1, maxBitsPerSecond: 6_000_000, maxFps: 60, maxWidth: 1920, maxHeight: 1920)
            )
        )

        controls.selectQuality(.dataSaver)
        XCTAssertEqual(controls.qualityChoice, .dataSaver)
        XCTAssertTrue(
            transport.outboundMessages.contains(
                .settings(preset: 2, maxBitsPerSecond: 1_000_000, maxFps: 15, maxWidth: 1280, maxHeight: 1280)
            )
        )

        controls.selectQuality(.auto)
        XCTAssertEqual(controls.qualityChoice, .auto)
        XCTAssertTrue(
            transport.outboundMessages.contains(
                .settings(preset: 0, maxBitsPerSecond: 6_000_000, maxFps: 60, maxWidth: 1704, maxHeight: 1704)
            )
        )

        session.close()
    }

    /// 5. Outbound clipboard sync reads local pasteboard, sends `.clipboard`, and invokes `onClipboardSent`.
    func testOutboundClipboardSyncSendsPasteboardAndFiresCallback() async throws {
        let (transport, session) = try await makeConnectedPair()
        let pasteboard = InMemoryScreenClipboard(initialText: "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5")
        let controls = ScreenControlsController(session: session, clipboard: pasteboard)
        var sentPayloads: [String] = []
        controls.onClipboardSent = { sentPayloads.append($0) }

        let synced = controls.syncClipboardToRemote()
        XCTAssertEqual(synced, "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5")
        XCTAssertEqual(sentPayloads, ["ssh-ed25519 AAAAC3NzaC1lZDI1NTE5"])
        XCTAssertTrue(transport.outboundMessages.contains(.clipboard("ssh-ed25519 AAAAC3NzaC1lZDI1NTE5")))

        pasteboard.currentText = ""
        XCTAssertNil(controls.syncClipboardToRemote())
        session.close()
    }

    /// 6. Inbound remote `.hostClipboard` updates local `ScreenClipboardProviding` and fires `onRemoteClipboardReceived`.
    func testInboundRemoteClipboardUpdatesPasteboardAndFiresCallback() async throws {
        let (transport, session) = try await makeConnectedPair()
        let pasteboard = InMemoryScreenClipboard()
        let controls = ScreenControlsController(session: session, clipboard: pasteboard)
        var received: [String] = []
        controls.onRemoteClipboardReceived = { received.append($0) }

        transport.pushFromHost(.hostClipboard("copied from Mac Studio"))
        try await waitUntilMain { !received.isEmpty }

        XCTAssertEqual(received, ["copied from Mac Studio"])
        XCTAssertEqual(pasteboard.currentText, "copied from Mac Studio")
        XCTAssertEqual(pasteboard.writeHistory, ["copied from Mac Studio"])
        session.close()
    }

    /// 7. Voice send callback hook delivers dictated transcript chunks over Engine C `.text`.
    func testVoiceSendCallbackDeliversTranscriptOverWire() async throws {
        let (transport, session) = try await makeConnectedPair()
        let controls = ScreenControlsController(session: session)
        var voiceInvocations = 0
        controls.onVoiceRequested = { deliver in
            voiceInvocations += 1
            deliver("git status -sb")
        }

        controls.requestVoiceInput()
        XCTAssertEqual(voiceInvocations, 1)
        XCTAssertTrue(transport.outboundMessages.contains(.text("git status -sb")))
        session.close()
    }

    /// 8. `ScreenTextChunker` splits long voice/paste transcripts into <= 200 UTF-16 chunks without splitting emoji.
    func testTextChunkerSplitsAtUTF16LimitWithoutSplittingExtendedGraphemeClusters() {
        let emojiPrefix = String(repeating: "a", count: 199) + "🚀" + String(repeating: "b", count: 25)
        let chunks = ScreenTextChunker.chunk(emojiPrefix, maxUTF16Units: 200)
        XCTAssertEqual(chunks.count, 2)
        guard chunks.count == 2 else { return }
        XCTAssertEqual(chunks[0], String(repeating: "a", count: 199))
        XCTAssertEqual(chunks[1], "🚀" + String(repeating: "b", count: 25))
        for piece in chunks {
            XCTAssertLessThanOrEqual(piece.utf16.count, 200)
        }
        XCTAssertEqual(chunks.joined(), emojiPrefix)
    }

    /// 9. Fit / Zoom reset clears Region HD request and Disconnect closes the active session.
    func testFitResetAndDisconnectActionsDriveSessionAndCallbacks() async throws {
        let (transport, session) = try await makeConnectedPair()
        session.requestRegion(CGRect(x: 100, y: 80, width: 400, height: 300))
        XCTAssertNotNil(session.lastRequestedRegion)

        let controls = ScreenControlsController(session: session)
        var fitResetCalls = 0
        var disconnectCalls = 0
        controls.onZoomResetRequested = { fitResetCalls += 1 }
        controls.onDisconnectRequested = { disconnectCalls += 1 }

        controls.resetZoomToFit()
        XCTAssertEqual(fitResetCalls, 1)
        XCTAssertNil(session.lastRequestedRegion)
        XCTAssertTrue(transport.outboundMessages.contains(.regionRequest(x: 0, y: 0, width: 0, height: 0)))

        controls.disconnect()
        XCTAssertEqual(disconnectCalls, 1)
        XCTAssertEqual(session.state, .closed)
    }

    /// 10. U24 (`remoteScreen.controls.192.0.2.10`) migration fixture decodes & encodes losslessly across layouts.
    func testU24RemoteScreenControlSettingsFixtureAndLegacyLayouts() {
        XCTAssertEqual(
            ScreenControlSettings.storageKey(forServer: "192.0.2.10"),
            "remoteScreen.controls.192.0.2.10"
        )

        let fixture = "trackpad:1.6:stats:auto:auto:auto:-:zoom:small"
        let parsed = ScreenControlSettings.decode(fixture)
        XCTAssertNotNil(parsed)
        XCTAssertEqual(parsed?.inputMode, .trackpad)
        XCTAssertEqual(parsed?.speed ?? 0, 1.6, accuracy: 0.001)
        XCTAssertEqual(parsed?.statsVisible, true)
        XCTAssertEqual(parsed?.preset, .auto)
        XCTAssertEqual(parsed?.resolution, .auto)
        XCTAssertNil(parsed?.maxMbps)
        XCTAssertNil(parsed?.dock)
        XCTAssertEqual(parsed?.zoomLock, false)
        XCTAssertEqual(parsed?.pointerSize, .small)
        XCTAssertEqual(parsed?.encode(), fixture)

        let customDock = ScreenControlSettings(
            inputMode: .directTouch,
            speed: 1.0,
            statsVisible: false,
            preset: .best,
            resolution: .p1080,
            maxMbps: 8,
            dock: ScreenControlDock(edge: .right, along: 0.5),
            zoomLock: true,
            pointerSize: .large
        )
        let roundTripped = ScreenControlSettings.decode(customDock.encode())
        XCTAssertEqual(roundTripped, customDock)

        let legacyTwoField = ScreenControlSettings.decode("direct:1.2")
        XCTAssertEqual(legacyTwoField?.inputMode, .directTouch)
        XCTAssertEqual(legacyTwoField?.speed ?? 0, 1.2, accuracy: 0.001)

        XCTAssertNil(ScreenControlSettings.decode("invalid:0"))
        XCTAssertNil(ScreenControlSettings.decode("badmode:1.0"))
    }
}
