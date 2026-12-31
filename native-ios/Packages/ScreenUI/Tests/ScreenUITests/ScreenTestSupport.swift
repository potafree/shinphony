import CoreMedia
import CoreVideo
import Foundation
import ScreenUI
import ShinKitTesting
import ShinphonyRemoteScreen
import VideoToolbox
import XCTest

/// Thread-safe in-memory Engine C byte transport capturing client wire frames and feeding host wire frames.
final class FakeByteTransport: ScreenByteTransport, @unchecked Sendable {
    private let lock = NSLock()
    private var onReceive: (@Sendable (Data) -> Void)?
    private var onClose: (@Sendable (String?) -> Void)?
    private let reader = ScreenHostReader()
    private var sentMessages: [ScreenHostMessage] = []
    private(set) var isClosed = false
    private(set) var closeCallCount = 0

    func start(
        onReceive: @escaping @Sendable (Data) -> Void,
        onClose: @escaping @Sendable (String?) -> Void
    ) {
        lock.lock()
        self.onReceive = onReceive
        self.onClose = onClose
        lock.unlock()
    }

    func send(_ data: Data) {
        lock.lock()
        defer { lock.unlock() }
        guard !isClosed else { return }
        if let decoded = try? reader.feed(data) {
            sentMessages.append(contentsOf: decoded)
        }
    }

    func close() {
        lock.lock()
        isClosed = true
        closeCallCount += 1
        onReceive = nil
        onClose = nil
        lock.unlock()
    }

    var outboundMessages: [ScreenHostMessage] {
        lock.lock()
        defer { lock.unlock() }
        return sentMessages
    }

    func pushFromHost(_ message: ScreenHostMessage) {
        let callback: (@Sendable (Data) -> Void)? = lock.withLock {
            isClosed ? nil : onReceive
        }
        callback?(message.encoded())
    }

    func dropFromHost(reason: String? = nil) {
        let callback: (@Sendable (String?) -> Void)? = lock.withLock {
            guard !isClosed else { return nil }
            isClosed = true
            return onClose
        }
        callback?(reason)
    }
}

enum ScreenTestWaitError: Error {
    case timedOut
}

@MainActor
func waitUntilMain(
    timeout: TimeInterval = 3.0,
    _ predicate: @escaping @MainActor () -> Bool
) async throws {
    let deadline = Date().addingTimeInterval(timeout)
    while !predicate() {
        if Date() > deadline {
            throw ScreenTestWaitError.timedOut
        }
        try await Task.sleep(nanoseconds: 5_000_000)
    }
}

/// Encodes one solid BGRA `CVPixelBuffer` into H.264 parameter sets and Annex-B/AVCC sample payload using VideoToolbox.
func makeEncodedH264Keyframe(width: Int, height: Int, argb: UInt32) throws -> (parameterSets: [Data], frameData: Data) {
    guard let pixelFrame = ScreenPixelFrame.makeSolidBGRA(width: width, height: height, argb: argb) else {
        throw ScreenTestWaitError.timedOut
    }
    var session: VTCompressionSession?
    let status = VTCompressionSessionCreate(
        allocator: nil,
        width: Int32(width),
        height: Int32(height),
        codecType: kCMVideoCodecType_H264,
        encoderSpecification: nil,
        imageBufferAttributes: nil,
        compressedDataAllocator: nil,
        outputCallback: nil,
        refcon: nil,
        compressionSessionOut: &session
    )
    guard status == noErr, let session else {
        throw ScreenTestWaitError.timedOut
    }
    defer { VTCompressionSessionInvalidate(session) }
    VTSessionSetProperty(session, key: kVTCompressionPropertyKey_RealTime, value: kCFBooleanTrue)
    VTSessionSetProperty(session, key: kVTCompressionPropertyKey_AllowFrameReordering, value: kCFBooleanFalse)
    VTCompressionSessionPrepareToEncodeFrames(session)

    let box = EncodedSampleBox()
    let props = [kVTEncodeFrameOptionKey_ForceKeyFrame: true] as CFDictionary
    let pts = CMTime(value: 1, timescale: 60)
    VTCompressionSessionEncodeFrame(
        session,
        imageBuffer: pixelFrame.pixelBuffer,
        presentationTimeStamp: pts,
        duration: .invalid,
        frameProperties: props,
        infoFlagsOut: nil
    ) { encodeStatus, _, sample in
        guard encodeStatus == noErr, let sample else { return }
        box.store(sample: sample)
    }
    VTCompressionSessionCompleteFrames(session, untilPresentationTimeStamp: .invalid)
    guard let result = box.load() else {
        throw ScreenTestWaitError.timedOut
    }
    return result
}

private final class EncodedSampleBox: @unchecked Sendable {
    private let lock = NSLock()
    private var result: ([Data], Data)?

    func store(sample: CMSampleBuffer) {
        guard let block = CMSampleBufferGetDataBuffer(sample),
              let format = CMSampleBufferGetFormatDescription(sample) else { return }
        var totalLength = 0
        var ptr: UnsafeMutablePointer<CChar>?
        guard CMBlockBufferGetDataPointer(
            block,
            atOffset: 0,
            lengthAtOffsetOut: nil,
            totalLengthOut: &totalLength,
            dataPointerOut: &ptr
        ) == noErr, let ptr else { return }
        let frameData = Data(bytes: ptr, count: totalLength)

        var count = 0
        CMVideoFormatDescriptionGetH264ParameterSetAtIndex(
            format,
            parameterSetIndex: 0,
            parameterSetPointerOut: nil,
            parameterSetSizeOut: nil,
            parameterSetCountOut: &count,
            nalUnitHeaderLengthOut: nil
        )
        var sets: [Data] = []
        for idx in 0..<count {
            var p: UnsafePointer<UInt8>?
            var size = 0
            if CMVideoFormatDescriptionGetH264ParameterSetAtIndex(
                format,
                parameterSetIndex: idx,
                parameterSetPointerOut: &p,
                parameterSetSizeOut: &size,
                parameterSetCountOut: nil,
                nalUnitHeaderLengthOut: nil
            ) == noErr, let p {
                sets.append(Data(bytes: p, count: size))
            }
        }
        lock.withLock {
            result = (sets, frameData)
        }
    }

    func load() -> ([Data], Data)? {
        lock.withLock { result }
    }
}

/// Bounded wait for `ManualClock` sleepers: unlike `ManualClock.waitForSleepers`, a missing sleeper fails the
/// test instead of hanging it.
@MainActor
func waitForSleepers(_ clock: ManualClock, _ count: Int, timeout: TimeInterval = 3.0) async throws {
    try await waitUntilMain(timeout: timeout) { clock.sleeperCount >= count }
}

/// Scripted dialer: each dial takes the next step (a transport, or a thrown error) and counts dials.
final class DialScript: @unchecked Sendable {
    enum Step {
        case transport(FakeByteTransport)
        case fail(String)
    }

    struct Refused: LocalizedError {
        let message: String
        var errorDescription: String? { message }
    }

    private let lock = NSLock()
    private var steps: [Step]
    private var dials = 0

    init(_ steps: [Step]) {
        self.steps = steps
    }

    var dialCount: Int { lock.withLock { dials } }

    func next() throws -> ScreenDialEndpoint {
        let step: Step = lock.withLock {
            dials += 1
            return steps.isEmpty ? .fail("no more scripted dials") : steps.removeFirst()
        }
        switch step {
        case let .transport(transport):
            return ScreenDialEndpoint(transport: transport, token: "tok-\(dialCount)")
        case let .fail(message):
            throw Refused(message: message)
        }
    }
}
