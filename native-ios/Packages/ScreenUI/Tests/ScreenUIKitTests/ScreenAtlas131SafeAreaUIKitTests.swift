#if canImport(UIKit)
import CoreGraphics
import Foundation
import HostRender
import ShinDesign
import ShinphonyRemoteScreen
import UIKit
import XCTest
@testable import ScreenUI

/// 1.3.1 Atlas audit (`iter-20261221-131/ui-atlas-131-carbon-review.md`) P0-1 and P1-4: the remote picture lives in
/// a stage clipped to the safe area (never behind the status bar, the navigation title or Duo's right system rail),
/// and the floating overlays centre on the safe area, not the view.
@MainActor
final class ScreenAtlas131SafeAreaUIKitTests: XCTestCase {
    private let opaqueGlass = ShinGlassEnvironment(glassAvailable: false, reduceTransparency: false, increaseContrast: false)
    /// Duo folded, one screen: 466 x 678 with the system status rail on the right (`safeAreaInsets.right` ~ 68).
    private static let duoSize = CGSize(width: 466, height: 678)
    private static let duoInsets = UIEdgeInsets(top: 44, left: 0, bottom: 20, right: 68)
    private static let phoneInsets = UIEdgeInsets(top: 103, left: 0, bottom: 34, right: 0)

    private func waitUntil(timeout: TimeInterval = 3.0, _ condition: @escaping @MainActor () -> Bool) async throws {
        let deadline = Date().addingTimeInterval(timeout)
        while !condition() {
            if Date() > deadline {
                XCTFail("Timed out waiting for UIKit condition")
                return
            }
            try await Task.sleep(nanoseconds: 5_000_000)
        }
    }

    private func makeController(
        platform: String? = "Darwin",
        dialer: ScreenSessionController.Dialer? = nil,
        transport: SafeAreaFakeTransport
    ) -> ScreenSessionController {
        ScreenSessionController(
            serverName: "Studio Mac",
            hostPlatform: platform,
            maxScreenSidePixels: 1704,
            autoReconnect: .disabled,
            networkMonitor: ManualScreenNetworkMonitor(),
            dialer: dialer ?? { ScreenDialEndpoint(transport: transport, token: "tok-safe") }
        )
    }

    private func makeLive(
        insets: UIEdgeInsets = duoInsets
    ) async throws -> (SafeAreaFakeTransport, ScreenSessionController, ScreenViewController) {
        let transport = SafeAreaFakeTransport()
        let controller = makeController(transport: transport)
        let vc = ScreenViewController(controller: controller, theme: .appDark, glassEnvironment: opaqueGlass)
        ForcedSafeArea.apply(insets, to: vc)
        controller.connect()
        try await waitUntil { !transport.sent.isEmpty }
        transport.push(.welcome(version: 1, width: 1440, height: 900, codec: .hevc))
        try await waitUntil { controller.state == .connected }
        if let frame = ScreenPixelFrame.makeSyntheticDesktop(width: 1440, height: 900) {
            controller.presentSyntheticFrame(frame, cursor: ScreenCursorState(x: 720, y: 450, isVisible: true))
        }
        return (transport, controller, vc)
    }

    private func find(_ root: UIView, _ identifier: String) -> UIView? {
        if root.accessibilityIdentifier == identifier { return root }
        for child in root.subviews {
            if let found = find(child, identifier) { return found }
        }
        return nil
    }

    private func frame(_ view: UIView, in vc: UIViewController) -> CGRect {
        view.convert(view.bounds, to: vc.view)
    }

    private func assertInsideSafeX(_ rect: CGRect, _ vc: UIViewController, _ what: String,
                                   file: StaticString = #filePath, line: UInt = #line) {
        let safe = vc.view.safeAreaLayoutGuide.layoutFrame
        XCTAssertGreaterThanOrEqual(rect.minX, safe.minX - 0.5, "\(what) \(rect) left of safe \(safe)", file: file, line: line)
        XCTAssertLessThanOrEqual(rect.maxX, safe.maxX + 0.5, "\(what) \(rect) enters the right rail of \(safe)",
                                 file: file, line: line)
    }


    func testP0_1_VideoAndTouchSurfaceLiveInAStageClippedToTheSafeAreaOnDuo() async throws {
        let (_, controller, vc) = try await makeLive()
        HostRender.host(vc, size: Self.duoSize, theme: .dark)
        vc.view.layoutIfNeeded()
        let safe = vc.view.safeAreaLayoutGuide.layoutFrame
        XCTAssertEqual(safe.maxX, Self.duoSize.width - 68, accuracy: 0.5)

        let stage = try XCTUnwrap(vc.videoView.superview)
        XCTAssertFalse(stage === vc.view, "videoView must sit in a stage container, not directly on the view")
        XCTAssertTrue(stage.clipsToBounds, "the stage clips the lifted picture")
        let stageFrame = frame(stage, in: vc)
        XCTAssertEqual(stageFrame.minX, safe.minX, accuracy: 0.5)
        XCTAssertEqual(stageFrame.maxX, safe.maxX, accuracy: 0.5)
        XCTAssertEqual(stageFrame.minY, safe.minY, accuracy: 0.5)
        XCTAssertEqual(stageFrame.maxY, safe.maxY, accuracy: 0.5)

        let video = frame(vc.videoView, in: vc)
        XCTAssertLessThanOrEqual(video.maxX, safe.maxX + 0.5, "videoView \(video) invades the Duo rail")
        XCTAssertGreaterThanOrEqual(video.minY, safe.minY - 0.5, "videoView \(video) under the status bar")
        let touch = try XCTUnwrap(find(vc.view, "screen.touchSurface"), "touch surface")
        XCTAssertTrue(touch.superview === stage, "the touch surface shares the stage so touch → pixel stays exact")
        controller.close()
    }

    func testP0_1_CaretAutoLiftStaysClippedBelowTheSafeAreaTop() async throws {
        let (transport, controller, vc) = try await makeLive(insets: Self.phoneInsets)
        let size = HostRender.Device.iPhone.size
        HostRender.host(vc, size: size, theme: .dark)
        vc.view.layoutIfNeeded()
        let keyboard = CGRect(x: 0, y: size.height - 336, width: size.width, height: 336)
        NotificationCenter.default.post(
            name: UIResponder.keyboardWillShowNotification, object: nil,
            userInfo: [
                UIResponder.keyboardFrameEndUserInfoKey: NSValue(cgRect: keyboard),
                UIResponder.keyboardAnimationDurationUserInfoKey: NSNumber(value: 0.0)
            ])
        try await waitUntil { vc.isKeyboardOverlapActive }
        transport.push(.caret(x: 400, y: 880, width: 2, height: 14, source: 1))
        try await waitUntil { controller.caret != nil }
        vc.view.layoutIfNeeded()

        let safe = vc.view.safeAreaLayoutGuide.layoutFrame
        let caret = try XCTUnwrap(vc.caretRectInView())
        XCTAssertGreaterThanOrEqual(caret.minY, safe.minY, "caret \(caret) lifted under the bars (safe top \(safe.minY))")
        XCTAssertLessThanOrEqual(caret.maxY, keyboard.minY - 24 + 0.5)
        let stage = try XCTUnwrap(vc.videoView.superview)
        XCTAssertFalse(stage === vc.view)
        XCTAssertTrue(stage.clipsToBounds)
        XCTAssertGreaterThanOrEqual(frame(stage, in: vc).minY, safe.minY - 0.5,
                                    "lifted pixels are clipped at the safe area top, never drawn behind the status bar")
        controller.close()
    }


    func testP1_4_HUDAndControlsCentreOnTheSafeAreaOnDuo() async throws {
        let (_, controller, vc) = try await makeLive()
        HostRender.host(vc, size: Self.duoSize, theme: .dark)
        vc.view.layoutIfNeeded()
        let safe = vc.view.safeAreaLayoutGuide.layoutFrame
        for id in ["screen.hud", "screen.controlsStack"] {
            let view = try XCTUnwrap(find(vc.view, id), id)
            XCTAssertFalse(view.isHidden, id)
            let rect = frame(view, in: vc)
            assertInsideSafeX(rect, vc, id)
            XCTAssertEqual(rect.midX, safe.midX, accuracy: 0.5, "\(id) centres on the view, not the safe area")
        }
        controller.close()
    }

    func testP1_4_LockedOverlayCardCentresOnTheSafeAreaOnDuo() async throws {
        let (transport, controller, vc) = try await makeLive()
        transport.push(.desktopState(.locked))
        try await waitUntil { controller.desktopState == .locked }
        HostRender.host(vc, size: Self.duoSize, theme: .dark)
        vc.view.layoutIfNeeded()
        let safe = vc.view.safeAreaLayoutGuide.layoutFrame
        let overlay = try XCTUnwrap(find(vc.view, "screen.desktopOverlay"))
        XCTAssertFalse(overlay.isHidden)
        assertInsideSafeX(frame(overlay, in: vc), vc, "desktopOverlay")
        let card = try XCTUnwrap(overlay.subviews.first)
        let cardFrame = frame(card, in: vc)
        assertInsideSafeX(cardFrame, vc, "locked card")
        XCTAssertEqual(cardFrame.midX, safe.midX, accuracy: 0.5)
        controller.close()
    }

    func testP1_4_ConnectingAndErrorStatesCentreOnTheSafeAreaOnDuo() async throws {
        let transport = SafeAreaFakeTransport()
        let connecting = makeController(dialer: {
            try await Task.sleep(nanoseconds: 3_600_000_000_000)
            throw CancellationError()
        }, transport: transport)
        let vc = ScreenViewController(controller: connecting, theme: .appDark, glassEnvironment: opaqueGlass)
        ForcedSafeArea.apply(Self.duoInsets, to: vc)
        connecting.connect()
        try await waitUntil { if case .connecting = connecting.state { return true } else { return false } }
        HostRender.host(vc, size: Self.duoSize, theme: .dark)
        vc.view.layoutIfNeeded()
        let scroll = try XCTUnwrap(find(vc.view, "screen.connecting"))
        XCTAssertFalse(scroll.isHidden)
        assertInsideSafeX(frame(scroll, in: vc), vc, "connecting container")
        let cancel = try XCTUnwrap(find(vc.view, "screen.connecting.cancel"))
        assertInsideSafeX(frame(cancel, in: vc), vc, "Cancel")
        XCTAssertEqual(frame(cancel, in: vc).midX, vc.view.safeAreaLayoutGuide.layoutFrame.midX, accuracy: 0.5)
        connecting.close()

        let (failTransport, failed, errorVC) = try await makeLive()
        failTransport.push(.bye(reason: .hostStopped, detail: "no-desktop"))
        try await waitUntil { if case .failed = failed.state { return true } else { return false } }
        HostRender.host(errorVC, size: Self.duoSize, theme: .dark)
        errorVC.view.layoutIfNeeded()
        let error = try XCTUnwrap(find(errorVC.view, "screen.error"))
        XCTAssertFalse(error.isHidden)
        assertInsideSafeX(frame(error, in: errorVC), errorVC, "error container")
        let reconnect = try XCTUnwrap(find(errorVC.view, "screen.error.reconnect"))
        assertInsideSafeX(frame(reconnect, in: errorVC), errorVC, "Reconnect")
        failed.close()
    }

    func testP1_4_HUDLabelNeverStartsALineWithAnInterpunct() async throws {
        let (transport, controller, vc) = try await makeLive()
        transport.push(.region(x: 360, y: 225, width: 720, height: 450))
        if let whole = ScreenPixelFrame.makeSyntheticDesktop(width: 1440, height: 900),
           let region = ScreenPixelFrame.makeSyntheticDesktop(width: 720, height: 450) {
            controller.presentSyntheticFrame(region, backdrop: whole, region: CGRect(x: 360, y: 225, width: 720, height: 450))
        }
        try await waitUntil { controller.activeRegion != nil }
        HostRender.host(vc, size: Self.duoSize, theme: .dark)
        vc.view.layoutIfNeeded()
        let label = try XCTUnwrap(find(vc.view, "screen.hud.label") as? UILabel)
        let text = try XCTUnwrap(label.text)
        XCTAssertTrue(text.contains("·"), text)
        XCTAssertFalse(text.contains(" ·"), "a breakable space before · lets \"· Auto\" orphan onto line 2: \(text)")
        XCTAssertTrue(text.contains("\u{00A0}·"), "· is glued to the word before it: \(text)")
        controller.close()
    }
}

private final class SafeAreaFakeTransport: ScreenByteTransport, @unchecked Sendable {
    private let lock = NSLock()
    private var onReceive: (@Sendable (Data) -> Void)?
    private let reader = ScreenHostReader()
    private var decoded: [ScreenHostMessage] = []
    private var closed = false

    var sent: [ScreenHostMessage] { lock.withLock { decoded } }

    func start(
        onReceive: @escaping @Sendable (Data) -> Void,
        onClose: @escaping @Sendable (String?) -> Void
    ) {
        lock.withLock { self.onReceive = onReceive }
    }

    func send(_ data: Data) {
        lock.withLock {
            guard !closed else { return }
            if let messages = try? reader.feed(data) { decoded.append(contentsOf: messages) }
        }
    }

    func close() {
        lock.withLock {
            closed = true
            onReceive = nil
        }
    }

    func push(_ message: ScreenHostMessage) {
        let callback = lock.withLock { closed ? nil : onReceive }
        callback?(message.encoded())
    }
}
#endif
