import Foundation
import Metal
import QuartzCore

public struct AcquiredFrame {
    public let texture: MTLTexture
    public let drawable: MTLDrawable?

    public init(texture: MTLTexture, drawable: MTLDrawable?) {
        self.texture = texture
        self.drawable = drawable
    }
}

/// Where a frame is drawn: a `CAMetalLayer` in the app, a texture in tests.
public protocol FrameTarget: AnyObject {
    func acquire() -> AcquiredFrame?
}

/// The frame clock. It ticks only between `resume()` and `pause()`; the loop
/// pauses it whenever nothing is waiting to be drawn.
public protocol FrameDriver: AnyObject {
    var onTick: (() -> Void)? { get set }
    func resume()
    func pause()
}

public final class OffscreenTarget: FrameTarget {
    public let texture: MTLTexture

    public init(device: MTLDevice, width: Int, height: Int) throws {
        let descriptor = MTLTextureDescriptor.texture2DDescriptor(
            pixelFormat: .bgra8Unorm, width: width, height: height, mipmapped: false)
        descriptor.usage = [.renderTarget, .shaderRead]
        descriptor.storageMode = .shared
        guard let texture = device.makeTexture(descriptor: descriptor) else {
            throw TerminalRendererError.metalUnavailable("offscreen target \(width)x\(height)")
        }
        self.texture = texture
    }

    public func acquire() -> AcquiredFrame? {
        AcquiredFrame(texture: texture, drawable: nil)
    }

    public func image() -> RenderedImage {
        OffscreenTarget.read(texture)
    }

    static func read(_ texture: MTLTexture) -> RenderedImage {
        var pixels = [UInt8](repeating: 0, count: texture.width * texture.height * 4)
        pixels.withUnsafeMutableBytes { raw in
            texture.getBytes(
                raw.baseAddress!, bytesPerRow: texture.width * 4,
                from: MTLRegionMake2D(0, 0, texture.width, texture.height), mipmapLevel: 0)
        }
        return RenderedImage(width: texture.width, height: texture.height, bgra: pixels)
    }
}

/// Presents into a `CAMetalLayer`. The view that owns the layer keeps
/// `drawableSize` in step with its bounds and scale.
public final class MetalLayerTarget: FrameTarget {
    public let layer: CAMetalLayer

    public init(device: MTLDevice, layer: CAMetalLayer = CAMetalLayer()) {
        layer.device = device
        layer.pixelFormat = .bgra8Unorm
        layer.framebufferOnly = true
        self.layer = layer
    }

    public func acquire() -> AcquiredFrame? {
        guard let drawable = layer.nextDrawable() else { return nil }
        return AcquiredFrame(texture: drawable.texture, drawable: drawable)
    }
}

/// Shows finished frames. With a presenter the loop commits the commands,
/// waits until they are scheduled and hands the drawable over (render queue)
/// with the frame's placement and stamp instead of presenting it.
public protocol FramePresenter: AnyObject {
    func present(_ drawable: MTLDrawable?, placement: FramePlacement?)
    /// With the capture's stamp (frames trace, NR-16c).
    func present(_ drawable: MTLDrawable?, placement: FramePlacement?, stamp: FrameStamp?)
}

extension FramePresenter {
    public func present(_ drawable: MTLDrawable?, placement: FramePlacement?, stamp: FrameStamp?) {
        present(drawable, placement: placement)
    }
}

/// A timer clock for hosts without a display link (macOS tests, benchmarks).
public final class TimerFrameDriver: FrameDriver {
    public var onTick: (() -> Void)?

    private let timer: DispatchSourceTimer
    private let lock = NSLock()
    private var running = false
    private var ticks = 0

    public var tickCount: Int {
        lock.lock()
        defer { lock.unlock() }
        return ticks
    }

    public init(framesPerSecond: Int = 60) {
        timer = DispatchSource.makeTimerSource(queue: DispatchQueue(label: "net.potafree.shinphony.frame-timer"))
        let interval = DispatchTimeInterval.nanoseconds(1_000_000_000 / max(1, framesPerSecond))
        timer.schedule(deadline: .now() + interval, repeating: interval, leeway: .milliseconds(1))
        timer.setEventHandler { [weak self] in
            guard let self else { return }
            self.lock.lock()
            let live = self.running
            if live { self.ticks += 1 }
            self.lock.unlock()
            if live { self.onTick?() }
        }
    }

    public func resume() {
        lock.lock()
        defer { lock.unlock() }
        guard !running else { return }
        running = true
        timer.resume()
    }

    public func pause() {
        lock.lock()
        defer { lock.unlock() }
        guard running else { return }
        running = false
        timer.suspend()
    }

    deinit {
        timer.setEventHandler {}
        if !running { timer.resume() }
        timer.cancel()
    }
}

#if os(iOS)
/// The display's own clock. The callback arrives on the main run loop and
/// only hands the tick over; the loop encodes on its render queue.
public final class DisplayLinkFrameDriver: NSObject, FrameDriver {
    public var onTick: (() -> Void)?
    private var link: CADisplayLink?

    public override init() {
        super.init()
        let link = CADisplayLink(target: self, selector: #selector(tick))
        link.isPaused = true
        link.add(to: .main, forMode: .common)
        self.link = link
    }

    @objc private func tick() {
        onTick?()
    }

    public func resume() {
        DispatchQueue.main.async { self.link?.isPaused = false }
    }

    public func pause() {
        DispatchQueue.main.async { self.link?.isPaused = true }
    }

    /// The display link retains its target; call this when the view goes away.
    public func invalidate() {
        DispatchQueue.main.async {
            self.link?.invalidate()
            self.link = nil
        }
    }
}
#endif

/// Draws only when a snapshot is waiting. Captures submitted between two
/// frames are merged; building and encoding run on the loop's render queue,
/// never on the caller's thread; with nothing submitted the driver is paused
/// and no frame is committed.
public final class RenderLoop {
    private let renderer: TerminalRenderer
    private let target: FrameTarget
    private let driver: FrameDriver
    private let presenter: FramePresenter?
    private let queue = DispatchQueue(label: "net.potafree.shinphony.render", qos: .userInteractive)
    private let state = NSCondition()
    private var pending: FrameSnapshot?
    private var rendererUpdate: ((TerminalRenderer) -> Void)?
    private var requestedBlink = true
    private var blinkPending = false
    private var queuedWork = 0
    private var lastPlacement: FramePlacement?
    private var driverRunning = false
    private var visible = true
    private var failedAcquires = 0
    private var tickQueued = false
    private var rendering = false
    private var framesInFlight = 0
    private var committed = 0
    private var sawMainThread = false

    public var committedFrames: Int {
        state.lock()
        defer { state.unlock() }
        return committed
    }

    public var encodedOnMainThread: Bool {
        state.lock()
        defer { state.unlock() }
        return sawMainThread
    }

    public init(renderer: TerminalRenderer, target: FrameTarget, driver: FrameDriver,
                presenter: FramePresenter? = nil) {
        self.renderer = renderer
        self.target = target
        self.driver = driver
        self.presenter = presenter
        driver.onTick = { [weak self] in self?.tick() }
    }

    deinit {
        driver.onTick = nil
        driver.pause()
    }

    /// Thread-safe. Hands over a capture and wakes the frame driver.
    public func submit(_ snapshot: FrameSnapshot) {
        state.lock()
        if var waiting = pending {
            waiting.merge(snapshot)
            pending = waiting
        } else {
            pending = snapshot
        }
        wakeLocked()
        state.unlock()
    }

    /// Thread-safe. Changes the renderer on the render queue before the
    /// next `apply` (or on the next tick when nothing is submitted);
    /// updates between two frames coalesce, the last one wins.
    public func updateRenderer(_ body: @escaping (TerminalRenderer) -> Void) {
        state.lock()
        rendererUpdate = body
        wakeLocked()
        state.unlock()
    }

    /// Whether the target is shown (`setVisible`); frames draw only then.
    public var isVisible: Bool {
        state.lock()
        defer { state.unlock() }
        return visible
    }

    /// Thread-safe. Shows or hides the target (view off screen, app in the
    /// background). While hidden nothing is encoded or committed and the
    /// driver is paused; captures keep merging and are drawn once visible.
    public func setVisible(_ isVisible: Bool) {
        state.lock()
        defer { state.unlock() }
        guard isVisible != visible else { return }
        visible = isVisible
        if isVisible {
            failedAcquires = 0
            if hasWorkLocked { wakeLocked() }
        } else if driverRunning {
            driverRunning = false
            driver.pause()
        }
    }

    /// Thread-safe. The target may hand out drawables again (the layer got a
    /// size): retries a frame kept after `acquire()` returned nil.
    public func targetDidChange() {
        state.lock()
        defer { state.unlock() }
        failedAcquires = 0
        if hasWorkLocked { wakeLocked() }
    }

    private var hasWorkLocked: Bool { pending != nil || rendererUpdate != nil || blinkPending }

    /// Starts the driver unless it runs already or the target is hidden.
    private func wakeLocked() {
        guard visible, !driverRunning else { return }
        driverRunning = true
        driver.resume()
    }

    /// Thread-safe. Runs `body` on the render queue between frames, without
    /// drawing; `waitUntilIdle` waits for it. The body runs even when the
    /// loop is released before the queue gets to it, so callers that pair
    /// it with a DispatchGroup stay balanced (RD-1, NI-P1-3).
    public func perform(_ body: @escaping (TerminalRenderer) -> Void) {
        state.lock()
        queuedWork += 1
        state.unlock()
        let renderer = self.renderer
        queue.async { [weak self] in
            body(renderer)
            guard let self else { return }
            self.state.lock()
            self.queuedWork -= 1
            self.state.broadcast()
            self.state.unlock()
        }
    }

    /// Thread-safe. Shows or hides the cursor on the next tick by redrawing
    /// the last frame: no capture, no row rebuilt (NR-22). Asking for the
    /// phase already requested draws nothing.
    public func setCursorBlink(on: Bool) {
        state.lock()
        defer { state.unlock() }
        guard on != requestedBlink else { return }
        requestedBlink = on
        blinkPending = true
        wakeLocked()
    }

    /// Blocks until every submitted capture has been drawn and the GPU is done.
    public func waitUntilIdle(timeout: TimeInterval) -> Bool {
        let deadline = Date().addingTimeInterval(timeout)
        state.lock()
        defer { state.unlock() }
        while pending != nil || rendererUpdate != nil || blinkPending || queuedWork > 0 || rendering || framesInFlight > 0 {
            if !state.wait(until: deadline) { return false }
        }
        return true
    }

    private func tick() {
        state.lock()
        let alreadyQueued = tickQueued
        tickQueued = true
        state.unlock()
        if alreadyQueued { return }
        queue.async { [weak self] in self?.drawPending() }
    }

    private func drawPending() {
        state.lock()
        tickQueued = false
        if let update = rendererUpdate {
            rendererUpdate = nil
            rendering = true
            state.unlock()
            update(renderer)
            state.lock()
            rendering = false
            state.broadcast()
        }
        let blink: Bool? = blinkPending ? requestedBlink : nil
        blinkPending = false
        let snapshot = pending
        guard snapshot != nil || blink != nil else {
            if driverRunning {
                driverRunning = false
                driver.pause()
            }
            state.unlock()
            return
        }
        guard visible else {
            // Hidden or backgrounded: keep the work, draw nothing (RD-1, NI-P0-3).
            pending = snapshot
            if blink != nil { blinkPending = true }
            if driverRunning {
                driverRunning = false
                driver.pause()
            }
            state.unlock()
            return
        }
        pending = nil
        rendering = true
        state.unlock()

        if let blink { renderer.cursorBlinkOn = blink }
        guard let frame = target.acquire(), let commandBuffer = renderer.commandQueue.makeCommandBuffer() else {
            state.lock()
            if var retry = snapshot {
                if let newer = pending { retry.merge(newer) }
                pending = retry
            } else if pending == nil {
                blinkPending = true
            }
            // No drawable (zero-size or detached layer): retry once on the
            // next tick, then stop the driver instead of ticking with no
            // frame; `submit`, `targetDidChange` or `setVisible` wake it.
            failedAcquires += 1
            if failedAcquires >= 2 && driverRunning {
                driverRunning = false
                driver.pause()
            }
            rendering = false
            state.broadcast()
            state.unlock()
            return
        }
        if let snapshot {
            renderer.apply(snapshot)
            if let placement = snapshot.placement { lastPlacement = placement }
        }
        renderer.encode(commandBuffer: commandBuffer, target: frame.texture)
        if presenter == nil, let drawable = frame.drawable { commandBuffer.present(drawable) }
        commandBuffer.addCompletedHandler { [weak self] _ in
            guard let self else { return }
            self.state.lock()
            self.framesInFlight -= 1
            self.state.broadcast()
            self.state.unlock()
        }
        state.lock()
        failedAcquires = 0
        framesInFlight += 1
        committed += 1
        if Thread.isMainThread { sawMainThread = true }
        state.unlock()
        commandBuffer.commit()
        if let presenter {
            commandBuffer.waitUntilScheduled()
            presenter.present(frame.drawable, placement: snapshot?.placement ?? lastPlacement, stamp: snapshot?.stamp)
        }
        state.lock()
        rendering = false
        if pending == nil && !blinkPending && driverRunning {
            driverRunning = false
            driver.pause()
        }
        state.broadcast()
        state.unlock()
    }
}
