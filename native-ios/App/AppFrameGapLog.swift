#if DEBUG
import Darwin
import Foundation
import QuartzCore
import ShinL10n
import UIKit

/// NR-HITCH round 2, Debug builds only (Release contains none of it): with the launch argument `-ShinFrameGapLog`
/// the app writes `Library/Caches/frame-gaps.log` in its data container, for `run_hitch_scene.sh`:
/// - `gap wall=<epoch s> ms=<n>`: a display-link frame interval above 25 ms (the main thread missed refreshes);
/// - `busy wall=<epoch s> ms=<n>`: one main run-loop pass that ran longer than 25 ms (`wall` = when it began);
/// - `stack wall=<epoch s> after_ms=<n>` then `  <frame>` lines: the main thread's backtrace, taken by a watchdog
///   thread (SIGUSR2) while a pass runs past 50 ms and again past 150 ms, so the log names what held the frame;
/// - `tick wall=<epoch s> frames=<n> max_ms=<n>` once a second;
/// - `touch wall=<epoch s> phase=<began|moved|ended|cancelled> y=<pt> t=<event s>`: every touch the key window
///   receives (a passive recognizer that never recognizes), to see the input the scroll view got;
/// - `scroll wall=<epoch s> y=<pt> tracking=<0|1> decel=<0|1>`: the terminal scroll view's offset on every frame
///   while it is dragged or decelerating (the view whose accessibility label is "Terminal").
final class AppFrameGapLog: NSObject {
    static let argument = "-ShinFrameGapLog"
    static let fileName = "frame-gaps.log"
    private static var shared: AppFrameGapLog?

    static func startIfRequested(_ arguments: [String] = ProcessInfo.processInfo.arguments) {
        guard shared == nil, arguments.contains(argument) else { return }
        shared = AppFrameGapLog()
    }

    private let queue = DispatchQueue(label: "net.potafree.shinphony.frame-gap-log")
    private let handle: FileHandle?
    private var link: CADisplayLink?
    private var observer: CFRunLoopObserver?
    private var lastTick: CFTimeInterval = 0
    private var secondStart: CFTimeInterval = 0
    private var framesThisSecond = 0
    private var maxThisSecond = 0.0
    private let lock = NSLock()
    /// Uptime when the current main run-loop pass began; 0 while the main thread waits.
    private var passBegan: CFTimeInterval = 0
    private var samplesThisPass = 0
    private let mainThread = pthread_self()
    private weak var touchWindow: UIWindow?
    private weak var terminalScroll: UIScrollView?
    private var lastScrollLogged: CGFloat?

    private override init() {
        let caches = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0]
        let url = caches.appendingPathComponent(Self.fileName)
        FileManager.default.createFile(atPath: url.path, contents: nil)
        handle = try? FileHandle(forWritingTo: url)
        super.init()
        write("start wall=\(Self.wall()) pid=\(getpid())")
        installSampler()
        observeMainRunLoop()
        let link = CADisplayLink(target: self, selector: #selector(tick(_:)))
        link.preferredFrameRateRange = CAFrameRateRange(minimum: 60, maximum: 120, preferred: 120)
        link.add(to: .main, forMode: .common)
        self.link = link
        startWatchdog()
    }

    private static func wall() -> String { String(format: "%.3f", Date().timeIntervalSince1970) }

    private func write(_ line: String) {
        queue.async { [handle] in handle?.write(Data((line + "\n").utf8)) }
    }

    @objc private func tick(_ link: CADisplayLink) {
        let now = link.timestamp
        if lastTick > 0 {
            let gap = (now - lastTick) * 1000
            framesThisSecond += 1
            maxThisSecond = max(maxThisSecond, gap)
            if gap > 25 { write(String(format: "gap wall=%@ ms=%.1f", Self.wall(), gap)) }
        }
        lastTick = now
        watchInputAndScroll()
        if now - secondStart >= 1 {
            if secondStart > 0 {
                write(String(format: "tick wall=%@ frames=%d max_ms=%.1f", Self.wall(), framesThisSecond, maxThisSecond))
            }
            secondStart = now
            framesThisSecond = 0
            maxThisSecond = 0
        }
    }

    private func watchInputAndScroll() {
        let windows = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.flatMap(\.windows)
        if touchWindow == nil, let key = windows.first(where: \.isKeyWindow) {
            key.addGestureRecognizer(TouchRecorder { [weak self] line in self?.write(line) })
            touchWindow = key
        }
        if terminalScroll?.window == nil {
            terminalScroll = windows.lazy.compactMap { Self.findTerminalScroll(in: $0) }.first
        }
        guard let scroll = terminalScroll else { return }
        let y = scroll.contentOffset.y
        let moving = scroll.isTracking || scroll.isDecelerating
        guard moving || (lastScrollLogged != nil && lastScrollLogged != y) else {
            lastScrollLogged = nil
            return
        }
        lastScrollLogged = y
        write(String(format: "scroll wall=%@ y=%.2f tracking=%d decel=%d", Self.wall(), y,
                     scroll.isTracking ? 1 : 0, scroll.isDecelerating ? 1 : 0))
    }

    private static func findTerminalScroll(in view: UIView) -> UIScrollView? {
        if let scroll = view as? UIScrollView, scroll.accessibilityLabel == L10n.TerminalKit.terminal { return scroll }
        for sub in view.subviews {
            if let found = findTerminalScroll(in: sub) { return found }
        }
        return nil
    }

    private func observeMainRunLoop() {
        let activities = CFRunLoopActivity.afterWaiting.rawValue | CFRunLoopActivity.beforeWaiting.rawValue
        observer = CFRunLoopObserverCreateWithHandler(nil, activities, true, 0) { [weak self] _, activity in
            guard let self else { return }
            let now = CACurrentMediaTime()
            self.lock.lock()
            let began = self.passBegan
            if activity == .afterWaiting {
                self.passBegan = now
                self.samplesThisPass = 0
            } else {
                self.passBegan = 0
            }
            self.lock.unlock()
            if activity == .beforeWaiting, began > 0, (now - began) * 1000 > 25 {
                let startedAt = Date().timeIntervalSince1970 - (now - began)
                self.write(String(format: "busy wall=%.3f ms=%.1f", startedAt, (now - began) * 1000))
            }
        }
        CFRunLoopAddObserver(CFRunLoopGetMain(), observer, .commonModes)
    }

    private func installSampler() {
        signal(SIGUSR2) { _ in
            frameGapSampleCount = backtrace(frameGapSampleFrames, Int32(frameGapSampleCapacity))
            frameGapSampleReady = 1
        }
    }

    private func startWatchdog() {
        let thread = Thread { [weak self] in
            while let self {
                usleep(5000)
                self.lock.lock()
                let began = self.passBegan
                let samples = self.samplesThisPass
                let ran = began > 0 ? (CACurrentMediaTime() - began) * 1000 : 0
                let due = (samples == 0 && ran > 50) || (samples == 1 && ran > 150)
                if due { self.samplesThisPass += 1 }
                self.lock.unlock()
                guard due else { continue }
                frameGapSampleReady = 0
                pthread_kill(self.mainThread, SIGUSR2)
                var waited = 0
                while frameGapSampleReady == 0, waited < 100 {
                    usleep(1000)
                    waited += 1
                }
                guard frameGapSampleReady == 1 else { continue }
                var lines = [String(format: "stack wall=%@ after_ms=%.0f", Self.wall(), ran)]
                if let symbols = backtrace_symbols(frameGapSampleFrames, frameGapSampleCount) {
                    for index in 0 ..< Int(frameGapSampleCount) {
                        if let symbol = symbols[index] { lines.append("  " + String(cString: symbol)) }
                    }
                    free(symbols)
                }
                self.write(lines.joined(separator: "\n"))
            }
        }
        thread.name = "frame-gap-watchdog"
        thread.qualityOfService = .userInteractive
        thread.start()
    }
}

/// Sees every touch of its window and never recognizes, so it changes nothing.
private final class TouchRecorder: UIGestureRecognizer {
    private let sink: (String) -> Void

    init(sink: @escaping (String) -> Void) {
        self.sink = sink
        super.init(target: nil, action: nil)
        cancelsTouchesInView = false
        delaysTouchesBegan = false
        delaysTouchesEnded = false
    }

    private func record(_ touches: Set<UITouch>, _ phase: String) {
        for touch in touches {
            let y = touch.location(in: view).y
            sink(String(format: "touch wall=%.3f phase=%@ y=%.1f t=%.4f", Date().timeIntervalSince1970, phase, y,
                        touch.timestamp))
        }
    }

    override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent) { record(touches, "began") }
    override func touchesMoved(_ touches: Set<UITouch>, with event: UIEvent) { record(touches, "moved") }
    override func touchesEnded(_ touches: Set<UITouch>, with event: UIEvent) {
        record(touches, "ended")
        state = .failed
    }
    override func touchesCancelled(_ touches: Set<UITouch>, with event: UIEvent) {
        record(touches, "cancelled")
        state = .failed
    }
    override func canPrevent(_ preventedGestureRecognizer: UIGestureRecognizer) -> Bool { false }
    override func canBePrevented(by preventingGestureRecognizer: UIGestureRecognizer) -> Bool { false }
}

private let frameGapSampleCapacity = 96
private nonisolated(unsafe) let frameGapSampleFrames = UnsafeMutablePointer<UnsafeMutableRawPointer?>
    .allocate(capacity: frameGapSampleCapacity)
private nonisolated(unsafe) var frameGapSampleCount: Int32 = 0
private nonisolated(unsafe) var frameGapSampleReady: Int32 = 0
#endif
