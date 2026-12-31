import CoreGraphics
import CoreVideo
import Foundation
import ScreenUI
import ShinKit
import ShinKitTesting
import ShinphonyRemoteScreen
import XCTest

/// `#855` ScreenUI performance benchmarks (data-driven, host only).
///
/// These tests quantify the six verified bottlenecks against fixed thresholds so the RED commit records
/// the "before" values and the GREEN commit proves the improvement. They run through the public controller
/// API plus the benchmark seams added for `#855`.
@MainActor
final class ScreenPerformanceBenchmarkTests: XCTestCase {

    // MARK: - P0-3: latest-frame mailbox

    func testLatestFrameMailboxCoalescesBurstAndDropsStaleFrames() async throws {
        let transport = BenchTransport()
        let controller = ScreenSessionController(
            serverName: "Studio Mac",
            networkMonitor: ManualScreenNetworkMonitor(),
            dialer: { ScreenDialEndpoint(transport: transport, token: "tok") }
        )
        controller.connect()
        try await waitUntilMain { !transport.sentChunks.isEmpty }
        transport.pushFromHost(.welcome(version: 1, width: 64, height: 64, codec: .h264))
        try await waitUntilMain { controller.state == .connected }

        // 50 distinct keyframes so the surviving frame is identifiable by its colour (red channel).
        var frames: [(parameterSets: [Data], frameData: Data, red: UInt8)] = []
        for i in 0..<50 {
            let red = UInt8(20 + i * 4)
            let encoded = try makeEncodedH264Keyframe(width: 64, height: 64, argb: UInt32(0xFF000000) | (UInt32(red) << 16))
            frames.append((encoded.parameterSets, encoded.frameData, red))
        }
        transport.pushFromHost(.videoFormat(codec: .h264, parameterSets: frames[0].parameterSets))

        // Queue the whole burst and block main (usleep) until the decode queue has handed every frame to the
        // mailbox. With main blocked no mailbox drain can interleave, so a mailbox can only keep the newest frame.
        for frame in frames {
            transport.pushFromHost(.videoFrame(captureMicros: 1, keyframe: true, data: frame.frameData))
        }
        let decodeDeadline = Date().addingTimeInterval(10)
        while controller.decodedFrameArrivals < frames.count && Date() < decodeDeadline {
            usleep(5_000)
        }
        try await Task.sleep(nanoseconds: 100_000_000)

        let delivered = controller.frameDeliveryCount
        let sampledRed = controller.currentFrame?.pixelARGB(x: 0, y: 0).map { UInt8(($0 >> 16) & 0xFF) }

        // Reference for the newest frame (H.264 is limited-range, so compare against a fresh decode of the same
        // keyframe rather than the source colour) and a control for the oldest frame.
        let beforeLast = controller.decodedFrameArrivals
        transport.pushFromHost(.videoFrame(captureMicros: 1, keyframe: true, data: frames[frames.count - 1].frameData))
        try await waitUntilMain(timeout: 5) { controller.frameDeliveryCount > delivered }
        XCTAssertGreaterThan(controller.decodedFrameArrivals, beforeLast)
        let lastReferenceRed = controller.currentFrame?.pixelARGB(x: 0, y: 0).map { UInt8(($0 >> 16) & 0xFF) }

        print("SCREENUI_MAILBOX delivered=\(delivered) finalRed=\(sampledRed.map(Int.init) ?? -1) "
            + "lastRef=\(lastReferenceRed.map(Int.init) ?? -1) lastSource=\(Int(frames.last?.red ?? 0))")

        XCTAssertLessThanOrEqual(delivered, 2, "a 50-frame burst must coalesce to the latest frame (was \(delivered))")
        XCTAssertNotNil(sampledRed, "the newest frame must be presented")
        if let sampledRed, let lastReferenceRed {
            XCTAssertEqual(Int(sampledRed), Int(lastReferenceRed), accuracy: 6, "the newest frame (50th) must win")
        }
        controller.close()
    }

    // MARK: - P1-1: zero main-thread traffic-counter hops

    func testTrafficCountersUseZeroMainThreadHops() async throws {
        let transport = BenchTransport()
        let controller = ScreenSessionController(
            serverName: "Studio Mac",
            networkMonitor: ManualScreenNetworkMonitor(),
            dialer: { ScreenDialEndpoint(transport: transport, token: "tok") }
        )
        controller.connect()
        try await waitUntilMain { !transport.sentChunks.isEmpty }
        transport.pushFromHost(.welcome(version: 1, width: 640, height: 400, codec: .hevc))
        try await waitUntilMain { controller.state == .connected }

        // 200 x 32 KiB inbound clipboard chunks + 200 outbound pointer messages.
        let payload = String(repeating: "x", count: 32 * 1024)
        for _ in 0..<200 {
            transport.pushFromHost(.hostClipboard(payload))
        }
        for i in 0..<200 {
            controller.sendPointer(x: i % 100, y: 1, buttons: 0)
        }

        try await waitUntilMain(timeout: 5) {
            controller.bytesIn == transport.deliveredByteCount
                && controller.bytesOut == transport.sentByteCount
        }

        let hops = controller.mainThreadTrafficDispatchCount
        print("SCREENUI_TRAFFIC bytesIn=\(controller.bytesIn) bytesOut=\(controller.bytesOut) mainThreadHops=\(hops)")
        XCTAssertEqual(controller.bytesIn, transport.deliveredByteCount, "bytesIn must equal every inbound byte")
        XCTAssertEqual(controller.bytesOut, transport.sentByteCount, "bytesOut must equal every outbound byte")
        XCTAssertEqual(hops, 0, "traffic counters must not bounce through the main queue")
        controller.close()
    }

    // MARK: - P0-2 / real Engine C loopback throughput

    func testRealEngineCLoopbackThroughputBeatsFlutterBaseline() async throws {
        let transport = BenchTransport()
        let hostSource = BenchFrameSource(width: 640, height: 400)
        let hostSink = BenchInputSink()
        let host = ScreenHostSession(
            source: hostSource,
            sink: hostSink,
            authorize: { @Sendable _ in nil },
            rate: ScreenRateController(minBitsPerSecond: 8_000_000, maxBitsPerSecond: 40_000_000,
                                       startBitsPerSecond: 20_000_000, maxFps: 240),
            send: { @Sendable [weak transport] data, done in
                transport?.deliverToClient(data)
                done()
            }
        )
        transport.host = host

        let controller = ScreenSessionController(
            serverName: "Studio Mac",
            networkMonitor: ManualScreenNetworkMonitor(),
            dialer: { ScreenDialEndpoint(transport: transport, token: "tok") }
        )
        controller.connect()
        try await waitUntilMain(timeout: 10) { controller.state == .connected }

        // Prime the encode/decode pipeline so the measurement covers steady-state throughput, not startup.
        // Count arrivals at the decode/mailbox boundary, not UI deliveries (which the mailbox coalesces by design).
        for i in 0..<10 {
            hostSource.push(index: i, captureMicros: UInt64(i) * 16_667)
        }
        try await waitUntilMain(timeout: 15) { controller.decodedFrameArrivals >= 10 }

        let frameCount = 60
        let base = controller.decodedFrameArrivals
        let baseMicros = controller.frameHandlingMicros
        let clock = ContinuousClock()
        let start = clock.now
        for i in 10..<(10 + frameCount) {
            hostSource.push(index: i, captureMicros: UInt64(i) * 16_667)
        }
        try await waitUntilMain(timeout: 30) { controller.decodedFrameArrivals >= base + frameCount }
        let elapsed = clock.now - start
        let elapsedSeconds = Double(elapsed.components.seconds)
            + Double(elapsed.components.attoseconds) / 1e18

        let seen = controller.decodedFrameArrivals - base
        let fps = elapsedSeconds > 0 ? Double(seen) / elapsedSeconds : 0
        let handlingDelta = controller.frameHandlingMicros - baseMicros
        let uiOverheadMsPerFrame = seen > 0 ? Double(handlingDelta) / Double(seen) / 1000.0 : 0
        print("SCREENUI_LOOPBACK frames=\(seen) seconds=\(String(format: "%.3f", elapsedSeconds)) "
            + "fps=\(String(format: "%.1f", fps)) uiOverheadMs=\(String(format: "%.4f", uiOverheadMsPerFrame))")

        XCTAssertGreaterThanOrEqual(seen, frameCount, "all loopback frames must decode")
        XCTAssertTrue(
            fps >= 59.0 || uiOverheadMsPerFrame < 1.0,
            "native ScreenUI must beat the Flutter baseline (fps \(fps)) or keep UI overhead < 1 ms/frame"
        )
        controller.close()
        host.close()
    }

    // MARK: - Helpers

    private func waitUntilMain(timeout: TimeInterval = 3.0, _ predicate: @escaping @MainActor () -> Bool) async throws {
        let deadline = Date().addingTimeInterval(timeout)
        while !predicate() {
            if Date() > deadline {
                XCTFail("Timed out waiting for benchmark condition")
                return
            }
            try await Task.sleep(nanoseconds: 3_000_000)
        }
    }
}

/// Loopback transport wiring a real `ScreenHostSession` to the controller's `ScreenHostClientSession`, with
/// exact byte accounting for `#855` P1-1.
final class BenchTransport: ScreenByteTransport, @unchecked Sendable {
    private let lock = NSLock()
    private var onReceive: (@Sendable (Data) -> Void)?
    private var onClose: (@Sendable (String?) -> Void)?
    private var _sentChunks: [Data] = []
    private var _sentByteCount = 0
    private var _deliveredByteCount = 0
    private var closed = false
    weak var host: ScreenHostSession?

    var sentChunks: [Data] { lock.withLock { _sentChunks } }
    var sentByteCount: Int { lock.withLock { _sentByteCount } }
    var deliveredByteCount: Int { lock.withLock { _deliveredByteCount } }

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
            guard !closed else { return }
            _sentChunks.append(data)
            _sentByteCount += data.count
        }
        host?.receive(data)
    }

    func close() {
        let handler: (@Sendable (String?) -> Void)? = lock.withLock {
            guard !closed else { return nil }
            closed = true
            let h = onClose
            onReceive = nil
            onClose = nil
            return h
        }
        handler?(nil)
    }

    /// Host -> client direction (used by the real `ScreenHostSession`).
    func deliverToClient(_ data: Data) {
        let handler = lock.withLock { closed ? nil : onReceive }
        lock.withLock { _deliveredByteCount += data.count }
        handler?(data)
    }

    func pushFromHost(_ message: ScreenHostMessage) {
        let data = message.encoded()
        let handler = lock.withLock { closed ? nil : onReceive }
        lock.withLock { _deliveredByteCount += data.count }
        handler?(data)
    }
}

/// Minimal `ScreenFrameSource` that paints a moving band so every frame differs.
final class BenchFrameSource: ScreenFrameSource {
    private let width: Int
    private let height: Int
    private var onFrame: ((CVPixelBuffer, UInt64) -> Void)?

    init(width: Int, height: Int) {
        self.width = width
        self.height = height
    }

    func start(maxWidth: Int, maxHeight: Int, onFrame: @escaping (CVPixelBuffer, UInt64) -> Void) throws -> (width: Int, height: Int) {
        self.onFrame = onFrame
        return (width, height)
    }

    func stop() { onFrame = nil }

    func updateRegion(_ unit: CGRect?, width: Int, height: Int) throws {}

    func push(index: Int, captureMicros: UInt64) {
        var buffer: CVPixelBuffer?
        let attrs = [kCVPixelBufferIOSurfacePropertiesKey: [:]] as CFDictionary
        CVPixelBufferCreate(nil, width, height, kCVPixelFormatType_32BGRA, attrs, &buffer)
        guard let buffer else { return }
        CVPixelBufferLockBaseAddress(buffer, [])
        if let base = CVPixelBufferGetBaseAddress(buffer) {
            let stride = CVPixelBufferGetBytesPerRow(buffer)
            let band = index % max(1, height)
            for y in 0..<height {
                let row = base.advanced(by: y * stride).assumingMemoryBound(to: UInt8.self)
                let lit = abs(y - band) < 4
                for x in 0..<width {
                    let o = x * 4
                    row[o] = lit ? 220 : 30
                    row[o + 1] = lit ? 90 : 30
                    row[o + 2] = lit ? 40 : 30
                    row[o + 3] = 255
                }
            }
        }
        CVPixelBufferUnlockBaseAddress(buffer, [])
        onFrame?(buffer, captureMicros)
    }
}

final class BenchInputSink: ScreenInputSink, @unchecked Sendable {
    func pointer(x: Int, y: Int, buttons: Int) {}
    func scroll(x: Int, y: Int, dx: Int, dy: Int) {}
    func key(keysym: UInt32, down: Bool) {}
    func clipboard(_ text: String) {}
    func text(_ text: String) {}
}
