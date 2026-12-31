import Foundation
import Metal
import TerminalCore
@testable import TerminalRenderer
import XCTest

enum Replay {
    struct Scene {
        let id: String
        let prepare: (Stage) throws -> Void
        let frames: [(Stage) -> Void]
    }

    static func lines(_ bytes: [UInt8]) -> [[UInt8]] {
        var lines: [[UInt8]] = []
        var current: [UInt8] = []
        for byte in bytes {
            current.append(byte)
            if byte == 0x0A {
                lines.append(current)
                current = []
            }
        }
        if !current.isEmpty { lines.append(current) }
        return lines
    }

    static func chunks(_ bytes: [UInt8], size: Int) -> [[UInt8]] {
        stride(from: 0, to: bytes.count, by: size).map { Array(bytes[$0 ..< min(bytes.count, $0 + size)]) }
    }

    static func feeding(_ pieces: [[UInt8]]) -> [(Stage) -> Void] {
        pieces.map { piece in { $0.feed(piece) } }
    }

    static func scrollbackHistory() -> [UInt8] {
        var text = ""
        for index in 0 ..< 10000 {
            text += "\u{1B}[38;5;\(16 + index % 216)m\(index)\u{1B}[0m step \(index % 97) 中文宽字符 ok\r\n"
        }
        return Array(text.utf8)
    }

    static func scenes() throws -> [Scene] {
        let agent = Support.onlcr(try Support.fixture("agent_stream.bin"))
        let agentLines = lines(agent)
        let htop = try Support.fixture("htop_10s.bin")
        let vim = try Support.fixture("vim_edit.bin")
        let cjk = Support.onlcr(try Support.fixture("cjk_emoji.bin"))
        var flood: [UInt8] = []
        while flood.count < 2 << 20 { flood += agent }
        let history = scrollbackHistory()
        let scrollFrames: [(Stage) -> Void] = (0 ..< 300).map { index in
            { stage in stage.terminal.scrollDelta(index % 100 < 50 ? -3 : 3) }
        }
        let streamFrames: [(Stage) -> Void] = (0 ..< 300).map { index in
            { stage in
                stage.terminal.scrollDelta(index % 2 == 0 ? -1 : 1)
                stage.feed(agentLines[index % agentLines.count])
            }
        }
        return [
            Scene(id: "R1-agent", prepare: { _ in },
                  frames: feeding((0 ..< 1800).map { agentLines[$0 % agentLines.count] })),
            Scene(id: "R2-htop", prepare: { _ in },
                  frames: feeding(chunks(htop, size: (htop.count + 624) / 625))),
            Scene(id: "R3-vim", prepare: { _ in },
                  frames: feeding(Array(repeating: chunks(vim, size: 256), count: 6).flatMap { $0 })),
            Scene(id: "R4-cjk", prepare: { _ in }, frames: feeding(chunks(cjk, size: 512))),
            Scene(id: "R5-flood", prepare: { _ in }, frames: feeding(chunks(flood, size: 4096))),
            Scene(id: "R6-scrollback", prepare: { $0.feed(history) }, frames: scrollFrames),
            Scene(id: "R7-scroll-stream", prepare: { $0.feed(history) }, frames: streamFrames),
        ]
    }
}

final class ReplayBudgetTests: XCTestCase {
    #if DEBUG
    private static let budgetScale = 10.0
    #else
    private static let budgetScale = 1.0
    #endif

    func testReplayBuildFrameP95AcrossR1toR7() throws {
        try XCTSkipUnless(
            ProcessInfo.processInfo.environment["SHINPHONY_PERF_BUDGET"] == "1"
                && dlsym(UnsafeMutableRawPointer(bitPattern: -2), "__tsan_init") == nil,
            "wall-clock budget: set SHINPHONY_PERF_BUDGET=1; runs serially via checks.d (M114)")
        var worst = 0.0
        for scene in try Replay.scenes() {
            let cold = try Stage(cols: 120, rows: 40, scrollback: 12000)
            let coldTimes = try ReplayBudgetTests.measure(scene, on: cold)
            let warm = try Stage(cols: 120, rows: 40, scrollback: 12000, renderer: cold.renderer)
            let build = try ReplayBudgetTests.measure(scene, on: warm)
            let p95 = Support.percentile(build, 0.95)
            worst = max(worst, p95)
            print(String(format: "PERF_BUDGET name=terminalrenderer-replay scene=%@ frames=%d p50_ms=%.3f p95_ms=%.3f max_ms=%.3f cold_p95_ms=%.3f p95_budget_ms=%.1f",
                         scene.id, build.count, Support.percentile(build, 0.5), p95, build.last ?? 0,
                         Support.percentile(coldTimes, 0.95), 1.5 * ReplayBudgetTests.budgetScale))
            XCTAssertLessThanOrEqual(p95, 1.5 * ReplayBudgetTests.budgetScale, scene.id)
        }
        print(String(format: "PERF_BUDGET name=terminalrenderer-replay worst_p95_ms=%.3f", worst))
    }

    static func measure(_ scene: Replay.Scene, on stage: Stage) throws -> [Double] {
        try scene.prepare(stage)
        stage.renderer.apply(try FrameSnapshot.capture(stage.terminal))
        let target = try OffscreenTarget(device: stage.renderer.device, width: stage.width, height: stage.height)
        var build: [Double] = []
        for frame in scene.frames {
            frame(stage)
            let snapshot = try FrameSnapshot.capture(stage.terminal)
            let start = DispatchTime.now().uptimeNanoseconds
            stage.renderer.apply(snapshot)
            let commandBuffer = try XCTUnwrap(stage.renderer.commandQueue.makeCommandBuffer())
            stage.renderer.encode(commandBuffer: commandBuffer, target: target.texture)
            commandBuffer.commit()
            build.append(Double(DispatchTime.now().uptimeNanoseconds - start) / 1e6)
            commandBuffer.waitUntilCompleted()
        }
        return build.sorted()
    }
}
