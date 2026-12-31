#if canImport(UIKit)
import CoreGraphics
import Foundation
import HostRender
import ImageIO
import ShinDesign
import ShinphonyRemoteScreen
import UIKit
import XCTest
@testable import ScreenUI

@MainActor
final class ScreenUIKitTests: XCTestCase {
    private let opaqueGlass = ShinGlassEnvironment(glassAvailable: false, reduceTransparency: false, increaseContrast: false)

    private func find(_ root: UIView, _ identifier: String) -> UIView? {
        if root.accessibilityIdentifier == identifier { return root }
        for child in root.subviews {
            if let found = find(child, identifier) { return found }
        }
        return nil
    }

    private func waitUntil(
        timeout: TimeInterval = 3.0,
        _ condition: @escaping @MainActor () -> Bool
    ) async throws {
        let deadline = Date().addingTimeInterval(timeout)
        while !condition() {
            if Date() > deadline {
                XCTFail("Timed out waiting for UIKit condition")
                return
            }
            try await Task.sleep(nanoseconds: 5_000_000)
        }
    }

    func testConnectingLiveFailedAndClosedStatesAnd44PointHitTargets() async throws {
        let transport1 = UIKitFakeTransport()
        let transport2 = UIKitFakeTransport()
        let queue = UIKitTransportQueue([transport1, transport2])

        let controller = ScreenSessionController(
            serverName: "Studio Mac",
            networkMonitor: ManualScreenNetworkMonitor(),
            dialer: {
                ScreenDialEndpoint(transport: queue.next(), token: "tok")
            }
        )
        let vc = ScreenViewController(controller: controller, theme: .appDark, glassEnvironment: opaqueGlass)
        controller.connect()
        try await waitUntil { !transport1.sent.isEmpty }
        HostRender.host(vc, size: HostRender.Device.iPhone.size, theme: .dark)

        let connectingView = try XCTUnwrap(find(vc.view, "screen.connecting"))
        XCTAssertFalse(connectingView.isHidden)
        let cancelBtn = try XCTUnwrap(find(vc.view, "screen.connecting.cancel"))
        XCTAssertGreaterThanOrEqual(cancelBtn.bounds.width, 44)
        XCTAssertGreaterThanOrEqual(cancelBtn.bounds.height, 44)

        transport1.push(.welcome(version: 1, width: 1280, height: 800, codec: .hevc))
        try await waitUntil { controller.state == .connected }
        let frame = try XCTUnwrap(ScreenPixelFrame.makeSyntheticDesktop(width: 1280, height: 800))
        controller.presentSyntheticFrame(
            frame,
            cursor: ScreenCursorState(x: 640, y: 400, isVisible: true)
        )
        HostRender.host(vc, size: HostRender.Device.iPhone.size, theme: .dark)

        XCTAssertTrue(connectingView.isHidden)
        XCTAssertEqual(find(vc.view, "screen.video")?.isHidden, false)
        XCTAssertEqual(find(vc.view, "screen.hud")?.isHidden, false)
        XCTAssertEqual(find(vc.view, "screen.error")?.isHidden, true)

        transport1.push(.bye(reason: .hostStopped, detail: ""))
        try await waitUntil {
            if case .failed = controller.state { return true }
            return false
        }
        HostRender.host(vc, size: HostRender.Device.iPhone.size, theme: .dark)

        let errorCard = try XCTUnwrap(find(vc.view, "screen.error"))
        XCTAssertFalse(errorCard.isHidden)
        let reconnectBtn = try XCTUnwrap(find(vc.view, "screen.error.reconnect") as? ShinButtonBase)
        XCTAssertGreaterThanOrEqual(reconnectBtn.bounds.width, 44)
        XCTAssertGreaterThanOrEqual(reconnectBtn.bounds.height, 44)

        reconnectBtn.tapForTesting()
        try await waitUntil { !transport2.sent.isEmpty }
        transport2.push(.welcome(version: 1, width: 1280, height: 800, codec: .hevc))
        try await waitUntil { controller.state == .connected }

        controller.close()
        HostRender.host(vc, size: HostRender.Device.iPhone.size, theme: .dark)
        let connectBtn = try XCTUnwrap(find(vc.view, "screen.closed.connect"))
        XCTAssertFalse(try XCTUnwrap(find(vc.view, "screen.closed")).isHidden)
        XCTAssertGreaterThanOrEqual(connectBtn.bounds.width, 44)
        XCTAssertGreaterThanOrEqual(connectBtn.bounds.height, 44)
    }

    func testScreenVideoViewPresentsCVPixelBufferAndCompositesBackdropWithCursorOverlay() async throws {
        let transport = UIKitFakeTransport()
        let controller = ScreenSessionController(
            serverName: "Studio Mac",
            networkMonitor: ManualScreenNetworkMonitor(),
            dialer: { ScreenDialEndpoint(transport: transport, token: "tok") }
        )
        let vc = ScreenViewController(controller: controller, theme: .appDark, glassEnvironment: opaqueGlass)
        controller.connect()
        try await waitUntil { !transport.sent.isEmpty }
        transport.push(.welcome(version: 1, width: 800, height: 500, codec: .hevc))
        try await waitUntil { controller.state == .connected }

        let backdrop = try XCTUnwrap(ScreenPixelFrame.makeSolidBGRA(width: 800, height: 500, argb: 0xFF1A46B8))
        let regionFrame = try XCTUnwrap(ScreenPixelFrame.makeSolidBGRA(width: 400, height: 250, argb: 0xFFE2582A))
        let region = CGRect(x: 200, y: 125, width: 400, height: 250)
        let cursor = ScreenCursorState(x: 400, y: 250, isVisible: true)
        controller.presentSyntheticFrame(regionFrame, backdrop: backdrop, region: region, cursor: cursor)

        let png = try HostRender.png(of: vc, size: CGSize(width: 400, height: 500), theme: .dark)
        let cgImage = try decodePNG(png)

        let backdropSample = try samplePNGPixel(cgImage, pointX: 40, pointY: 160, scale: 2)
        XCTAssertEqual(Int(backdropSample.r), 0x1A, accuracy: 10, "HostRender PNG includes Metal-rendered backdrop")
        XCTAssertEqual(Int(backdropSample.b), 0xB8, accuracy: 10)

        let regionSample = try samplePNGPixel(cgImage, pointX: 180, pointY: 240, scale: 2)
        XCTAssertEqual(Int(regionSample.r), 0xE2, accuracy: 10, "HostRender PNG includes Metal-rendered zoomed region")
        XCTAssertEqual(Int(regionSample.g), 0x58, accuracy: 10)
        XCTAssertEqual(Int(regionSample.b), 0x2A, accuracy: 10)

        XCTAssertFalse(vc.videoView.cursorOverlayView.isHidden)
        let mappedPixel = vc.videoView.viewPointToFramePixel(CGPoint(x: 200, y: 250))
        XCTAssertEqual(mappedPixel?.x, 400)
        XCTAssertEqual(mappedPixel?.y, 250)

        controller.close()
    }

    func testDesktopLockedOverlayAndInputBlockedBannerReflectSessionState() async throws {
        let transport = UIKitFakeTransport()
        let controller = ScreenSessionController(
            serverName: "Studio Mac",
            hostPlatform: "Darwin",
            networkMonitor: ManualScreenNetworkMonitor(),
            dialer: { ScreenDialEndpoint(transport: transport, token: "tok") }
        )
        let vc = ScreenViewController(controller: controller, theme: .appDark, glassEnvironment: opaqueGlass)
        controller.connect()
        try await waitUntil { !transport.sent.isEmpty }
        transport.push(.welcome(version: 1, width: 1280, height: 800, codec: .hevc))
        try await waitUntil { controller.state == .connected }

        let frame = try XCTUnwrap(ScreenPixelFrame.makeSyntheticDesktop(width: 1280, height: 800))
        controller.presentSyntheticFrame(frame)
        transport.push(.inputBlocked(true))
        try await waitUntil { controller.isInputBlocked }
        HostRender.host(vc, size: HostRender.Device.iPhone.size, theme: .dark)
        XCTAssertEqual(find(vc.view, "screen.inputBlockedBanner")?.isHidden, false)

        transport.push(.desktopState(.locked))
        try await waitUntil { controller.desktopState == .locked }
        HostRender.host(vc, size: HostRender.Device.iPhone.size, theme: .dark)
        XCTAssertEqual(find(vc.view, "screen.desktopOverlay")?.isHidden, false)

        transport.push(.desktopState(.active))
        transport.push(.inputBlocked(false))
        try await waitUntil { controller.desktopState == .active && !controller.isInputBlocked }
        HostRender.host(vc, size: HostRender.Device.iPhone.size, theme: .dark)
        XCTAssertEqual(find(vc.view, "screen.desktopOverlay")?.isHidden, true)
        XCTAssertEqual(find(vc.view, "screen.inputBlockedBanner")?.isHidden, true)

        controller.close()
    }

    func testDynamicTypeAX3AndThemeSwitchDoNotClipOrTruncate() async throws {
        let transport = UIKitFakeTransport()
        let controller = ScreenSessionController(
            serverName: "Studio MacBook Pro",
            networkMonitor: ManualScreenNetworkMonitor(),
            dialer: { ScreenDialEndpoint(transport: transport, token: "tok") }
        )
        let vc = ScreenViewController(controller: controller, theme: .appDark, glassEnvironment: opaqueGlass)
        controller.connect()
        try await waitUntil { !transport.sent.isEmpty }
        transport.push(.bye(reason: .permissionMissing, detail: "screen capture did not start"))
        try await waitUntil {
            if case .failed = controller.state { return true }
            return false
        }

        HostRender.host(
            vc,
            size: CGSize(width: 320, height: 568),
            theme: .dark,
            contentSizeCategory: .accessibilityExtraLarge
        )
        let messageLabel = try XCTUnwrap(find(vc.view, "screen.error.message") as? UILabel)
        XCTAssertGreaterThan(messageLabel.bounds.width, 0)
        let neededHeight = messageLabel.sizeThatFits(
            CGSize(width: messageLabel.bounds.width, height: .greatestFiniteMagnitude)
        ).height
        XCTAssertGreaterThanOrEqual(messageLabel.bounds.height + 1.0, neededHeight)

        vc.apply(theme: .appLight)
        HostRender.host(
            vc,
            size: HostRender.Device.iPhone.size,
            theme: .light,
            contentSizeCategory: .accessibilityExtraLarge
        )
        XCTAssertEqual(vc.theme, .appLight)
        XCTAssertEqual(vc.view.backgroundColor, ShinTheme.appLight.canvas.uiColor)

        controller.close()
    }

    func testScreenViewControllerAndSessionControllerDeallocateWithZeroLeaks() async throws {
        weak var weakVC: ScreenViewController?
        weak var weakController: ScreenSessionController?

        do {
            let transport = UIKitFakeTransport()
            let controller = ScreenSessionController(
                serverName: "Studio Mac",
                networkMonitor: ManualScreenNetworkMonitor(),
                dialer: { ScreenDialEndpoint(transport: transport, token: "tok") }
            )
            let vc = ScreenViewController(controller: controller, theme: .appDark, glassEnvironment: opaqueGlass)
            controller.connect()
            try await waitUntil { !transport.sent.isEmpty }
            transport.push(.welcome(version: 1, width: 1280, height: 800, codec: .hevc))
            try await waitUntil { controller.state == .connected }
            if let frame = ScreenPixelFrame.makeSyntheticDesktop(width: 640, height: 400) {
                controller.presentSyntheticFrame(frame, cursor: ScreenCursorState(x: 200, y: 150, isVisible: true))
            }
            HostRender.host(vc, size: HostRender.Device.iPhone.size, theme: .dark)
            weakVC = vc
            weakController = controller
            XCTAssertNotNil(weakVC)
            XCTAssertNotNil(weakController)
            controller.close()
        }

        try await waitUntil { weakVC == nil && weakController == nil }
        XCTAssertNil(weakVC, "ScreenViewController leaked after release")
        XCTAssertNil(weakController, "ScreenSessionController leaked after release")
    }

    func testHostRendersEightScenesAcrossDarkAndLightThemes() async throws {
        let themes: [(String, ShinTheme, HostRender.Theme)] = [
            ("dark", .appDark, .dark),
            ("light", .appLight, .light)
        ]
        var written = 0

        for (themeName, shinTheme, hostTheme) in themes {
            /// 1. Connecting state
            let connectingTransport = UIKitFakeTransport()
            let connectingController = ScreenSessionController(
                serverName: "Studio Mac",
                networkMonitor: ManualScreenNetworkMonitor(),
                dialer: { ScreenDialEndpoint(transport: connectingTransport, token: "tok") }
            )
            connectingController.connect()
            try await waitUntil { !connectingTransport.sent.isEmpty }
            let connectingVC = ScreenViewController(
                controller: connectingController,
                theme: shinTheme,
                glassEnvironment: opaqueGlass
            )
            let connectingPNG = try HostRender.png(
                of: connectingVC,
                size: HostRender.Device.iPhone.size,
                theme: hostTheme
            )
            XCTAssertGreaterThan(connectingPNG.count, 3_000, "connecting-\(themeName)")
            try exportRender(connectingPNG, name: "nr87-screen-connecting-\(themeName)")
            written += 1
            connectingController.close()

            /// 2. Live synthetic CVPixelBuffer frame state
            let liveTransport = UIKitFakeTransport()
            let liveController = ScreenSessionController(
                serverName: "Studio Mac",
                networkMonitor: ManualScreenNetworkMonitor(),
                dialer: { ScreenDialEndpoint(transport: liveTransport, token: "tok") }
            )
            liveController.connect()
            try await waitUntil { !liveTransport.sent.isEmpty }
            liveTransport.push(.welcome(version: 1, width: 1440, height: 900, codec: .hevc))
            try await waitUntil { liveController.state == .connected }
            let desktopFrame = try XCTUnwrap(
                ScreenPixelFrame.makeSyntheticDesktop(width: 1440, height: 900, zoomedDetail: false)
            )
            liveController.presentSyntheticFrame(
                desktopFrame,
                cursor: ScreenCursorState(x: 780, y: 460, isVisible: true)
            )
            let liveVC = ScreenViewController(
                controller: liveController,
                theme: shinTheme,
                glassEnvironment: opaqueGlass
            )
            let livePNG = try HostRender.png(
                of: liveVC,
                size: HostRender.Device.iPhone.size,
                theme: hostTheme
            )
            XCTAssertGreaterThan(livePNG.count, 5_000, "live-\(themeName)")
            try exportRender(livePNG, name: "nr87-screen-live-\(themeName)")
            written += 1
            liveController.close()

            /// 3. Zoomed region + backdrop CVPixelBuffer compositing state
            let zoomTransport = UIKitFakeTransport()
            let zoomNetwork = ManualScreenNetworkMonitor(
                initialPath: ScreenNetworkPath(isExpensive: true, isConstrained: false, isSatisfied: true)
            )
            let zoomController = ScreenSessionController(
                serverName: "Studio Mac",
                networkMonitor: zoomNetwork,
                dialer: { ScreenDialEndpoint(transport: zoomTransport, token: "tok") }
            )
            zoomController.connect()
            try await waitUntil { !zoomTransport.sent.isEmpty }
            zoomTransport.push(.welcome(version: 1, width: 1440, height: 900, codec: .hevc))
            try await waitUntil { zoomController.state == .connected }
            let sharpRegionFrame = try XCTUnwrap(
                ScreenPixelFrame.makeSyntheticDesktop(width: 720, height: 450, zoomedDetail: true)
            )
            zoomController.presentSyntheticFrame(
                sharpRegionFrame,
                backdrop: desktopFrame,
                region: CGRect(x: 360, y: 225, width: 720, height: 450),
                cursor: ScreenCursorState(x: 700, y: 440, isVisible: true)
            )
            let zoomVC = ScreenViewController(
                controller: zoomController,
                theme: shinTheme,
                glassEnvironment: opaqueGlass
            )
            HostRender.host(zoomVC, size: HostRender.Device.iPhone.size, theme: hostTheme)
            zoomVC.videoView.setZoom(
                2.0,
                anchor: CGPoint(x: 720, y: 450),
                at: CGPoint(x: HostRender.Device.iPhone.size.width / 2, y: HostRender.Device.iPhone.size.height / 2)
            )
            let zoomPNG = try HostRender.png(
                of: zoomVC,
                size: HostRender.Device.iPhone.size,
                theme: hostTheme
            )
            XCTAssertGreaterThan(zoomPNG.count, 5_000, "zoom-region-\(themeName)")
            try exportRender(zoomPNG, name: "nr87-screen-region-\(themeName)")
            written += 1
            zoomController.close()

            /// 4. Error / Reconnect state
            let failedTransport = UIKitFakeTransport()
            let failedController = ScreenSessionController(
                serverName: "Studio Mac",
                networkMonitor: ManualScreenNetworkMonitor(),
                dialer: { ScreenDialEndpoint(transport: failedTransport, token: "tok") }
            )
            failedController.connect()
            try await waitUntil { !failedTransport.sent.isEmpty }
            failedTransport.push(.bye(reason: .permissionMissing, detail: "screen capture did not start"))
            try await waitUntil {
                if case .failed = failedController.state { return true }
                return false
            }
            let failedVC = ScreenViewController(
                controller: failedController,
                theme: shinTheme,
                glassEnvironment: opaqueGlass
            )
            let failedPNG = try HostRender.png(
                of: failedVC,
                size: HostRender.Device.iPhone.size,
                theme: hostTheme
            )
            XCTAssertGreaterThan(failedPNG.count, 3_000, "error-reconnect-\(themeName)")
            try exportRender(failedPNG, name: "nr87-screen-error-\(themeName)")
            written += 1
            failedController.close()
        }

        if HostRender.outputDirectory != nil {
            XCTAssertEqual(written, 8)
        }
    }

    private func exportRender(_ data: Data, name: String) throws {
        guard let directory = HostRender.outputDirectory else { return }
        try HostRender.write(data, name: name, to: directory)
    }

    private func decodePNG(_ data: Data) throws -> CGImage {
        guard let src = CGImageSourceCreateWithData(data as CFData, nil),
              let cg = CGImageSourceCreateImageAtIndex(src, 0, nil) else {
            throw HostRender.RenderError.encodingFailed
        }
        return cg
    }

    private func samplePNGPixel(_ image: CGImage, pointX: Int, pointY: Int, scale: Int) throws -> (r: UInt8, g: UInt8, b: UInt8) {
        let px = pointX * scale
        let py = pointY * scale
        var rgba: [UInt8] = [0, 0, 0, 0]
        guard let space = CGColorSpace(name: CGColorSpace.sRGB),
              let ctx = CGContext(
                  data: &rgba,
                  width: 1,
                  height: 1,
                  bitsPerComponent: 8,
                  bytesPerRow: 4,
                  space: space,
                  bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
              ) else {
            throw HostRender.RenderError.encodingFailed
        }
        ctx.draw(
            image,
            in: CGRect(
                x: -CGFloat(px),
                y: -CGFloat(image.height - 1 - py),
                width: CGFloat(image.width),
                height: CGFloat(image.height)
            )
        )
        return (rgba[0], rgba[1], rgba[2])
    }
}

private final class UIKitFakeTransport: ScreenByteTransport, @unchecked Sendable {
    private let lock = NSLock()
    private var onReceive: (@Sendable (Data) -> Void)?
    private var onClose: (@Sendable (String?) -> Void)?
    private var bytes: [Data] = []
    private var closed = false

    var sent: [Data] { lock.withLock { bytes } }

    func start(
        onReceive: @escaping @Sendable (Data) -> Void,
        onClose: @escaping @Sendable (String?) -> Void
    ) {
        lock.withLock {
            self.onReceive = onReceive
            self.onClose = onClose
        }
    }

    func send(_ data: Data) {
        lock.withLock {
            if !closed { bytes.append(data) }
        }
    }

    func close() {
        lock.withLock {
            closed = true
            onReceive = nil
            onClose = nil
        }
    }

    func push(_ message: ScreenHostMessage) {
        let cb = lock.withLock { closed ? nil : onReceive }
        cb?(message.encoded())
    }
}

private final class UIKitTransportQueue: @unchecked Sendable {
    private let lock = NSLock()
    private var items: [UIKitFakeTransport]

    init(_ items: [UIKitFakeTransport]) {
        self.items = items
    }

    func next() -> UIKitFakeTransport {
        lock.withLock { items.removeFirst() }
    }
}
#endif
