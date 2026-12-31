import UIKit
import XCTest

/// NR-HITCH (#590) B scene: five flings up through the scrollback of a bench session that prints a spinner and
/// status line every 120 ms (a Claude-Code-like live region). `run_hitch_scene.sh` records the simulator between the
/// `start` and `end` marks and runs `tool/scroll_cadence.py` on the recording (hitches must be 0).
final class HitchSceneFlingTests: M3SceneCase {
    /// 2400 lines of history with links and paths, then a two-line live region redrawn every 120 ms for 60 s.
    /// Line lengths vary (padding by i*37 mod 41), so the text is not periodic: a periodic screen makes the
    /// recording's displacement ambiguous by one line height at fling speeds.
    static let generator = "clear; for i in $(seq 2400); do printf '%s build %*s step see https://example.com/p/%s src/lib/f_%s.ts\\n' "
        + "$i $((i*37%41)) '' $i $i; done; "
        + "s='|/-\\\\'; i=0; printf '\\n'; while [ $i -lt 500 ]; do "
        + "printf '\\r\\033[1A\\033[J%s Thinking (%ss, esc to interrupt)\\n  ctx %s%% https://docs.example.com/guide/%s' "
        + "\"${s:$((i%4)):1}\" $i $((i%100)) $i; i=$((i+1)); sleep 0.12; done\n"

    override func setUp() {
        // Debug-only in-app log of main-thread frame gaps and stall stacks (AppFrameGapLog).
        // Plus the renderer's per-frame trace (os_log, category frames), read back with `log show`.
        app.launchArguments += ["-ShinFrameGapLog", "-ShinFrameTrace", "YES"]
        super.setUp()
    }

    /// A mark file holding the wall-clock time, so the script can line the in-app log up with the gestures.
    func mark(_ name: String) {
        guard let dir = ProcessInfo.processInfo.environment["SHIN_B_HITCH_MARKS"], !dir.isEmpty else { return }
        let stamp = String(format: "%.3f", Date().timeIntervalSince1970)
        try? Data(stamp.utf8).write(to: URL(fileURLWithPath: dir).appendingPathComponent(name))
    }

    func testFlingsThroughScrollbackWhileTheSessionPrints() throws {
        let session = try BHost.required("SHIN_B_SESSION")["SHIN_B_SESSION"]!
        try ensureComputer()
        openSession(session)
        type(Self.generator)
        // History first, then the spinner runs; a first swipe also lowers the keyboard (interactive dismissal).
        Thread.sleep(forTimeInterval: 4)
        terminal.swipeDown(velocity: .slow)
        Thread.sleep(forTimeInterval: 2)
        attach("hitch-before")
        mark("start")
        Thread.sleep(forTimeInterval: 1)
        // Flings 1-3: XCUITest's element swipe (resolves the terminal first, waits for the app to idle after).
        // Flings 4-5: the same drag from app coordinates (the terminal's frame read before the marks), so the
        // terminal element is not resolved for the gesture; tells an app stall from XCUITest's element snapshot.
        let frame = terminal.frame
        let origin = app.coordinate(withNormalizedOffset: .zero)
        let start = origin.withOffset(CGVector(dx: frame.midX, dy: frame.minY + frame.height * 0.25))
        let finish = origin.withOffset(CGVector(dx: frame.midX, dy: frame.minY + frame.height * 0.85))
        for fling in 1 ... 5 {
            mark("fling-\(fling)-begin")
            if fling <= 3 {
                terminal.swipeDown(velocity: .fast)
            } else {
                start.press(forDuration: 0.01, thenDragTo: finish, withVelocity: .fast, thenHoldForDuration: 0)
            }
            mark("fling-\(fling)-returned")
            // Let the deceleration end before the next fling.
            Thread.sleep(forTimeInterval: 3)
            if fling <= 3 { attach("hitch-after-fling-\(fling)") }
        }
        mark("end")
    }
}
