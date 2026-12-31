#if canImport(UIKit)
import CoreGraphics
import Metal
import QuartzCore
import ShinDesign
import ShinKit
import ShinL10n
import ShinModels
import UIKit

/// Cursor overlay drawn above `ScreenVideoView` (default vector trackpad arrow or host PNG cursor shape).
@MainActor
public final class ScreenCursorOverlayView: UIView {
    public private(set) var cursorState = ScreenCursorState()
    public var pointerScale: CGFloat = 1.0
    private var cachedShapeData: Data?
    private var cachedShapeImage: UIImage?

    /// Benchmark seam (`#855` P1-2): number of vector/PNG cursor redraws. Position-only moves must not draw.
    public private(set) var drawCount = 0

    public func resetBenchmarkCounters() {
        drawCount = 0
    }

    public init() {
        super.init(frame: .zero)
        isUserInteractionEnabled = false
        backgroundColor = .clear
        isOpaque = false
        accessibilityIdentifier = "screen.cursor"
        isHidden = true
    }

    required init?(coder: NSCoder) { fatalError() }

    public func apply(cursor: ScreenCursorState, in viewport: ScreenViewport, force: Bool = false) {
        let previousShapeData = cursorState.shape?.pngData
        cursorState = cursor
        let shapeChanged = previousShapeData != cursor.shape?.pngData
        if let shape = cursor.shape {
            if cachedShapeData != shape.pngData {
                cachedShapeData = shape.pngData
                cachedShapeImage = UIImage(data: shape.pngData)
            }
        } else if cachedShapeData != nil {
            cachedShapeData = nil
            cachedShapeImage = nil
        }
        guard cursor.isVisible, viewport.frameSize.width > 0, viewport.frameSize.height > 0 else {
            isHidden = true
            return
        }
        let wasHidden = isHidden
        let updated = viewport.cursorFrameInView(cursor: cursor, pointerScale: pointerScale)
        isHidden = false
        if force || wasHidden || shapeChanged || updated.size != frame.size {
            frame = updated
            setNeedsDisplay()
        } else if updated.origin != frame.origin {
            // Position-only move: shift the layer, never redraw the vector/PNG shape.
            frame.origin = updated.origin
        }
    }

    override public func draw(_ rect: CGRect) {
        drawCount += 1
        guard cursorState.isVisible, bounds.width > 1, bounds.height > 1 else { return }
        if let image = cachedShapeImage {
            image.draw(in: bounds)
            return
        }
        guard let ctx = UIGraphicsGetCurrentContext() else { return }
        let w = bounds.width
        let h = bounds.height
        let arrow = UIBezierPath()
        arrow.move(to: .zero)
        arrow.addLine(to: CGPoint(x: 0, y: h * 0.82))
        arrow.addLine(to: CGPoint(x: w * 0.30, y: h * 0.62))
        arrow.addLine(to: CGPoint(x: w * 0.50, y: h * 0.96))
        arrow.addLine(to: CGPoint(x: w * 0.68, y: h * 0.88))
        arrow.addLine(to: CGPoint(x: w * 0.48, y: h * 0.56))
        arrow.addLine(to: CGPoint(x: w * 0.95, y: h * 0.56))
        arrow.close()
        arrow.lineJoinStyle = .round
        arrow.lineWidth = 1.2

        ctx.saveGState()
        ctx.setShadow(
            offset: CGSize(width: 0, height: 1),
            blur: 2.0,
            color: ShinColor.black.withAlpha(0.45).uiColor.cgColor
        )
        ShinColor.white.uiColor.setFill()
        arrow.fill()
        ctx.restoreGState()

        ShinColor.black.uiColor.setStroke()
        arrow.stroke()
    }
}

/// Custom `CALayer` that populates `ScreenVideoView`'s `offscreenSnapshotLayer` via `ScreenMetalRenderer` during
/// offscreen `CALayer.render(in:)` snapshots (`HostRender.png`), while `CAMetalLayer` handles live GPU presentation.
final class ScreenVideoContainerLayer: CALayer {
    weak var ownerView: ScreenVideoView?

    override func render(in ctx: CGContext) {
        if let ownerView {
            MainActor.assumeIsolated {
                ownerView.prepareOffscreenMetalLayerForRender()
            }
            defer {
                MainActor.assumeIsolated {
                    ownerView.cleanUpOffscreenMetalLayerAfterRender()
                }
            }
            super.render(in: ctx)
            return
        }
        super.render(in: ctx)
    }
}

/// `CADisplayLink` target indirection (`#855` Round 2 P1-1): a display link strongly retains its target, so the
/// link owns this tiny proxy (which holds the view weakly) instead of the view itself. The view can therefore
/// never leak through the link; a tick with no owner invalidates the link immediately.
@MainActor
private final class ScreenDisplayLinkProxy: NSObject {
    weak var owner: ScreenVideoView?

    @objc func tick(_ link: CADisplayLink) {
        guard let owner else {
            link.invalidate()
            return
        }
        owner.handleDisplayTick()
    }
}

/// Internal `CAMetalLayer` host view for zero-copy live GPU drawable presentation.
private final class ScreenMetalLayerHostView: UIView {
    override class var layerClass: AnyClass { CAMetalLayer.self }
    var metalLayer: CAMetalLayer { layer as! CAMetalLayer }
}

/// 6pt circular status indicator dot that updates its corner radius whenever laid out.
private final class ScreenStatusDotView: UIView {
    override func layoutSubviews() {
        super.layoutSubviews()
        layer.cornerRadius = min(CGFloat(ShinRadius.pill), min(bounds.width, bounds.height) / 2.0)
    }
}

/// Transparent multi-touch surface forwarding finger events above `ScreenVideoView` into `ScreenViewController`.
@MainActor
private final class ScreenTouchSurfaceView: UIView {
    var onTouchDown: ((Int, CGPoint, Int64) -> Void)?
    var onTouchMove: ((Int, CGPoint, Int64) -> Void)?
    var onTouchUp: ((Int, CGPoint, Int64) -> Void)?
    var onTouchCancel: ((Int, Int64) -> Void)?

    override init(frame: CGRect) {
        super.init(frame: frame)
        isMultipleTouchEnabled = true
        backgroundColor = .clear
        accessibilityIdentifier = "screen.touchSurface"
    }

    required init?(coder: NSCoder) { fatalError() }

    private func touchID(for touch: UITouch) -> Int {
        Int(bitPattern: ObjectIdentifier(touch))
    }

    private func micros(for touch: UITouch) -> Int64 {
        Int64(touch.timestamp * 1_000_000.0)
    }

    override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent?) {
        for touch in touches {
            onTouchDown?(touchID(for: touch), touch.location(in: self), micros(for: touch))
        }
    }

    override func touchesMoved(_ touches: Set<UITouch>, with event: UIEvent?) {
        for touch in touches {
            onTouchMove?(touchID(for: touch), touch.location(in: self), micros(for: touch))
        }
    }

    override func touchesEnded(_ touches: Set<UITouch>, with event: UIEvent?) {
        for touch in touches {
            onTouchUp?(touchID(for: touch), touch.location(in: self), micros(for: touch))
        }
    }

    override func touchesCancelled(_ touches: Set<UITouch>, with event: UIEvent?) {
        for touch in touches {
            onTouchCancel?(touchID(for: touch), micros(for: touch))
        }
    }
}

/// Dedicated serial Metal render queue for `ScreenVideoView` (`#855` P0-2). A lock-protected dirty mailbox holds
/// the newest frame/viewport snapshot; `renderIfDirty()` coalesces repeated marks so at most one pass is in
/// flight and `nextDrawable()` is only ever called off the main thread.
final class ScreenVideoRenderLoop: @unchecked Sendable {
    struct Snapshot {
        var frame: ScreenPixelFrame?
        var backdrop: ScreenPixelFrame?
        var region: CGRect?
        var viewSize: CGSize
        var scale: CGFloat
        var clearColor: ShinColor
        var viewport: ScreenViewport
        var isWindowed: Bool
    }

    let renderer: ScreenMetalRenderer
    private nonisolated(unsafe) var layer: CAMetalLayer?
    private let queue = DispatchQueue(label: "shinphony.screenui.metal", qos: .userInteractive)
    private let lock = NSLock()
    private var snapshot: Snapshot?
    private var dirty = false
    private var inFlight = false
    private var _mainThreadDrawableRequests = 0
    private var _renderQueueIsMainThread = true
    private var _presentedRenderCount = 0

    init(renderer: ScreenMetalRenderer, layer: CAMetalLayer?) {
        self.renderer = renderer
        self.layer = layer
    }

    /// Called once on the main thread after the host layer exists; the layer is only read on the render queue.
    func attach(layer: CAMetalLayer?) {
        self.layer = layer
    }

    var mainThreadDrawableRequests: Int { lock.withLock { _mainThreadDrawableRequests } }
    var renderQueueIsMainThread: Bool { lock.withLock { _renderQueueIsMainThread } }
    var presentedRenderCount: Int { lock.withLock { _presentedRenderCount } }

    func resetBenchmarkCounters() {
        lock.withLock {
            _mainThreadDrawableRequests = 0
            _renderQueueIsMainThread = true
            _presentedRenderCount = 0
        }
        renderer.resetBenchmarkCounters()
    }

    func markDirty(_ newSnapshot: Snapshot) {
        lock.withLock {
            snapshot = newSnapshot
            dirty = true
        }
    }

    /// Returns true when there is work to keep the display link alive: a pass was started, or one is still in
    /// flight (the next tick will pick up a frame marked dirty while it ran).
    @discardableResult
    func renderIfDirty() -> Bool {
        let hasWork: Bool = lock.withLock { dirty || inFlight }
        guard hasWork else { return false }
        let canStart: Bool = lock.withLock {
            guard dirty, !inFlight else { return false }
            dirty = false
            inFlight = true
            return true
        }
        if canStart { queue.async { [weak self] in self?.renderPass() } }
        return true
    }

    /// Test seam: renders the latest mailbox snapshot on the render queue and waits. Uses `async` + a semaphore
    /// (not `sync`) so GCD cannot run the pass on the caller's main thread.
    func renderNowForTesting() {
        lock.withLock { inFlight = false }
        let semaphore = DispatchSemaphore(value: 0)
        queue.async { [weak self] in
            self?.renderPass(synchronous: true)
            semaphore.signal()
        }
        semaphore.wait()
    }

    private func renderPass(synchronous: Bool = false) {
        let current: Snapshot? = lock.withLock {
            if !synchronous { guard inFlight else { return nil } }
            return snapshot
        }
        guard let current else {
            lock.withLock { inFlight = false }
            return
        }
        let onMain = Thread.isMainThread
        if current.isWindowed {
            lock.withLock { if onMain { _mainThreadDrawableRequests += 1 } }
            if let layer, let drawable = layer.nextDrawable() {
                renderer.render(
                    to: drawable,
                    viewSize: current.viewSize,
                    scale: current.scale,
                    clearColor: current.clearColor,
                    frame: current.frame,
                    backdrop: current.backdrop,
                    region: current.region,
                    viewport: current.viewport
                )
            }
        } else {
            renderer.renderTransient(
                viewSize: current.viewSize,
                scale: current.scale,
                clearColor: current.clearColor,
                frame: current.frame,
                backdrop: current.backdrop,
                region: current.region,
                viewport: current.viewport
            )
        }
        lock.withLock {
            _renderQueueIsMainThread = onMain
            _presentedRenderCount += 1
            inFlight = false
        }
    }
}

/// Hardware-accelerated `CAMetalLayer` + `CVPixelBuffer` video view with backdrop + zoomed region compositing.
@MainActor
public final class ScreenVideoView: UIView {
    override public class var layerClass: AnyClass { ScreenVideoContainerLayer.self }

    public let renderer: ScreenMetalRenderer
    public let cursorOverlayView = ScreenCursorOverlayView()
    private let metalHostView = ScreenMetalLayerHostView()
    private let offscreenSnapshotLayer = CALayer()
    private let renderLoop: ScreenVideoRenderLoop
    private var displayLinkProxy: ScreenDisplayLinkProxy?
    nonisolated(unsafe) private var displayLink: CADisplayLink?
    private var savedMetalHidden = false
    fileprivate var onViewportChanged: ((ScreenViewport) -> Void)?

    public private(set) var viewport = ScreenViewport(viewSize: .zero, frameSize: .zero)
    public private(set) var currentFrame: ScreenPixelFrame?
    public private(set) var backdropFrame: ScreenPixelFrame?
    public private(set) var activeRegion: CGRect?
    public var theme: ShinTheme

    public var renderMetrics: ScreenRenderMetrics { renderer.metrics }

    /// Benchmark seams (`#855` P0-2). `mainThreadDrawableRequests` must be 0 during streaming and drags;
    /// `renderQueueIsMainThread` must be false; `presentedRenderCount` counts completed off-main passes.
    public var mainThreadDrawableRequests: Int { renderLoop.mainThreadDrawableRequests }
    public var renderQueueIsMainThread: Bool { renderLoop.renderQueueIsMainThread }
    public var presentedRenderCount: Int { renderLoop.presentedRenderCount }

    /// Power state that bounds the display-link rate (Low Power Mode, thermal). nil keeps the default range.
    public var powerStateSource: PowerStateSource? {
        didSet {
            stopObservingPower?()
            stopObservingPower = powerStateSource?.observe { [weak self] _ in
                DispatchQueue.main.async { MainActor.assumeIsolated { self?.applyFrameRateRange() } }
            }
            applyFrameRateRange()
        }
    }
    nonisolated(unsafe) private var stopObservingPower: (@Sendable () -> Void)?

    /// The range the live display link asks for (tests).
    public var displayLinkFrameRateRangeForTesting: CAFrameRateRange? { displayLink?.preferredFrameRateRange }

    public func resetBenchmarkCounters() {
        renderLoop.resetBenchmarkCounters()
        cursorOverlayView.resetBenchmarkCounters()
    }

    /// Test seam (`#855` P0-2): drains the latest mailbox onto the dedicated render queue and waits.
    public func flushRenderForTesting() {
        requestRender()
        renderLoop.renderNowForTesting()
    }

    /// Test seam (`#855` Round 2 P1-1): starts the display link without a window so the proxy's weak ownership
    /// can be exercised off-screen.
    public func startDisplayLinkForTesting() {
        makeDisplayLinkIfNeeded()
        displayLink?.isPaused = false
    }

    /// Test seam (`#855` Round 2 P1-1): tears the test display link down.
    public func stopDisplayLinkForTesting() {
        displayLink?.invalidate()
        displayLink = nil
        displayLinkProxy = nil
    }

    public init(theme: ShinTheme = .appDark, renderer: ScreenMetalRenderer = ScreenMetalRenderer()) {
        self.theme = theme
        self.renderer = renderer
        self.renderLoop = ScreenVideoRenderLoop(renderer: renderer, layer: nil)
        super.init(frame: .zero)
        renderLoop.attach(layer: metalHostView.metalLayer)
        accessibilityIdentifier = "screen.video"
        clipsToBounds = true
        backgroundColor = theme.canvas.uiColor
        (layer as? ScreenVideoContainerLayer)?.ownerView = self

        metalHostView.isUserInteractionEnabled = false
        metalHostView.backgroundColor = .clear
        metalHostView.metalLayer.device = renderer.device
        metalHostView.metalLayer.pixelFormat = .bgra8Unorm
        metalHostView.metalLayer.framebufferOnly = true
        metalHostView.metalLayer.isOpaque = true
        addSubview(metalHostView)

        offscreenSnapshotLayer.contentsGravity = .resize
        offscreenSnapshotLayer.isHidden = true
        layer.addSublayer(offscreenSnapshotLayer)

        addSubview(cursorOverlayView)

        NotificationCenter.default.addObserver(
            self,
            selector: #selector(handleEnterBackground),
            name: UIApplication.didEnterBackgroundNotification,
            object: nil
        )
        NotificationCenter.default.addObserver(
            self,
            selector: #selector(handleEnterForeground),
            name: UIApplication.willEnterForegroundNotification,
            object: nil
        )
        NotificationCenter.default.addObserver(
            self,
            selector: #selector(handleMemoryWarning),
            name: UIApplication.didReceiveMemoryWarningNotification,
            object: nil
        )
    }

    required init?(coder: NSCoder) { fatalError() }

    deinit {
        stopObservingPower?()
        displayLink?.invalidate()
        displayLink = nil
        NotificationCenter.default.removeObserver(self)
    }

    public func apply(theme: ShinTheme) {
        self.theme = theme
        backgroundColor = theme.canvas.uiColor
        requestRender()
    }

    override public func layoutSubviews() {
        super.layoutSubviews()
        metalHostView.frame = bounds
        offscreenSnapshotLayer.frame = bounds
        let displayScale = max(1.0, traitCollection.displayScale)
        offscreenSnapshotLayer.contentsScale = displayScale
        metalHostView.metalLayer.contentsScale = displayScale
        metalHostView.metalLayer.drawableSize = CGSize(
            width: max(1, bounds.width * displayScale),
            height: max(1, bounds.height * displayScale)
        )
        viewport.resize(view: bounds.size)
        cursorOverlayView.apply(cursor: cursorOverlayView.cursorState, in: viewport)
        onViewportChanged?(viewport)
        requestRender()
    }

    /// Frame-arrival path (`#855` P0-1): updates only the video presenter. It never touches the cursor overlay,
    /// the toolbar, or layout; the viewport callback fires only when the fitted frame size actually changed.
    public func presentFrame(
        frame: ScreenPixelFrame?,
        backdrop: ScreenPixelFrame? = nil,
        region: CGRect? = nil,
        frameSize: CGSize? = nil
    ) {
        currentFrame = frame
        backdropFrame = backdrop
        activeRegion = region

        let resolvedFrameSize = resolveFrameSize(frame: frame, backdrop: backdrop, region: region, frameSize: frameSize)
        let sizeChanged = viewport.frameSize != resolvedFrameSize
        viewport.resize(view: bounds.size, frame: resolvedFrameSize)
        if sizeChanged { onViewportChanged?(viewport) }
        requestRender()
    }

    /// Cursor-arrival path (`#855` P0-1/P1-2): only repositions (or, when it changed, redraws) the overlay.
    public func syncCursor(_ cursor: ScreenCursorState, force: Bool = false) {
        cursorOverlayView.apply(cursor: cursor, in: viewport, force: force)
    }

    public func present(
        frame: ScreenPixelFrame?,
        backdrop: ScreenPixelFrame? = nil,
        region: CGRect? = nil,
        frameSize: CGSize? = nil,
        cursor: ScreenCursorState = ScreenCursorState()
    ) {
        currentFrame = frame
        backdropFrame = backdrop
        activeRegion = region
        let resolvedFrameSize = resolveFrameSize(frame: frame, backdrop: backdrop, region: region, frameSize: frameSize)
        viewport.resize(view: bounds.size, frame: resolvedFrameSize)
        cursorOverlayView.apply(cursor: cursor, in: viewport)
        onViewportChanged?(viewport)
        requestRender()
    }

    private func resolveFrameSize(
        frame: ScreenPixelFrame?,
        backdrop: ScreenPixelFrame?,
        region: CGRect?,
        frameSize: CGSize?
    ) -> CGSize {
        if let frameSize, frameSize.width > 0, frameSize.height > 0 {
            return frameSize
        } else if let backdrop, region != nil {
            return CGSize(width: backdrop.width, height: backdrop.height)
        } else if let frame {
            return CGSize(width: frame.width, height: frame.height)
        }
        return viewport.frameSize
    }

    public func syncViewport(_ updated: ScreenViewport, cursor: ScreenCursorState? = nil) {
        viewport = updated
        cursorOverlayView.apply(cursor: cursor ?? cursorOverlayView.cursorState, in: viewport)
        requestRender()
    }

    public func setZoom(_ zoom: CGFloat, anchor: CGPoint, at viewPoint: CGPoint) {
        viewport.zoomTo(zoom, anchor: anchor, at: viewPoint)
        cursorOverlayView.apply(cursor: cursorOverlayView.cursorState, in: viewport)
        onViewportChanged?(viewport)
        requestRender()
    }

    public func pan(_ delta: CGPoint, elastic: Bool = false) {
        viewport.pan(delta, elastic: elastic)
        cursorOverlayView.apply(cursor: cursorOverlayView.cursorState, in: viewport)
        onViewportChanged?(viewport)
        requestRender()
    }

    public func viewPointToFramePixel(_ point: CGPoint) -> (x: Int, y: Int)? {
        viewport.clampedFramePixel(for: point)
    }

    public func framePointToView(_ point: CGPoint) -> CGPoint {
        viewport.toView(point)
    }

    /// Stores the newest render snapshot in the mailbox and wakes the display link. Called on the main thread;
    /// the actual `nextDrawable()`/encode pass happens on `renderLoop`'s serial queue.
    private func requestRender() {
        guard renderer.device != nil, bounds.width >= 1, bounds.height >= 1 else { return }
        renderLoop.markDirty(
            ScreenVideoRenderLoop.Snapshot(
                frame: currentFrame,
                backdrop: backdropFrame,
                region: activeRegion,
                viewSize: bounds.size,
                scale: max(1.0, traitCollection.displayScale),
                clearColor: theme.canvas,
                viewport: viewport,
                isWindowed: window != nil
            )
        )
        guard window != nil else { return }
        startDisplayLinkIfNeeded()
        displayLink?.isPaused = false
    }

    private func startDisplayLinkIfNeeded() {
        guard window != nil, renderer.device != nil else { return }
        makeDisplayLinkIfNeeded()
    }

    private func makeDisplayLinkIfNeeded() {
        guard displayLink == nil, renderer.device != nil else { return }
        let proxy = ScreenDisplayLinkProxy()
        proxy.owner = self
        let link = CADisplayLink(target: proxy, selector: #selector(ScreenDisplayLinkProxy.tick(_:)))
        link.add(to: .main, forMode: .common)
        displayLinkProxy = proxy
        displayLink = link
        applyFrameRateRange()
    }

    /// The default 30–120 Hz range while nothing constrains power; with a power source, Low Power Mode or serious
    /// heat takes the `FrameBudget` video range (≤ 30 Hz). The demand-driven pause in `handleDisplayTick` stays.
    private func applyFrameRateRange() {
        guard let displayLink else { return }
        var range = CAFrameRateRange(minimum: 30, maximum: 120, preferred: 60)
        if let power = powerStateSource?.current, power.isPowerConstrained,
           let spec = FrameBudget.range(for: [.output], setting: .auto, power: power) {
            range = CAFrameRateRange(minimum: spec.minimum, maximum: spec.maximum, preferred: spec.preferred)
        }
        displayLink.preferredFrameRateRange = range
    }

    fileprivate func handleDisplayTick() {
        if !renderLoop.renderIfDirty(), displayLink?.isPaused == false {
            displayLink?.isPaused = true
        }
    }

    @objc private func handleEnterBackground() {
        displayLink?.isPaused = true
    }

    @objc private func handleEnterForeground() {
        if window != nil {
            startDisplayLinkIfNeeded()
            displayLink?.isPaused = false
        }
    }

    @objc private func handleMemoryWarning() {
        renderer.flushTextureCache()
    }

    override public func didMoveToWindow() {
        super.didMoveToWindow()
        if window != nil {
            startDisplayLinkIfNeeded()
        } else {
            displayLink?.isPaused = true
            displayLink?.invalidate()
            displayLink = nil
            displayLinkProxy = nil
            renderer.flushTextureCache()
        }
    }

    fileprivate func prepareOffscreenMetalLayerForRender() {
        savedMetalHidden = metalHostView.isHidden
        metalHostView.isHidden = true
        guard bounds.width >= 1, bounds.height >= 1 else { return }
        let size = bounds.size
        viewport.resize(view: size)
        let displayScale = max(1.0, traitCollection.displayScale)
        offscreenSnapshotLayer.frame = bounds
        offscreenSnapshotLayer.contentsScale = displayScale
        if let cgImage = renderer.renderOffscreenImage(
            viewSize: size,
            scale: displayScale,
            clearColor: theme.canvas,
            frame: currentFrame,
            backdrop: backdropFrame,
            region: activeRegion,
            viewport: viewport
        ) {
            offscreenSnapshotLayer.contents = cgImage
            offscreenSnapshotLayer.isHidden = false
        }
    }

    fileprivate func cleanUpOffscreenMetalLayerAfterRender() {
        offscreenSnapshotLayer.contents = nil
        offscreenSnapshotLayer.isHidden = true
        metalHostView.isHidden = savedMetalHidden
    }
}

/// Pure UIKit view controller hosting a remote screen session (`ScreenSessionController` + `ScreenVideoView` + `NR-88`/`NR-89`).
@MainActor
public final class ScreenViewController: UIViewController {
    public let controller: ScreenSessionController
    public private(set) var theme: ShinTheme
    public let glassEnvironment: ShinGlassEnvironment?
    public let videoView: ScreenVideoView
    /// Injects the power source that bounds the video display link (nil keeps the default range).
    public var powerStateSource: PowerStateSource? {
        get { videoView.powerStateSource }
        set { videoView.powerStateSource = newValue }
    }
    public let gestureEngine: ScreenGestureEngine
    public let controlsController: ScreenControlsController
    public let controlsToolbarView: ScreenControlsToolbarView
    public let keyStripView: ScreenKeyStripView
    public let magnifierLensView: ScreenMagnifierLensView
    public var onShowHostStatus: (() -> Void)?

    /// Builds the one-tap setup for a host gap; the closure's `onReady` re-dials the session. Without it the
    /// setup card opens the Hook status sheet instead, so it is never a dead end.
    public var makeOnboarding: ((ScreenSetupRequirement, @escaping @MainActor () -> Void) -> ScreenOnboardingCoordinator)?

    /// The computer's OS for setup copy; defaults to the session's own `platform`.
    public var setupHostPlatform: ScreenHostPlatform? {
        didSet { if oldValue != setupHostPlatform { refreshSetupCard() } }
    }

    var setupCoordinatorForTesting: ScreenOnboardingCoordinator? { setupCoordinator }
    var setupPrimaryTitleForTesting: String { setupCardView.primaryTitle }

    /// Feeds the app's foreground state to a running setup watcher (it pauses while the app is not active).
    public func applyLifecyclePhase(_ phase: LifecyclePhase) {
        lastLifecyclePhase = phase
        setupCoordinator?.applyLifecyclePhase(phase)
    }
    /// U24: the person changed the input mode or the video quality; the app persists it per computer.
    public var onControlsChanged: ((ScreenInputMode, ScreenQualityChoice) -> Void)?
    /// The user flipped "UDP Acceleration" in the status sheet (U24 persists it per server, #939).
    public var onUDPAccelerationChanged: ((Bool) -> Void)?
    /// OD-7: during automatic retry 1 the last picture stays up, dimmed, behind a compact "Reconnecting…" HUD.
    public private(set) var isHoldingFrameForReconnect = false
    static let reconnectHoldAlpha: CGFloat = 0.55
    /// The hold lasts at most this long; a slower retry falls back to the full "Reconnecting to …" page.
    public var reconnectHoldLimit: TimeInterval = 2.0
    private var reconnectHoldExpired = false
    private var reconnectHoldTimer: DispatchWorkItem?
    private var lastReportedControls: (ScreenInputMode, ScreenQualityChoice)

    /// L1-C: zero-chrome `UITextInput` first responder that brings up the iOS soft keyboard / IME.
    public let keyboardBridgeView = ScreenKeyboardBridgeView(frame: CGRect(x: 0, y: 0, width: 1, height: 1))
    /// The keyboard toggle asked for the soft keyboard (bridge is, or is becoming, first responder).
    public private(set) var isSoftKeyboardRequested = false
    /// The iOS keyboard overlaps the picture: `CaretWatch` is on and the caret is kept above the keyboard.
    public private(set) var isKeyboardOverlapActive = false
    /// Remaining upward shift (pt) of the picture when panning alone cannot clear the keyboard.
    public private(set) var caretLift: CGFloat = 0

    /// Benchmark seam (`#855` P0-1): `viewDidLayoutSubviews` must not run for a decoded frame or cursor move.
    public private(set) var viewDidLayoutCount = 0

    public func resetBenchmarkCounters() {
        viewDidLayoutCount = 0
        videoView.resetBenchmarkCounters()
        controlsToolbarView.resetBenchmarkCounters()
    }

    private var observationToken: ScreenObservationToken?
    private nonisolated(unsafe) var gestureTimerTask: Task<Void, Never>?
    private var scheduledGestureDeadlineMicros: Int64?
    private var activeClickModifiers: [UInt32] = []
    private var lastSentButtons = 0

    /// Caret auto-lift state (L1-C).
    private var keyboardTopInView: CGFloat?
    private var keyboardAnimationDuration: TimeInterval = 0
    private var viewportBeforeKeyboard: ScreenViewport?
    private var caretMovedViewport = false
    private var lastLiftedCaret: ScreenCaretState?
    /// Hardware chords whose key-up is still owed, keyed by HID usage.
    private var activeHardwareChords: [Int: ScreenHardwareChord] = [:]

    static let caretMinimumHeight: CGFloat = 9.0
    static let caretKeyboardGap: CGFloat = 24.0
    static let caretMinimumZoom: CGFloat = 1.5

    /// Hosts the picture, magnifier and touch surface inside the safe area and clips them, so the caret lift and
    /// Duo's right status rail never show remote pixels behind the status bar, the navigation title or the rail.
    let videoStageView = UIView()
    private let touchSurfaceView = ScreenTouchSurfaceView(frame: .zero)
    private let controlsStackView = UIStackView()

    /// Duo hinge clearance: horizontal pins that keep the floating overlays inside one side of a vertical fold.
    private struct FoldPins {
        let centerX: NSLayoutConstraint
        let minLeading: NSLayoutConstraint
        let maxTrailing: NSLayoutConstraint

        func apply(slot: Range<CGFloat>, viewWidth: CGFloat, inset: CGFloat) {
            let center = (slot.lowerBound + slot.upperBound) / 2 - viewWidth / 2
            if centerX.constant != center { centerX.constant = center }
            if minLeading.constant != slot.lowerBound + inset { minLeading.constant = slot.lowerBound + inset }
            let trailing = slot.upperBound - viewWidth - inset
            if maxTrailing.constant != trailing { maxTrailing.constant = trailing }
        }
    }

    private var hudFoldPins: FoldPins?
    private var bannerFoldPins: FoldPins?
    private var controlsFoldPins: FoldPins?

    /// Fold (hinge) rectangles in this view's coordinates; HUD, input-blocked banner, toolbar and key strip stay
    /// clear of vertical folds. Empty (the default) keeps everything centred on the view.
    public var folds: [CGRect] = [] {
        didSet {
            guard folds != oldValue, isViewLoaded else { return }
            view.setNeedsLayout()
        }
    }
    private var controlsFillWidthConstraint: NSLayoutConstraint?

    /// Live HUD capsule (`ShinCapsuleSurface`), anchored cleanly to `safeAreaLayoutGuide.topAnchor`.
    private var hudCapsule: ShinCapsuleSurface!
    private let hudDotView = ScreenStatusDotView()
    private let hudLabel = UILabel()

    /// Input blocked banner (`0x8C`), stacked cleanly below `hudCapsule`.
    private var inputBlockedCapsule: ShinCapsuleSurface!
    private let inputBlockedIcon = UIImageView()
    private let inputBlockedLabel = UILabel()

    /// Desktop locked / secure overlay (`0x8E`).
    private let desktopOverlayView = UIView()
    private let desktopCardView = UIView()
    private let desktopIconView = UIImageView()
    private let desktopTitleLabel = UILabel()
    private let desktopBodyLabel = UILabel()

    /// Connecting / Reconnecting state views.
    private let connectingScrollView = UIScrollView()
    private var connectingBadge: ShinSourceBadge!
    private let connectingSpinner = UIActivityIndicatorView(style: .medium)
    private let connectingTitleLabel = UILabel()
    private let connectingStageLabel = UILabel()
    private var connectingCancelButton: ShinGlassButton!

    /// Error / Reconnect state views.
    private let errorScrollView = UIScrollView()
    private let errorCardView = UIView()
    private let errorIconView = UIImageView()
    private let errorTitleLabel = UILabel()
    private let errorMessageLabel = UILabel()
    private var errorReconnectButton: ShinGlassButton!

    /// Inline guided setup (a host setup gap instead of the Reconnect card).
    private let setupScrollView = UIScrollView()
    private var setupCardView: ScreenSetupCardView!
    private var shownSetup: ScreenSetupRequirement?
    private var setupCoordinator: ScreenOnboardingCoordinator?
    private var lastLifecyclePhase: LifecyclePhase = .active

    /// Closed / Disconnected state views.
    private let closedScrollView = UIScrollView()
    private var closedBadge: ShinSourceBadge!
    private let closedTitleLabel = UILabel()
    private let closedSubtitleLabel = UILabel()
    private var closedConnectButton: ShinGlassButton!

    public init(
        controller: ScreenSessionController,
        theme: ShinTheme = .appDark,
        glassEnvironment: ShinGlassEnvironment? = nil,
        clipboard: any ScreenClipboardProviding = InMemoryScreenClipboard(),
        initialInputMode: ScreenInputMode = .trackpad
    ) {
        self.controller = controller
        self.theme = theme
        self.glassEnvironment = glassEnvironment
        let video = ScreenVideoView(theme: theme)
        self.videoView = video
        self.gestureEngine = ScreenGestureEngine(viewport: video.viewport, mode: initialInputMode)
        let controls = ScreenControlsController(
            session: controller,
            clipboard: clipboard,
            initialMode: initialInputMode
        )
        self.controlsController = controls
        self.lastReportedControls = (controls.inputMode, controls.qualityChoice)
        self.controlsToolbarView = ScreenControlsToolbarView(
            controls: controls,
            theme: theme,
            glassEnvironment: glassEnvironment
        )
        self.keyStripView = ScreenKeyStripView(theme: theme, glassEnvironment: glassEnvironment)
        self.magnifierLensView = ScreenMagnifierLensView(theme: theme)
        super.init(nibName: nil, bundle: nil)
    }

    required init?(coder: NSCoder) { fatalError() }

    deinit {
        gestureTimerTask?.cancel()
    }

    override public func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = theme.canvas.uiColor

        videoStageView.translatesAutoresizingMaskIntoConstraints = false
        videoStageView.clipsToBounds = true
        videoStageView.backgroundColor = .clear
        videoStageView.accessibilityIdentifier = "screen.stage"
        view.addSubview(videoStageView)
        let guide = view.safeAreaLayoutGuide
        NSLayoutConstraint.activate([
            videoStageView.leadingAnchor.constraint(equalTo: guide.leadingAnchor),
            videoStageView.trailingAnchor.constraint(equalTo: guide.trailingAnchor),
            videoStageView.topAnchor.constraint(equalTo: guide.topAnchor),
            videoStageView.bottomAnchor.constraint(equalTo: guide.bottomAnchor)
        ])

        videoView.translatesAutoresizingMaskIntoConstraints = false
        videoStageView.addSubview(videoView)
        NSLayoutConstraint.activate([
            videoView.leadingAnchor.constraint(equalTo: videoStageView.leadingAnchor),
            videoView.trailingAnchor.constraint(equalTo: videoStageView.trailingAnchor),
            videoView.topAnchor.constraint(equalTo: videoStageView.topAnchor),
            videoView.bottomAnchor.constraint(equalTo: videoStageView.bottomAnchor)
        ])

        videoStageView.addSubview(magnifierLensView)

        touchSurfaceView.translatesAutoresizingMaskIntoConstraints = false
        videoStageView.addSubview(touchSurfaceView)
        NSLayoutConstraint.activate([
            touchSurfaceView.leadingAnchor.constraint(equalTo: videoStageView.leadingAnchor),
            touchSurfaceView.trailingAnchor.constraint(equalTo: videoStageView.trailingAnchor),
            touchSurfaceView.topAnchor.constraint(equalTo: videoStageView.topAnchor),
            touchSurfaceView.bottomAnchor.constraint(equalTo: videoStageView.bottomAnchor)
        ])

        view.addSubview(keyboardBridgeView)

        buildHUDCapsule()
        buildInputBlockedBanner()
        buildFloatingControlsStack()
        buildDesktopOverlay()
        buildConnectingState()
        buildErrorState()
        buildSetupState()
        buildClosedState()
        wireGestureAndControlsCallbacks()
        wireKeyboardInput()

        registerForTraitChanges([UITraitPreferredContentSizeCategory.self]) { (self: Self, _: UITraitCollection) in
            self.refreshTypographyAndTheme()
        }

        observationToken = controller.addObserver { [weak self] in
            self?.syncFromController()
        }
        controller.onVideoFrame = { [weak self] frame, backdrop in
            self?.applyVideoFrame(frame, backdrop: backdrop)
        }
        controller.onCursorMoved = { [weak self] in
            self?.applyCursorUpdate()
        }
        refreshTypographyAndTheme()
        syncFromController()
    }

    override public func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        viewDidLayoutCount += 1
        applyFoldClearance()
        let maxSidePx = Int(max(view.bounds.width, view.bounds.height) * max(1.0, traitCollection.displayScale))
        if maxSidePx > 0 {
            controller.setMaxScreenSidePixels(maxSidePx)
        }
        let category = traitCollection.preferredContentSizeCategory
        keyStripView.setContentSizeCategory(category)
        controlsToolbarView.setContentSizeCategory(category)
        videoView.layoutIfNeeded()
        gestureEngine.syncViewport(videoView.viewport)
        magnifierLensView.apply(
            magnifier: gestureEngine.magnifier,
            frame: controller.currentFrame,
            frameSize: controller.frameSize,
            theme: theme,
            in: videoStageView.bounds.size
        )
        controlsToolbarView.syncState(zoom: videoView.viewport.zoom)
    }

    /// Glues every HUD separator to the word before it (`"Region HD\u{00A0}· Auto"`), so a wrapped HUD line never
    /// starts with an orphaned `"·"`.
    static func hudLineText(_ text: String) -> String {
        text.replacingOccurrences(of: " · ", with: "\u{00A0}· ")
    }

    // MARK: - Hardware keyboard (L1-C)

    override public func pressesBegan(_ presses: Set<UIPress>, with event: UIPressesEvent?) {
        let rest = handleHardwarePresses(presses, began: true)
        if !rest.isEmpty { super.pressesBegan(rest, with: event) }
    }

    override public func pressesEnded(_ presses: Set<UIPress>, with event: UIPressesEvent?) {
        let rest = handleHardwarePresses(presses, began: false)
        if !rest.isEmpty { super.pressesEnded(rest, with: event) }
    }

    override public func pressesCancelled(_ presses: Set<UIPress>, with event: UIPressesEvent?) {
        let rest = handleHardwarePresses(presses, began: false)
        if !rest.isEmpty { super.pressesCancelled(rest, with: event) }
    }

    override public func viewWillDisappear(_ animated: Bool) {
        super.viewWillDisappear(animated)
        endKeyboardSession()
    }

    public func apply(theme newTheme: ShinTheme) {
        theme = newTheme
        guard isViewLoaded else { return }
        videoView.apply(theme: newTheme)
        keyStripView.apply(theme: newTheme)
        controlsToolbarView.apply(theme: newTheme)
        rebuildHUDAndBannerSurfacesForTheme()
        refreshTypographyAndTheme()
        syncFromController()
    }

    /// Relabels the page, its controls and an open Hook App status sheet in the current UI language (#906); the
    /// screen session and its transport stay as they are.
    public func applyLanguage() {
        guard isViewLoaded else { return }
        connectingBadge.setText(L10n.Screen.title)
        closedBadge.setText(L10n.Screen.title)
        closedSubtitleLabel.text = L10n.Screen.closedSubtitle
        connectingCancelButton.setTitleText(L10n.Common.cancel)
        errorReconnectButton.setTitleText(L10n.Common.reconnect)
        closedConnectButton.setTitleText(L10n.Common.connect)
        keyStripView.applyLanguage()
        controlsToolbarView.applyLanguage()
        syncFromController()
        if let nav = presentedViewController as? UINavigationController {
            nav.viewControllers.compactMap { $0 as? ScreenHostStatusViewController }.forEach { $0.applyLanguage() }
        }
    }

    /// Presents `ScreenHostStatusViewController` inside a native sheet navigation stack.
    @discardableResult
    public func presentHostStatusSheet(
        status: HookAppStatus = HookAppStatus(state: .unknown),
        platform: ScreenHostPlatform? = nil,
        onRefreshStatus: (() async throws -> HookAppStatus)? = nil,
        onInstallOrUpdate: ((Bool) async throws -> HookAppInstallOutcome)? = nil,
        onUpdateHookFirst: (() -> Void)? = nil
    ) -> ScreenHostStatusViewController {
        let sheetVC = ScreenHostStatusViewController(
            hostName: controller.serverName,
            platform: platform ?? controller.platform,
            status: status,
            theme: theme
        )
        sheetVC.onRefreshStatus = onRefreshStatus
        sheetVC.onInstallOrUpdate = onInstallOrUpdate
        sheetVC.onUpdateHookFirst = onUpdateHookFirst
        bindTransport(to: sheetVC)
        let nav = UINavigationController(rootViewController: sheetVC)
        if let sheet = nav.sheetPresentationController {
            sheet.detents = [.medium(), .large()]
            sheet.prefersGrabberVisible = true
        }
        present(nav, animated: !UIAccessibility.isReduceMotionEnabled)
        return sheetVC
    }

    /// The Connection and UDP Acceleration rows follow the live session while the sheet is open (#939 OD-7).
    public func bindTransport(to sheetVC: ScreenHostStatusViewController) {
        let session = controller
        sheetVC.onUDPAccelerationChanged = { [weak self, weak session] on in
            session?.setUDPAccelerationEnabled(on)
            self?.onUDPAccelerationChanged?(on)
        }
        sheetVC.updateTransport(session.transportDisclosure, udpAccelerationEnabled: session.udpAccelerationEnabled)
        sheetVC.transportObservation = session.addObserver { [weak sheetVC, weak session] in
            guard let sheetVC, let session else { return }
            sheetVC.updateTransport(session.transportDisclosure, udpAccelerationEnabled: session.udpAccelerationEnabled)
        }
    }

    /// Reports input mode / quality once per change (the controls also fire for key strip, modifiers, collapse).
    private func reportControlsIfChanged() {
        let current = (controlsController.inputMode, controlsController.qualityChoice)
        guard current != lastReportedControls else { return }
        lastReportedControls = current
        onControlsChanged?(current.0, current.1)
    }

    /// MARK: - Deterministic Gesture & Zoom Hooks

    public func simulateTouchDown(id: Int = 1, at point: CGPoint, nowMicros: Int64) {
        gestureEngine.syncViewport(videoView.viewport)
        let outputs = gestureEngine.touchDown(id: id, at: point, nowMicros: nowMicros)
        applyGestureOutputs(outputs)
        scheduleGestureTickIfNeeded()
    }

    public func simulateTouchMove(id: Int = 1, at point: CGPoint, nowMicros: Int64) {
        let outputs = gestureEngine.touchMove(id: id, at: point, nowMicros: nowMicros)
        applyGestureOutputs(outputs)
        scheduleGestureTickIfNeeded()
    }

    public func simulateTouchUp(id: Int = 1, at point: CGPoint, nowMicros: Int64) {
        let outputs = gestureEngine.touchUp(id: id, at: point, nowMicros: nowMicros)
        applyGestureOutputs(outputs)
        scheduleGestureTickIfNeeded()
    }

    public func simulateTick(nowMicros: Int64) {
        let outputs = gestureEngine.tick(nowMicros: nowMicros)
        applyGestureOutputs(outputs)
    }

    public func simulatePinch(factor: CGFloat, focal: CGPoint) {
        gestureEngine.syncViewport(videoView.viewport)
        let nowMicros = Int64(ProcessInfo.processInfo.systemUptime * 1_000_000.0)
        let outputs = gestureEngine.pinch(factor: factor, focal: focal, nowMicros: nowMicros)
        applyGestureOutputs(outputs)
        // The Region HD request waits for the zoom to settle; the tick timer sends it.
        scheduleGestureTickIfNeeded()
    }

    public func resetZoomToFit() {
        let outputs = gestureEngine.resetZoomToFit()
        applyGestureOutputs(outputs)
    }

    /// MARK: - Gesture & Control Wiring

    private func wireGestureAndControlsCallbacks() {
        videoView.onViewportChanged = { [weak self] updated in
            guard let self else { return }
            self.gestureEngine.syncViewport(updated)
            self.controlsToolbarView.syncState(zoom: updated.zoom)
        }

        touchSurfaceView.onTouchDown = { [weak self] id, point, nowMicros in
            self?.simulateTouchDown(id: id, at: point, nowMicros: nowMicros)
        }
        touchSurfaceView.onTouchMove = { [weak self] id, point, nowMicros in
            self?.simulateTouchMove(id: id, at: point, nowMicros: nowMicros)
        }
        touchSurfaceView.onTouchUp = { [weak self] id, point, nowMicros in
            self?.simulateTouchUp(id: id, at: point, nowMicros: nowMicros)
        }
        touchSurfaceView.onTouchCancel = { [weak self] id, nowMicros in
            guard let self else { return }
            let outputs = self.gestureEngine.touchCancel(id: id, nowMicros: nowMicros)
            self.applyGestureOutputs(outputs)
        }

        let pinchRecognizer = UIPinchGestureRecognizer(target: self, action: #selector(handleNativePinch(_:)))
        pinchRecognizer.cancelsTouchesInView = false
        touchSurfaceView.addGestureRecognizer(pinchRecognizer)

        controlsController.onInputModeChanged = { [weak self] mode in
            guard let self else { return }
            self.gestureEngine.mode = mode
            self.videoView.cursorOverlayView.apply(
                cursor: self.effectiveCursorState(),
                in: self.videoView.viewport
            )
            ShinHaptics.selection()
            self.reportControlsIfChanged()
        }

        controlsController.onStateChanged = { [weak self] in
            guard let self else { return }
            self.reportControlsIfChanged()
            self.syncSoftKeyboardRequest()
            self.syncFloatingControlsVisibility()
            self.keyStripView.syncModifiers(self.controlsController.stickyModifiers)
            self.controlsToolbarView.syncState(zoom: self.videoView.viewport.zoom)
            self.view.setNeedsLayout()
        }

        controlsController.onZoomResetRequested = { [weak self] in
            self?.resetZoomToFit()
        }

        keyStripView.onKeyTap = { [weak self] key in
            guard let self else { return }
            let nowMicros = Int64(DispatchTime.now().uptimeNanoseconds / 1_000)
            self.controlsController.tapSpecialKey(key, nowMicros: nowMicros)
            ShinHaptics.selection()
        }

        keyStripView.onKeyLongPress = { [weak self] key in
            guard let self else { return }
            self.controlsController.longPressSpecialKey(key)
            UIImpactFeedbackGenerator(style: .medium).impactOccurred()
        }

        controlsToolbarView.onHostStatusTap = { [weak self] in
            guard let self else { return }
            if let onShowHostStatus = self.onShowHostStatus {
                onShowHostStatus()
            } else {
                _ = self.presentHostStatusSheet()
            }
        }
    }

    @objc private func handleNativePinch(_ recognizer: UIPinchGestureRecognizer) {
        guard recognizer.state == .changed else { return }
        let factor = recognizer.scale
        recognizer.scale = 1.0
        simulatePinch(factor: factor, focal: recognizer.location(in: touchSurfaceView))
    }

    private func applyGestureOutputs(_ outputs: [ScreenGestureOutput]) {
        var viewportOrCursorChanged = false
        for output in outputs {
            switch output {
            case let .pointer(x, y, buttons):
                sendPointerWithModifiers(x: x, y: y, buttons: buttons)
                viewportOrCursorChanged = true

            case let .scroll(x, y, dx, dy):
                controller.sendScroll(x: x, y: y, dx: dx, dy: dy)

            case let .haptic(kind):
                switch kind {
                case .light: UIImpactFeedbackGenerator(style: .light).impactOccurred()
                case .medium: UIImpactFeedbackGenerator(style: .medium).impactOccurred()
                case .selection: ShinHaptics.selection()
                }

            case .viewportChanged:
                viewportOrCursorChanged = true

            case let .regionRequest(region):
                controller.requestRegion(region)

            case let .keyboardVisibility(show):
                controlsController.setKeyStripVisible(show)

            case .toggleControls:
                controlsController.toggleCollapsed()
            }
        }

        if viewportOrCursorChanged {
            videoView.syncViewport(gestureEngine.viewport, cursor: effectiveCursorState())
            magnifierLensView.apply(
                magnifier: gestureEngine.magnifier,
                frame: controller.currentFrame,
                frameSize: controller.frameSize,
                theme: theme,
                in: videoStageView.bounds.size
            )
            controlsToolbarView.syncState(zoom: gestureEngine.viewport.zoom)
        }
    }

    private func sendPointerWithModifiers(x: Int, y: Int, buttons: Int) {
        if lastSentButtons == 0 && buttons != 0 && !controlsController.stickyModifiers.isEmpty {
            var mods = controlsController.stickyModifiers
            let consumed = mods.consume()
            activeClickModifiers = consumed
            for mod in consumed {
                controller.sendKey(keysym: mod, down: true)
            }
            for key in ScreenSpecialKey.allCases where key.isModifier {
                if controlsController.stickyModifiers.state(of: key.keysym) == .once {
                    controlsController.tapSpecialKey(key)
                }
            }
        }
        controller.sendPointer(x: x, y: y, buttons: buttons)
        if lastSentButtons != 0 && buttons == 0 && !activeClickModifiers.isEmpty {
            for mod in activeClickModifiers.reversed() {
                controller.sendKey(keysym: mod, down: false)
            }
            activeClickModifiers.removeAll()
        }
        lastSentButtons = buttons
    }

    /// How long the gesture timer sleeps for `deadlineMicros`: until the deadline itself (a 300 ms hold is one
    /// wakeup, not 18 polls). Animation deadlines are already one frame step ahead, so scrolling keeps its pace.
    static func gestureTimerDelayNanos(deadlineMicros: Int64, nowMicros: Int64) -> UInt64 {
        UInt64(max(0, deadlineMicros - nowMicros)) * 1_000
    }

    private func scheduleGestureTickIfNeeded() {
        guard let deadline = gestureEngine.nextDeadlineMicros else {
            gestureTimerTask?.cancel()
            gestureTimerTask = nil
            scheduledGestureDeadlineMicros = nil
            return
        }
        // Reuse the in-flight timer while it already fires at or before the next deadline (`#855` P1-2): a
        // stream of touch moves must not cancel and respawn a `Task.sleep` every frame.
        if let scheduled = scheduledGestureDeadlineMicros,
           gestureTimerTask != nil,
           scheduled <= deadline {
            return
        }
        gestureTimerTask?.cancel()
        scheduledGestureDeadlineMicros = deadline
        gestureTimerTask = Task { @MainActor [weak self] in
            let nowAtSchedule = Int64(ProcessInfo.processInfo.systemUptime * 1_000_000.0)
            try? await Task.sleep(nanoseconds: Self.gestureTimerDelayNanos(deadlineMicros: deadline, nowMicros: nowAtSchedule))
            guard !Task.isCancelled, let self else { return }
            self.scheduledGestureDeadlineMicros = nil
            self.gestureTimerTask = nil
            let nowMicros = Int64(ProcessInfo.processInfo.systemUptime * 1_000_000.0)
            let outputs = self.gestureEngine.tick(nowMicros: nowMicros)
            self.applyGestureOutputs(outputs)
            if self.gestureEngine.nextDeadlineMicros != nil {
                self.scheduleGestureTickIfNeeded()
            }
        }
    }

    private func effectiveCursorState() -> ScreenCursorState {
        if controlsController.inputMode == .trackpad {
            let hasValidFrame = controller.frameSize.width > 0
                || controller.currentFrame != nil
                || controller.backdropFrame != nil
                || videoView.viewport.frameSize.width > 0
            return ScreenCursorState(
                x: gestureEngine.trackpad.x,
                y: gestureEngine.trackpad.y,
                isVisible: hasValidFrame || controller.cursor.isVisible,
                shape: controller.cursor.shape
            )
        }
        return controller.cursor
    }

    /// MARK: - Subview Construction

    private func buildHUDCapsule() {
        hudCapsule = ShinCapsuleSurface(theme: theme, environment: glassEnvironment)
        hudCapsule.accessibilityIdentifier = "screen.hud"
        hudCapsule.isUserInteractionEnabled = false

        hudDotView.translatesAutoresizingMaskIntoConstraints = false
        hudDotView.widthAnchor.constraint(equalToConstant: 6).isActive = true
        hudDotView.heightAnchor.constraint(equalToConstant: 6).isActive = true

        hudLabel.translatesAutoresizingMaskIntoConstraints = false
        hudLabel.numberOfLines = 0
        hudLabel.lineBreakMode = .byWordWrapping
        hudLabel.accessibilityIdentifier = "screen.hud.label"

        let row = UIStackView(arrangedSubviews: [hudDotView, hudLabel])
        row.axis = .horizontal
        row.alignment = .center
        row.spacing = CGFloat(ShinSpacing.sm)
        row.translatesAutoresizingMaskIntoConstraints = false
        hudCapsule.addSubview(row)

        let insets = ShinCapsuleSurface.contentInsets
        view.addSubview(hudCapsule)
        hudFoldPins = Self.makeFoldPins(for: hudCapsule, in: view)
        NSLayoutConstraint.activate([
            hudCapsule.topAnchor.constraint(
                equalTo: view.safeAreaLayoutGuide.topAnchor,
                constant: CGFloat(ShinSpacing.sm)
            ),
            hudCapsule.leadingAnchor.constraint(
                greaterThanOrEqualTo: view.safeAreaLayoutGuide.leadingAnchor,
                constant: CGFloat(ShinSpacing.md)
            ),
            hudCapsule.trailingAnchor.constraint(
                lessThanOrEqualTo: view.safeAreaLayoutGuide.trailingAnchor,
                constant: -CGFloat(ShinSpacing.md)
            ),
            hudCapsule.widthAnchor.constraint(lessThanOrEqualToConstant: ShinCapsuleSurface.maxWidth),
            row.leadingAnchor.constraint(equalTo: hudCapsule.leadingAnchor, constant: insets.leading),
            row.trailingAnchor.constraint(equalTo: hudCapsule.trailingAnchor, constant: -insets.trailing),
            row.topAnchor.constraint(equalTo: hudCapsule.topAnchor, constant: insets.top),
            row.bottomAnchor.constraint(equalTo: hudCapsule.bottomAnchor, constant: -insets.bottom)
        ])
    }

    private func buildInputBlockedBanner() {
        inputBlockedCapsule = ShinCapsuleSurface(theme: theme, environment: glassEnvironment)
        inputBlockedCapsule.accessibilityIdentifier = "screen.inputBlockedBanner"
        inputBlockedCapsule.isHidden = true

        inputBlockedIcon.image = UIImage(systemName: "lock.shield")
        inputBlockedIcon.contentMode = .scaleAspectFit
        inputBlockedIcon.translatesAutoresizingMaskIntoConstraints = false
        inputBlockedIcon.widthAnchor.constraint(equalToConstant: 18).isActive = true
        inputBlockedIcon.heightAnchor.constraint(equalToConstant: 18).isActive = true

        inputBlockedLabel.numberOfLines = 0
        inputBlockedLabel.lineBreakMode = .byWordWrapping
        inputBlockedLabel.translatesAutoresizingMaskIntoConstraints = false

        let row = UIStackView(arrangedSubviews: [inputBlockedIcon, inputBlockedLabel])
        row.axis = .horizontal
        row.alignment = .center
        row.spacing = CGFloat(ShinSpacing.sm)
        row.translatesAutoresizingMaskIntoConstraints = false
        inputBlockedCapsule.addSubview(row)

        let insets = ShinCapsuleSurface.contentInsets
        view.addSubview(inputBlockedCapsule)
        bannerFoldPins = Self.makeFoldPins(for: inputBlockedCapsule, in: view)
        NSLayoutConstraint.activate([
            inputBlockedCapsule.topAnchor.constraint(
                equalTo: hudCapsule.bottomAnchor,
                constant: CGFloat(ShinSpacing.sm)
            ),
            inputBlockedCapsule.leadingAnchor.constraint(
                greaterThanOrEqualTo: view.safeAreaLayoutGuide.leadingAnchor,
                constant: CGFloat(ShinSpacing.lg)
            ),
            inputBlockedCapsule.trailingAnchor.constraint(
                lessThanOrEqualTo: view.safeAreaLayoutGuide.trailingAnchor,
                constant: -CGFloat(ShinSpacing.lg)
            ),
            inputBlockedCapsule.widthAnchor.constraint(lessThanOrEqualToConstant: ShinCapsuleSurface.maxWidth),
            row.leadingAnchor.constraint(equalTo: inputBlockedCapsule.leadingAnchor, constant: insets.leading),
            row.trailingAnchor.constraint(equalTo: inputBlockedCapsule.trailingAnchor, constant: -insets.trailing),
            row.topAnchor.constraint(equalTo: inputBlockedCapsule.topAnchor, constant: insets.top),
            row.bottomAnchor.constraint(equalTo: inputBlockedCapsule.bottomAnchor, constant: -insets.bottom)
        ])
    }

    private func buildFloatingControlsStack() {
        controlsStackView.accessibilityIdentifier = "screen.controlsStack"
        controlsStackView.translatesAutoresizingMaskIntoConstraints = false
        controlsStackView.axis = .vertical
        controlsStackView.alignment = .fill
        controlsStackView.spacing = CGFloat(ShinSpacing.xs)
        controlsStackView.addArrangedSubview(keyStripView)
        controlsStackView.addArrangedSubview(controlsToolbarView)
        view.addSubview(controlsStackView)

        let fillConstraint = controlsStackView.widthAnchor.constraint(
            equalTo: view.safeAreaLayoutGuide.widthAnchor,
            constant: -CGFloat(ShinSpacing.md * 2)
        )
        fillConstraint.priority = .defaultHigh
        controlsFillWidthConstraint = fillConstraint
        controlsFoldPins = Self.makeFoldPins(for: controlsStackView, in: view)

        NSLayoutConstraint.activate([
            // Follows the iOS keyboard so the toolbar + key strip stay usable above it (equals the safe area
            // bottom while the keyboard is hidden).
            controlsStackView.bottomAnchor.constraint(
                equalTo: view.keyboardLayoutGuide.topAnchor,
                constant: -CGFloat(ShinSpacing.sm)
            ),
            controlsStackView.leadingAnchor.constraint(
                greaterThanOrEqualTo: view.safeAreaLayoutGuide.leadingAnchor,
                constant: CGFloat(ShinSpacing.md)
            ),
            controlsStackView.trailingAnchor.constraint(
                lessThanOrEqualTo: view.safeAreaLayoutGuide.trailingAnchor,
                constant: -CGFloat(ShinSpacing.md)
            ),
            controlsStackView.widthAnchor.constraint(lessThanOrEqualToConstant: 420),
            fillConstraint
        ])
    }

    /// Centre pin plus min-leading / max-trailing bounds for `overlay`; neutral until `applyFoldClearance` sees a fold.
    private static func makeFoldPins(for overlay: UIView, in view: UIView) -> FoldPins {
        let pins = FoldPins(
            centerX: overlay.centerXAnchor.constraint(equalTo: view.centerXAnchor),
            minLeading: overlay.leadingAnchor.constraint(greaterThanOrEqualTo: view.leadingAnchor),
            maxTrailing: overlay.trailingAnchor.constraint(lessThanOrEqualTo: view.trailingAnchor)
        )
        NSLayoutConstraint.activate([pins.centerX, pins.minLeading, pins.maxTrailing])
        return pins
    }

    /// Keeps the HUD, banner and controls stack inside the widest side of a vertical fold (no-op without folds).
    private func applyFoldClearance() {
        let width = view.bounds.width
        let safe = view.safeAreaLayoutGuide.layoutFrame
        let fold = ScreenHUDPlacement.slot(viewWidth: width, folds: folds)
        let lower = max(fold.lowerBound, safe.minX)
        let upper = min(fold.upperBound, safe.maxX)
        let slot = upper > lower ? lower..<upper : fold
        hudFoldPins?.apply(slot: slot, viewWidth: width, inset: CGFloat(ShinSpacing.md))
        bannerFoldPins?.apply(slot: slot, viewWidth: width, inset: CGFloat(ShinSpacing.lg))
        controlsFoldPins?.apply(slot: slot, viewWidth: width, inset: CGFloat(ShinSpacing.md))
    }

    private func rebuildHUDAndBannerSurfacesForTheme() {
        guard hudCapsule.componentTheme != theme else { return }
        let hudHidden = hudCapsule.isHidden
        let bannerHidden = inputBlockedCapsule.isHidden
        inputBlockedCapsule.removeFromSuperview()
        hudCapsule.removeFromSuperview()
        buildHUDCapsule()
        buildInputBlockedBanner()
        hudCapsule.isHidden = hudHidden
        inputBlockedCapsule.isHidden = bannerHidden
        applyFoldClearance()
    }

    private func buildDesktopOverlay() {
        desktopOverlayView.accessibilityIdentifier = "screen.desktopOverlay"
        desktopOverlayView.translatesAutoresizingMaskIntoConstraints = false
        desktopOverlayView.isHidden = true
        view.addSubview(desktopOverlayView)

        desktopCardView.translatesAutoresizingMaskIntoConstraints = false
        desktopCardView.layer.cornerRadius = ShinRadius.cardContinuous
        desktopCardView.layer.cornerCurve = .continuous
        desktopOverlayView.addSubview(desktopCardView)

        desktopIconView.contentMode = .scaleAspectFit
        desktopIconView.translatesAutoresizingMaskIntoConstraints = false
        desktopIconView.widthAnchor.constraint(equalToConstant: 28).isActive = true
        desktopIconView.heightAnchor.constraint(equalToConstant: 28).isActive = true

        desktopTitleLabel.textAlignment = .center
        desktopTitleLabel.numberOfLines = 0
        desktopBodyLabel.textAlignment = .center
        desktopBodyLabel.numberOfLines = 0

        let stack = UIStackView(arrangedSubviews: [desktopIconView, desktopTitleLabel, desktopBodyLabel])
        stack.axis = .vertical
        stack.alignment = .center
        stack.spacing = CGFloat(ShinSpacing.sm)
        stack.translatesAutoresizingMaskIntoConstraints = false
        desktopCardView.addSubview(stack)

        NSLayoutConstraint.activate([
            desktopOverlayView.leadingAnchor.constraint(equalTo: view.safeAreaLayoutGuide.leadingAnchor),
            desktopOverlayView.trailingAnchor.constraint(equalTo: view.safeAreaLayoutGuide.trailingAnchor),
            desktopOverlayView.topAnchor.constraint(equalTo: view.topAnchor),
            desktopOverlayView.bottomAnchor.constraint(equalTo: view.bottomAnchor),

            desktopCardView.centerXAnchor.constraint(equalTo: desktopOverlayView.centerXAnchor),
            desktopCardView.centerYAnchor.constraint(equalTo: desktopOverlayView.centerYAnchor),
            desktopCardView.leadingAnchor.constraint(
                greaterThanOrEqualTo: desktopOverlayView.leadingAnchor,
                constant: CGFloat(ShinSpacing.xl)
            ),
            desktopCardView.trailingAnchor.constraint(
                lessThanOrEqualTo: desktopOverlayView.trailingAnchor,
                constant: -CGFloat(ShinSpacing.xl)
            ),
            desktopCardView.widthAnchor.constraint(lessThanOrEqualToConstant: 340),

            stack.topAnchor.constraint(equalTo: desktopCardView.topAnchor, constant: CGFloat(ShinSpacing.xl)),
            stack.bottomAnchor.constraint(equalTo: desktopCardView.bottomAnchor, constant: -CGFloat(ShinSpacing.xl)),
            stack.leadingAnchor.constraint(equalTo: desktopCardView.leadingAnchor, constant: CGFloat(ShinSpacing.lg)),
            stack.trailingAnchor.constraint(equalTo: desktopCardView.trailingAnchor, constant: -CGFloat(ShinSpacing.lg))
        ])
    }

    private func buildConnectingState() {
        connectingScrollView.accessibilityIdentifier = "screen.connecting"
        configureCenteredScrollContainer(connectingScrollView)

        connectingBadge = ShinSourceBadge(theme: theme, text: L10n.Screen.title)
        connectingSpinner.hidesWhenStopped = false
        connectingSpinner.startAnimating()

        connectingTitleLabel.accessibilityIdentifier = "screen.connecting.title"
        connectingTitleLabel.textAlignment = .center
        connectingTitleLabel.numberOfLines = 0

        connectingStageLabel.accessibilityIdentifier = "screen.connecting.stage"
        connectingStageLabel.textAlignment = .center
        connectingStageLabel.numberOfLines = 0

        connectingCancelButton = ShinGlassButton(
            theme: theme,
            title: L10n.Common.cancel,
            prominent: false,
            environment: glassEnvironment
        ) { [weak self] in
            self?.controller.close()
        }
        connectingCancelButton.accessibilityIdentifier = "screen.connecting.cancel"

        let stack = UIStackView(arrangedSubviews: [
            connectingBadge,
            connectingSpinner,
            connectingTitleLabel,
            connectingStageLabel,
            connectingCancelButton
        ])
        stack.axis = .vertical
        stack.alignment = .center
        stack.spacing = CGFloat(ShinSpacing.md)
        stack.setCustomSpacing(CGFloat(ShinSpacing.lg), after: connectingBadge)
        stack.setCustomSpacing(CGFloat(ShinSpacing.xl), after: connectingStageLabel)
        embedCenteredStack(stack, in: connectingScrollView)
    }

    private func buildErrorState() {
        errorScrollView.accessibilityIdentifier = "screen.error"
        configureCenteredScrollContainer(errorScrollView)

        errorCardView.translatesAutoresizingMaskIntoConstraints = false
        errorCardView.layer.cornerRadius = ShinRadius.cardContinuous
        errorCardView.layer.cornerCurve = .continuous

        let symbolConfig = UIImage.SymbolConfiguration(pointSize: 28, weight: .regular)
        errorIconView.image = UIImage(systemName: "exclamationmark.triangle", withConfiguration: symbolConfig)
        errorIconView.contentMode = .scaleAspectFit
        errorIconView.translatesAutoresizingMaskIntoConstraints = false
        errorIconView.widthAnchor.constraint(equalToConstant: 32).isActive = true
        errorIconView.heightAnchor.constraint(equalToConstant: 32).isActive = true

        errorTitleLabel.accessibilityIdentifier = "screen.error.title"
        errorTitleLabel.textAlignment = .center
        errorTitleLabel.numberOfLines = 0

        errorMessageLabel.accessibilityIdentifier = "screen.error.message"
        errorMessageLabel.textAlignment = .center
        errorMessageLabel.numberOfLines = 0

        errorReconnectButton = ShinGlassButton(
            theme: theme,
            title: L10n.Common.reconnect,
            systemImage: "arrow.clockwise",
            prominent: true,
            environment: glassEnvironment
        ) { [weak self] in
            self?.controller.reconnect()
        }
        errorReconnectButton.accessibilityIdentifier = "screen.error.reconnect"

        let cardStack = UIStackView(arrangedSubviews: [
            errorIconView,
            errorTitleLabel,
            errorMessageLabel,
            errorReconnectButton
        ])
        cardStack.axis = .vertical
        cardStack.alignment = .center
        cardStack.spacing = CGFloat(ShinSpacing.sm)
        cardStack.setCustomSpacing(CGFloat(ShinSpacing.md), after: errorIconView)
        cardStack.setCustomSpacing(CGFloat(ShinSpacing.xl), after: errorMessageLabel)
        cardStack.translatesAutoresizingMaskIntoConstraints = false
        errorCardView.addSubview(cardStack)

        NSLayoutConstraint.activate([
            errorReconnectButton.widthAnchor.constraint(equalTo: cardStack.widthAnchor),
            cardStack.topAnchor.constraint(equalTo: errorCardView.topAnchor, constant: CGFloat(ShinSpacing.xl)),
            cardStack.bottomAnchor.constraint(equalTo: errorCardView.bottomAnchor, constant: -CGFloat(ShinSpacing.xl)),
            cardStack.leadingAnchor.constraint(equalTo: errorCardView.leadingAnchor, constant: CGFloat(ShinSpacing.lg)),
            cardStack.trailingAnchor.constraint(equalTo: errorCardView.trailingAnchor, constant: -CGFloat(ShinSpacing.lg))
        ])

        let wrapper = UIStackView(arrangedSubviews: [errorCardView])
        wrapper.axis = .vertical
        wrapper.alignment = .fill
        embedCenteredStack(wrapper, in: errorScrollView)
    }

    private func buildSetupState() {
        setupScrollView.accessibilityIdentifier = "screen.setup.container"
        configureCenteredScrollContainer(setupScrollView)
        setupScrollView.isHidden = true

        setupCardView = ScreenSetupCardView(theme: theme, glassEnvironment: glassEnvironment)
        setupCardView.isHidden = true
        setupCardView.onPrimary = { [weak self] in self?.startSetup() }
        setupCardView.onOpenSettings = { [weak self] in self?.setupCoordinator?.openSettingsAgain() }
        setupCardView.onCheckAgain = { [weak self] in self?.setupCoordinator?.checkAgain() }

        let preferredWidth = setupCardView.widthAnchor.constraint(equalToConstant: 360)
        preferredWidth.priority = UILayoutPriority(999)
        preferredWidth.isActive = true
        let wrapper = UIStackView(arrangedSubviews: [setupCardView])
        wrapper.axis = .vertical
        wrapper.alignment = .fill
        embedCenteredStack(wrapper, in: setupScrollView)
    }

    private var resolvedSetupPlatform: ScreenHostPlatform {
        setupHostPlatform ?? controller.platform
    }

    private func refreshSetupCard() {
        guard isViewLoaded, let requirement = shownSetup else { return }
        let coordinator = setupCoordinator
        let platform = resolvedSetupPlatform
        let content = ScreenSetupCardContent(
            hostName: controller.serverName,
            platform: platform,
            requirement: requirement,
            phase: coordinator?.phase ?? .idle,
            hook: coordinator?.stepState(.hook) ?? .pending,
            app: coordinator?.stepState(.app) ?? .pending,
            permission: coordinator?.stepState(.permission) ?? .pending,
            showsPermissionStep: coordinator?.showsPermissionStep ?? (platform == .macOS || platform == .linux)
        )
        setupCardView.update(theme: theme, category: traitCollection.preferredContentSizeCategory, content: content)
        view.setNeedsLayout()
    }

    private func showSetup(_ requirement: ScreenSetupRequirement) {
        if shownSetup != requirement {
            dropSetup()
            shownSetup = requirement
        }
        errorScrollView.isHidden = true
        setupScrollView.isHidden = false
        setupCardView.isHidden = false
        refreshSetupCard()
    }

    private func dropSetup() {
        setupCoordinator?.onChange = nil
        setupCoordinator?.cancel()
        setupCoordinator = nil
        shownSetup = nil
    }

    private func startSetup() {
        guard let requirement = shownSetup else { return }
        guard let makeOnboarding else {
            if let onShowHostStatus {
                onShowHostStatus()
            } else {
                _ = presentHostStatusSheet()
            }
            return
        }
        setupCoordinator?.cancel()
        let coordinator = makeOnboarding(requirement) { [weak self] in
            self?.controller.connect()
        }
        coordinator.onChange = { [weak self] in self?.refreshSetupCard() }
        coordinator.applyLifecyclePhase(lastLifecyclePhase)
        setupCoordinator = coordinator
        coordinator.start()
    }

    override public func viewDidDisappear(_ animated: Bool) {
        super.viewDidDisappear(animated)
        if isBeingDismissed || isMovingFromParent || navigationController?.isBeingDismissed == true {
            setupCoordinator?.cancel()
        }
    }

    private func buildClosedState() {
        closedScrollView.accessibilityIdentifier = "screen.closed"
        configureCenteredScrollContainer(closedScrollView)

        closedBadge = ShinSourceBadge(theme: theme, text: L10n.Screen.title)

        closedTitleLabel.accessibilityIdentifier = "screen.closed.title"
        closedTitleLabel.textAlignment = .center
        closedTitleLabel.numberOfLines = 0

        closedSubtitleLabel.accessibilityIdentifier = "screen.closed.subtitle"
        closedSubtitleLabel.textAlignment = .center
        closedSubtitleLabel.numberOfLines = 0
        closedSubtitleLabel.text = L10n.Screen.closedSubtitle

        closedConnectButton = ShinGlassButton(
            theme: theme,
            title: L10n.Common.connect,
            prominent: true,
            environment: glassEnvironment
        ) { [weak self] in
            self?.controller.connect()
        }
        closedConnectButton.accessibilityIdentifier = "screen.closed.connect"

        let stack = UIStackView(arrangedSubviews: [
            closedBadge,
            closedTitleLabel,
            closedSubtitleLabel,
            closedConnectButton
        ])
        stack.axis = .vertical
        stack.alignment = .center
        stack.spacing = CGFloat(ShinSpacing.sm)
        stack.setCustomSpacing(CGFloat(ShinSpacing.lg), after: closedBadge)
        stack.setCustomSpacing(CGFloat(ShinSpacing.xl), after: closedSubtitleLabel)
        NSLayoutConstraint.activate([
            closedConnectButton.widthAnchor.constraint(greaterThanOrEqualToConstant: 180)
        ])
        embedCenteredStack(stack, in: closedScrollView)
    }

    private func configureCenteredScrollContainer(_ scrollView: UIScrollView) {
        scrollView.translatesAutoresizingMaskIntoConstraints = false
        scrollView.showsVerticalScrollIndicator = false
        scrollView.alwaysBounceVertical = false
        view.addSubview(scrollView)
        NSLayoutConstraint.activate([
            scrollView.leadingAnchor.constraint(equalTo: view.safeAreaLayoutGuide.leadingAnchor),
            scrollView.trailingAnchor.constraint(equalTo: view.safeAreaLayoutGuide.trailingAnchor),
            scrollView.topAnchor.constraint(equalTo: view.safeAreaLayoutGuide.topAnchor),
            scrollView.bottomAnchor.constraint(equalTo: view.safeAreaLayoutGuide.bottomAnchor)
        ])
    }

    private func embedCenteredStack(_ stack: UIStackView, in scrollView: UIScrollView) {
        let holder = UIView()
        holder.translatesAutoresizingMaskIntoConstraints = false
        scrollView.addSubview(holder)

        stack.translatesAutoresizingMaskIntoConstraints = false
        holder.addSubview(stack)

        let minHeight = holder.heightAnchor.constraint(equalTo: scrollView.frameLayoutGuide.heightAnchor)
        minHeight.priority = .defaultHigh

        let centerY = stack.centerYAnchor.constraint(equalTo: holder.centerYAnchor)
        centerY.priority = .defaultHigh

        let maxW = stack.widthAnchor.constraint(lessThanOrEqualToConstant: 360)
        let fillW = stack.widthAnchor.constraint(
            equalTo: holder.widthAnchor,
            constant: -CGFloat(ShinSpacing.xl * 2)
        )
        fillW.priority = .defaultHigh

        NSLayoutConstraint.activate([
            holder.leadingAnchor.constraint(equalTo: scrollView.contentLayoutGuide.leadingAnchor),
            holder.trailingAnchor.constraint(equalTo: scrollView.contentLayoutGuide.trailingAnchor),
            holder.topAnchor.constraint(equalTo: scrollView.contentLayoutGuide.topAnchor),
            holder.bottomAnchor.constraint(equalTo: scrollView.contentLayoutGuide.bottomAnchor),
            holder.widthAnchor.constraint(equalTo: scrollView.frameLayoutGuide.widthAnchor),
            minHeight,

            stack.centerXAnchor.constraint(equalTo: holder.centerXAnchor),
            centerY,
            stack.topAnchor.constraint(greaterThanOrEqualTo: holder.topAnchor, constant: CGFloat(ShinSpacing.xl)),
            stack.bottomAnchor.constraint(lessThanOrEqualTo: holder.bottomAnchor, constant: -CGFloat(ShinSpacing.xl)),
            stack.leadingAnchor.constraint(greaterThanOrEqualTo: holder.leadingAnchor, constant: CGFloat(ShinSpacing.lg)),
            stack.trailingAnchor.constraint(lessThanOrEqualTo: holder.trailingAnchor, constant: -CGFloat(ShinSpacing.lg)),
            maxW,
            fillW
        ])
    }

    /// MARK: - Theme, Typography & State Sync

    private func refreshTypographyAndTheme() {
        let category = traitCollection.preferredContentSizeCategory
        view.backgroundColor = theme.canvas.uiColor

        hudLabel.font = ShinTypography.font(for: .monoMeta, category: category)
        hudLabel.textColor = theme.text.uiColor

        inputBlockedIcon.tintColor = theme.warning.uiColor
        inputBlockedLabel.font = ShinTypography.font(for: .footnote, category: category)
        inputBlockedLabel.textColor = theme.text.uiColor

        desktopOverlayView.backgroundColor = theme.canvas.withAlpha(0.86).uiColor
        desktopCardView.backgroundColor = theme.raised.uiColor
        desktopCardView.layer.borderWidth = theme.isDark ? 0 : 0.5
        desktopCardView.layer.borderColor = theme.cardBorder.uiColor.cgColor
        desktopIconView.tintColor = theme.textSecondary.uiColor
        desktopTitleLabel.font = ShinTypography.font(for: .headline, category: category)
        desktopTitleLabel.textColor = theme.text.uiColor
        desktopBodyLabel.font = ShinTypography.font(for: .subheadline, category: category)
        desktopBodyLabel.textColor = theme.textSecondary.uiColor

        connectingBadge.backgroundColor = theme.accentSubtle.uiColor
        connectingBadge.textLabel.textColor = theme.text.uiColor
        connectingSpinner.color = theme.textSecondary.uiColor
        connectingTitleLabel.font = ShinTypography.font(for: .headline, category: category)
        connectingTitleLabel.textColor = theme.text.uiColor
        connectingStageLabel.font = ShinTypography.font(for: .subheadline, category: category)
        connectingStageLabel.textColor = theme.textSecondary.uiColor
        connectingCancelButton.setContentSizeCategory(category)

        errorCardView.backgroundColor = theme.raised.uiColor
        errorCardView.layer.borderWidth = theme.isDark ? 0 : 0.5
        errorCardView.layer.borderColor = theme.cardBorder.uiColor.cgColor
        errorIconView.tintColor = theme.danger.uiColor
        errorTitleLabel.font = ShinTypography.font(for: .headline, category: category)
        errorTitleLabel.textColor = theme.text.uiColor
        errorMessageLabel.font = ShinTypography.font(for: .subheadline, category: category)
        errorMessageLabel.textColor = theme.textSecondary.uiColor
        errorReconnectButton.setContentSizeCategory(category)
        refreshSetupCard()

        closedBadge.backgroundColor = theme.accentSubtle.uiColor
        closedBadge.textLabel.textColor = theme.text.uiColor
        closedTitleLabel.font = ShinTypography.font(for: .headline, category: category)
        closedTitleLabel.textColor = theme.text.uiColor
        closedSubtitleLabel.font = ShinTypography.font(for: .subheadline, category: category)
        closedSubtitleLabel.textColor = theme.textSecondary.uiColor
        closedConnectButton.setContentSizeCategory(category)

        rebuildThemedButtonsIfNeeded()
        keyStripView.setContentSizeCategory(category)
        controlsToolbarView.setContentSizeCategory(category)
        keyStripView.syncModifiers(controlsController.stickyModifiers)
        controlsToolbarView.syncState(zoom: videoView.viewport.zoom)
    }

    private func rebuildThemedButtonsIfNeeded() {
        guard connectingCancelButton.componentTheme != theme else { return }
        let category = traitCollection.preferredContentSizeCategory

        let definitions: [(ShinGlassButton, String, String?, Bool, String, () -> Void)] = [
            (
                connectingCancelButton,
                L10n.Common.cancel,
                nil,
                false,
                "screen.connecting.cancel",
                { [weak self] in self?.controller.close() }
            ),
            (
                errorReconnectButton,
                L10n.Common.reconnect,
                "arrow.clockwise",
                true,
                "screen.error.reconnect",
                { [weak self] in self?.controller.reconnect() }
            ),
            (
                closedConnectButton,
                L10n.Common.connect,
                nil,
                true,
                "screen.closed.connect",
                { [weak self] in self?.controller.connect() }
            )
        ]
        for (oldBtn, title, symbol, prominent, id, action) in definitions {
            guard let stack = oldBtn.superview as? UIStackView,
                  let idx = stack.arrangedSubviews.firstIndex(of: oldBtn) else { continue }
            let replacement = ShinGlassButton(
                theme: theme,
                title: title,
                systemImage: symbol,
                prominent: prominent,
                environment: glassEnvironment,
                onTap: action
            )
            replacement.accessibilityIdentifier = id
            replacement.setContentSizeCategory(category)
            stack.removeArrangedSubview(oldBtn)
            oldBtn.removeFromSuperview()
            stack.insertArrangedSubview(replacement, at: idx)
            switch id {
            case "screen.connecting.cancel":
                connectingCancelButton = replacement
            case "screen.error.reconnect":
                errorReconnectButton = replacement
                replacement.widthAnchor.constraint(equalTo: stack.widthAnchor).isActive = true
            case "screen.closed.connect":
                closedConnectButton = replacement
                replacement.widthAnchor.constraint(greaterThanOrEqualToConstant: 180).isActive = true
            default:
                break
            }
        }
    }

    /// Fast frame path (`#855` P0-1): update the video presenter only. No cursor, no toolbar reconfigure, no
    /// `setNeedsLayout()`. `syncConnectedOverlays()` runs only when the fitted frame size changed.
    private func applyVideoFrame(_ frame: ScreenPixelFrame, backdrop: ScreenPixelFrame?) {
        guard isViewLoaded, controller.state == .connected || controller.state == .paused else { return }
        if videoView.isHidden { videoView.isHidden = false }
        let sizeChanged = videoView.viewport.frameSize != controller.frameSize
        videoView.presentFrame(
            frame: frame,
            backdrop: backdrop,
            region: controller.activeRegion,
            frameSize: controller.frameSize
        )
        if sizeChanged {
            _ = gestureEngine.resize(view: videoStageView.bounds.size, frame: controller.frameSize)
            syncConnectedOverlays()
            videoView.syncCursor(effectiveCursorState(), force: true)
        }
    }

    /// Fast cursor path (`#855` P0-1): reposition the overlay only.
    private func applyCursorUpdate() {
        guard isViewLoaded, controller.state == .connected || controller.state == .paused else { return }
        videoView.syncCursor(effectiveCursorState())
    }

    private func syncFromController() {
        guard isViewLoaded else { return }

        setupScrollView.isHidden = true
        setupCardView.isHidden = true
        isHoldingFrameForReconnect = false
        if case .reconnecting = controller.state {} else {
            reconnectHoldExpired = false
            reconnectHoldTimer?.cancel()
            reconnectHoldTimer = nil
        }
        if videoView.alpha != 1 { videoView.alpha = 1 }
        var failureHasSetup = false
        if case let .failed(failure) = controller.state { failureHasSetup = failure.setup != nil }
        if !failureHasSetup { dropSetup() }

        switch controller.state {
        case let .connecting(stage):
            videoView.isHidden = true
            touchSurfaceView.isHidden = true
            magnifierLensView.isHidden = true
            hudCapsule.isHidden = true
            controlsStackView.isHidden = true
            desktopOverlayView.isHidden = true
            inputBlockedCapsule.isHidden = true
            errorScrollView.isHidden = true
            closedScrollView.isHidden = true
            connectingScrollView.isHidden = false
            connectingSpinner.startAnimating()
            connectingTitleLabel.text = L10n.Screen.connectingTo(controller.serverName)
            connectingStageLabel.text = stage.progressDescription

        case let .reconnecting(attempt, _) where attempt <= 1 && controller.isAutomaticRetry
            && controller.currentFrame != nil && !reconnectHoldExpired:
            // OD-7: a brief automatic retry keeps the last picture, dimmed, under a compact HUD (no blank page).
            isHoldingFrameForReconnect = true
            armReconnectHoldLimit()
            resetActiveGestureState()
            connectingScrollView.isHidden = true
            connectingSpinner.stopAnimating()
            errorScrollView.isHidden = true
            closedScrollView.isHidden = true
            touchSurfaceView.isHidden = true
            magnifierLensView.isHidden = true
            controlsStackView.isHidden = true
            desktopOverlayView.isHidden = true
            inputBlockedCapsule.isHidden = true
            videoView.isHidden = false
            videoView.alpha = Self.reconnectHoldAlpha
            hudCapsule.isHidden = false
            hudDotView.backgroundColor = theme.textSecondary.uiColor
            hudLabel.text = Self.hudLineText(L10n.Screen.hudReconnecting)

        case let .reconnecting(attempt, stage):
            videoView.isHidden = true
            touchSurfaceView.isHidden = true
            magnifierLensView.isHidden = true
            hudCapsule.isHidden = true
            controlsStackView.isHidden = true
            desktopOverlayView.isHidden = true
            inputBlockedCapsule.isHidden = true
            errorScrollView.isHidden = true
            closedScrollView.isHidden = true
            connectingScrollView.isHidden = false
            connectingSpinner.startAnimating()
            connectingTitleLabel.text = attempt > 1
                ? L10n.Screen.reconnectingAttempt(controller.serverName, attempt)
                : L10n.Screen.reconnectingTo(controller.serverName)
            connectingStageLabel.text = stage.progressDescription

        case .connected, .paused:
            connectingScrollView.isHidden = true
            connectingSpinner.stopAnimating()
            errorScrollView.isHidden = true
            closedScrollView.isHidden = true
            videoView.isHidden = false
            if controller.frameSize.width > 0 && controller.frameSize.height > 0 {
                _ = gestureEngine.resize(view: videoStageView.bounds.size, frame: controller.frameSize)
            }
            videoView.present(
                frame: controller.currentFrame,
                backdrop: controller.backdropFrame,
                region: controller.activeRegion,
                frameSize: controller.frameSize,
                cursor: effectiveCursorState()
            )
            syncConnectedOverlays()
            syncCaretAutoLiftIfNeeded()

        case let .failed(failure):
            resetActiveGestureState()
            connectingScrollView.isHidden = true
            connectingSpinner.stopAnimating()
            videoView.isHidden = true
            touchSurfaceView.isHidden = true
            magnifierLensView.isHidden = true
            hudCapsule.isHidden = true
            controlsStackView.isHidden = true
            desktopOverlayView.isHidden = true
            inputBlockedCapsule.isHidden = true
            closedScrollView.isHidden = true
            if let setup = failure.setup {
                showSetup(setup)
                break
            }
            errorScrollView.isHidden = false
            errorTitleLabel.text = failure.reason == .stalled
                ? L10n.Screen.timedOut
                : L10n.Screen.disconnectedFrom(controller.serverName)
            errorMessageLabel.text = failure.message

        case .closed:
            resetActiveGestureState()
            connectingScrollView.isHidden = true
            connectingSpinner.stopAnimating()
            videoView.isHidden = true
            touchSurfaceView.isHidden = true
            magnifierLensView.isHidden = true
            hudCapsule.isHidden = true
            controlsStackView.isHidden = true
            desktopOverlayView.isHidden = true
            inputBlockedCapsule.isHidden = true
            errorScrollView.isHidden = true
            closedScrollView.isHidden = false
            closedTitleLabel.text = L10n.Screen.disconnectedFromPeriod(controller.serverName)
        }

        if controller.state != .connected && controller.state != .paused {
            endKeyboardSession()
        }
        view.setNeedsLayout()
    }

    private func armReconnectHoldLimit() {
        guard reconnectHoldTimer == nil else { return }
        let item = DispatchWorkItem { [weak self] in
            guard let self, self.isHoldingFrameForReconnect else { return }
            self.reconnectHoldExpired = true
            self.reconnectHoldTimer = nil
            self.syncFromController()
        }
        reconnectHoldTimer = item
        DispatchQueue.main.asyncAfter(deadline: .now() + reconnectHoldLimit, execute: item)
    }

    private func resetActiveGestureState() {
        gestureTimerTask?.cancel()
        let nowMicros = Int64(ProcessInfo.processInfo.systemUptime * 1_000_000.0)
        _ = gestureEngine.reset(nowMicros: nowMicros)
        activeClickModifiers.removeAll()
        lastSentButtons = 0
    }

    private func syncFloatingControlsVisibility() {
        let isLiveDesktop = (controller.state == .connected || controller.state == .paused)
            && controller.desktopState == .active
        controlsStackView.isHidden = !isLiveDesktop
        touchSurfaceView.isHidden = !isLiveDesktop
        keyStripView.isHidden = !isLiveDesktop || controlsController.isCollapsed || !controlsController.isKeyStripVisible
        controlsStackView.alignment = controlsController.isCollapsed ? .center : .fill
        controlsFillWidthConstraint?.isActive = !controlsController.isCollapsed
    }

    private func syncConnectedOverlays() {
        switch controller.desktopState {
        case .active:
            desktopOverlayView.isHidden = true
        case .locked:
            resetActiveGestureState()
            desktopOverlayView.isHidden = false
            desktopIconView.image = UIImage(systemName: "lock.fill")
            desktopTitleLabel.text = L10n.Screen.locked
            desktopBodyLabel.text = L10n.Screen.unlockToContinue
        case .secure:
            resetActiveGestureState()
            desktopOverlayView.isHidden = false
            desktopIconView.image = UIImage(systemName: "exclamationmark.shield.fill")
            desktopTitleLabel.text = L10n.Screen.secureScreen
            desktopBodyLabel.text = L10n.Screen.systemPrompt
        }

        syncFloatingControlsVisibility()

        if controller.isInputBlocked && controller.desktopState == .active {
            inputBlockedCapsule.isHidden = false
            inputBlockedLabel.text = controller.platform.inputBlockedMessage
        } else {
            inputBlockedCapsule.isHidden = true
        }

        let showHUD = controller.desktopState == .active
        hudCapsule.isHidden = !showHUD
        if showHUD {
            let qualityLabel = controller.qualityChoice != .auto
                ? controller.qualityChoice.label
                : (controller.appliedQualityLimits?.effectivePreset.label ?? controller.qualityPreset.label)
            let isDataSaver = controller.appliedQualityLimits?.effectivePreset == .dataSaver
            hudDotView.backgroundColor = (isDataSaver ? theme.warning : theme.success).uiColor
            let text: String
            if controller.state == .paused {
                text = L10n.Screen.hudPaused(controller.serverName)
            } else if controller.activeRegion != nil {
                text = L10n.Screen.hudRegion(controller.serverName, qualityLabel)
            } else if controller.frameSize.width > 0 {
                let w = Int(controller.frameSize.width)
                let h = Int(controller.frameSize.height)
                text = "\(controller.serverName) · \(w)×\(h) · \(qualityLabel)"
            } else {
                text = "\(controller.serverName) · \(qualityLabel)"
            }
            hudLabel.text = Self.hudLineText(text)
        }
    }
}
// MARK: - Soft keyboard, IME, hardware keys, caret auto-lift (L1-C)

extension ScreenViewController {
    private var isLiveDesktopForInput: Bool {
        (controller.state == .connected || controller.state == .paused) && controller.desktopState == .active
    }

    func wireKeyboardInput() {
        keyboardBridgeView.onCommitText = { [weak self] text in
            self?.handleCommittedText(text)
        }
        keyboardBridgeView.onDeleteBackward = { [weak self] in
            self?.handleBackspace()
        }
        keyboardBridgeView.onPresses = { [weak self] presses, began in
            guard let self else { return presses }
            return self.handleHardwarePresses(presses, began: began)
        }
        // Selector observers are removed automatically when the controller deallocates (no retain).
        NotificationCenter.default.addObserver(
            self,
            selector: #selector(handleKeyboardWillShow(_:)),
            name: UIResponder.keyboardWillShowNotification,
            object: nil
        )
        NotificationCenter.default.addObserver(
            self,
            selector: #selector(handleKeyboardWillHide(_:)),
            name: UIResponder.keyboardWillHideNotification,
            object: nil
        )
    }

    /// The toolbar keyboard button (and the three-finger gesture) toggle the key strip; the soft keyboard follows.
    func syncSoftKeyboardRequest() {
        let wanted = controlsController.isKeyStripVisible && isLiveDesktopForInput
        guard wanted != isSoftKeyboardRequested else { return }
        isSoftKeyboardRequested = wanted
        if wanted {
            keyboardBridgeView.becomeFirstResponder()
        } else {
            keyboardBridgeView.cancelComposition()
            if keyboardBridgeView.isFirstResponder {
                keyboardBridgeView.resignFirstResponder()
            }
        }
    }

    /// Ends typing when the session stops being live or the screen goes away.
    func endKeyboardSession() {
        guard isSoftKeyboardRequested || isKeyboardOverlapActive || !activeHardwareChords.isEmpty
            || controlsController.isKeyStripVisible else { return }
        activeHardwareChords.removeAll()
        if controlsController.isKeyStripVisible {
            controlsController.setKeyStripVisible(false)
        }
        isSoftKeyboardRequested = false
        keyboardBridgeView.cancelComposition()
        if keyboardBridgeView.isFirstResponder {
            keyboardBridgeView.resignFirstResponder()
        }
        if isKeyboardOverlapActive {
            endKeyboardOverlap()
        }
    }

    // MARK: Committed text and sticky modifiers

    private func consumeStickyModifiers() -> [UInt32] {
        let held = controlsController.stickyModifiers.activeModifiers
        for key in ScreenSpecialKey.allCases where key.isModifier {
            if controlsController.stickyModifiers.state(of: key.keysym) == .once {
                // Tapping a `.once` modifier turns it off; `.locked` modifiers stay active.
                controlsController.tapSpecialKey(key)
            }
        }
        return held
    }

    private func handleCommittedText(_ text: String) {
        let held = controlsController.stickyModifiers.activeModifiers
        let routed = ScreenTypedInputRouter.route(committed: text, modifiers: held)
        if routed.usesModifiers {
            _ = consumeStickyModifiers()
        }
        for input in routed.inputs {
            switch input {
            case let .text(piece):
                controller.sendText(piece)
            case let .keys(events):
                for event in events {
                    controller.sendKey(keysym: event.keysym, down: event.down)
                }
            }
        }
    }

    private func handleBackspace() {
        let mods = consumeStickyModifiers()
        for event in ScreenTypedInputRouter.backspace(modifiers: mods) {
            controller.sendKey(keysym: event.keysym, down: event.down)
        }
    }

    // MARK: Hardware keys

    /// Sends chords for mapped presses and returns the presses left for the text system / next responder.
    func handleHardwarePresses(_ presses: Set<UIPress>, began: Bool) -> Set<UIPress> {
        var rest = Set<UIPress>()
        for press in presses {
            guard let key = press.key else {
                rest.insert(press)
                continue
            }
            let code = key.keyCode.rawValue
            if began {
                guard isLiveDesktopForInput, !keyboardBridgeView.hasMarkedText,
                      let chord = ScreenHardwareKeyMapper.chord(
                          keyCode: key.keyCode,
                          charactersIgnoringModifiers: key.charactersIgnoringModifiers,
                          modifierFlags: key.modifierFlags
                      ) else {
                    rest.insert(press)
                    continue
                }
                if let stale = activeHardwareChords.removeValue(forKey: code) {
                    sendKeyEvents(stale.upEvents)
                }
                activeHardwareChords[code] = chord
                sendKeyEvents(chord.downEvents)
            } else if let chord = activeHardwareChords.removeValue(forKey: code) {
                sendKeyEvents(chord.upEvents)
            } else {
                rest.insert(press)
            }
        }
        return rest
    }

    private func sendKeyEvents(_ events: [ScreenKeyEvent]) {
        for event in events {
            controller.sendKey(keysym: event.keysym, down: event.down)
        }
    }

    // MARK: Keyboard overlap + caret auto-lift

    @objc private func handleKeyboardWillShow(_ note: Notification) {
        guard isViewLoaded,
              let value = note.userInfo?[UIResponder.keyboardFrameEndUserInfoKey] as? NSValue else { return }
        keyboardAnimationDuration = (note.userInfo?[UIResponder.keyboardAnimationDurationUserInfoKey] as? NSNumber)?
            .doubleValue ?? 0.25
        let frame = keyboardFrameInView(value.cgRectValue)
        let overlap = view.bounds.intersection(frame)
        guard !overlap.isNull, overlap.height > 0 else {
            if isKeyboardOverlapActive { endKeyboardOverlap() }
            return
        }
        keyboardTopInView = overlap.minY
        if !isKeyboardOverlapActive {
            isKeyboardOverlapActive = true
            viewportBeforeKeyboard = gestureEngine.viewport
            caretMovedViewport = false
            lastLiftedCaret = nil
            controller.setCaretWatch(true)
        }
        if let caret = controller.caret {
            applyCaretAutoLift(caret)
        }
    }

    @objc private func handleKeyboardWillHide(_ note: Notification) {
        keyboardAnimationDuration = (note.userInfo?[UIResponder.keyboardAnimationDurationUserInfoKey] as? NSNumber)?
            .doubleValue ?? 0.25
        guard isKeyboardOverlapActive else { return }
        endKeyboardOverlap()
    }

    private func keyboardFrameInView(_ frame: CGRect) -> CGRect {
        guard let window = view.window else { return frame }
        return view.convert(frame, from: window.screen.coordinateSpace)
    }

    private func endKeyboardOverlap() {
        isKeyboardOverlapActive = false
        keyboardTopInView = nil
        lastLiftedCaret = nil
        controller.setCaretWatch(false)
        setCaretLift(0)
        if caretMovedViewport, let saved = viewportBeforeKeyboard {
            restoreViewport(saved)
        }
        caretMovedViewport = false
        viewportBeforeKeyboard = nil
    }

    /// Cheap per-notification check: only a changed caret while the keyboard is up does any work.
    func syncCaretAutoLiftIfNeeded() {
        guard isKeyboardOverlapActive, let caret = controller.caret, caret != lastLiftedCaret else { return }
        applyCaretAutoLift(caret)
    }

    /// Zoom to a readable caret (`>= 9 pt`, at least 1.5x), pan it `>= 24 pt` above the keyboard and controls, and
    /// lift the picture by whatever overlap the pan could not clear at the content edge.
    private func applyCaretAutoLift(_ caret: ScreenCaretState) {
        lastLiftedCaret = caret
        guard let keyboardTop = keyboardTopInView, caret.rect.height > 0 else { return }
        gestureEngine.syncViewport(videoView.viewport)
        let nowMicros = Int64(ProcessInfo.processInfo.systemUptime * 1_000_000.0)
        var moved = false

        var viewport = gestureEngine.viewport
        guard viewport.frameSize.width > 0, viewport.frameSize.height > 0 else { return }
        if caret.rect.height * viewport.scale < Self.caretMinimumHeight {
            let readable = Self.caretMinimumHeight / (caret.rect.height * viewport.fitScale) * 1.001
            let target = min(ScreenViewport.maxZoom, max(viewport.zoom, Self.caretMinimumZoom, readable))
            if target > viewport.zoom + 0.001 {
                let caretInView = viewport.regionRectInView(caret.rect)
                let focal = CGPoint(x: caretInView.midX, y: caretInView.midY)
                applyGestureOutputs(gestureEngine.pinch(factor: target / viewport.zoom, focal: focal, nowMicros: nowMicros))
                moved = true
            }
        }

        let stageTop = videoStageView.frame.minY
        var obstruction = keyboardTop
        if !controlsStackView.isHidden, controlsStackView.frame.height > 0 {
            obstruction = min(obstruction, controlsStackView.frame.minY)
        }
        let limitBottom = obstruction - stageTop - Self.caretKeyboardGap
        let limitTop = CGFloat(ShinSpacing.sm)
        let width = videoStageView.bounds.width

        viewport = gestureEngine.viewport
        var rect = viewport.regionRectInView(caret.rect)
        var delta = CGPoint.zero
        if rect.maxY > limitBottom { delta.y = limitBottom - rect.maxY }
        if rect.minY + delta.y < limitTop { delta.y = limitTop - rect.minY }
        if rect.minX < Self.caretKeyboardGap { delta.x = Self.caretKeyboardGap - rect.minX }
        if rect.maxX > width - Self.caretKeyboardGap { delta.x = width - Self.caretKeyboardGap - rect.maxX }
        if delta != .zero {
            let before = viewport.frameRect.origin
            applyGestureOutputs(gestureEngine.pan(delta, nowMicros: nowMicros))
            if gestureEngine.viewport.frameRect.origin != before { moved = true }
            viewport = gestureEngine.viewport
            rect = viewport.regionRectInView(caret.rect)
        }
        if moved {
            caretMovedViewport = true
            scheduleGestureTickIfNeeded()
        }

        // Edge-clamped: lift the picture by the remaining overlap, never pushing the caret above the top.
        var lift = max(0, rect.maxY - limitBottom)
        lift = min(lift, max(0, rect.minY - limitTop))
        setCaretLift(lift)
    }

    private func setCaretLift(_ lift: CGFloat) {
        guard abs(lift - caretLift) > 0.01 || (lift == 0 && !videoView.transform.isIdentity) else { return }
        caretLift = lift
        let transform = lift > 0 ? CGAffineTransform(translationX: 0, y: -lift) : .identity
        let apply = { [weak self] in
            guard let self else { return }
            self.videoView.transform = transform
            // The touch surface moves with the picture so touch → frame-pixel mapping stays exact.
            self.touchSurfaceView.transform = transform
        }
        if keyboardAnimationDuration > 0, !UIAccessibility.isReduceMotionEnabled, view.window != nil {
            UIView.animate(
                withDuration: keyboardAnimationDuration,
                delay: 0,
                options: [.beginFromCurrentState, .allowUserInteraction],
                animations: apply
            )
        } else {
            apply()
        }
    }

    private func restoreViewport(_ saved: ScreenViewport) {
        gestureEngine.syncViewport(videoView.viewport)
        if saved.zoom <= 1.001 {
            resetZoomToFit()
            return
        }
        let nowMicros = Int64(ProcessInfo.processInfo.systemUptime * 1_000_000.0)
        let current = gestureEngine.viewport
        if abs(current.zoom - saved.zoom) > 0.001 {
            let center = CGPoint(x: current.viewSize.width / 2, y: current.viewSize.height / 2)
            applyGestureOutputs(gestureEngine.pinch(factor: saved.zoom / current.zoom, focal: center, nowMicros: nowMicros))
        }
        let now = gestureEngine.viewport.frameRect.origin
        let target = saved.frameRect.origin
        let delta = CGPoint(x: target.x - now.x, y: target.y - now.y)
        if delta != .zero {
            applyGestureOutputs(gestureEngine.pan(delta, nowMicros: nowMicros))
        }
        scheduleGestureTickIfNeeded()
    }

    /// The caret rectangle in `view` coordinates (zoom, pan and lift applied), or `nil` without a caret.
    public func caretRectInView() -> CGRect? {
        guard isViewLoaded, let caret = controller.caret else { return nil }
        let rect = videoView.viewport.regionRectInView(caret.rect)
        return videoView.convert(rect, to: view)
    }
}
#endif
