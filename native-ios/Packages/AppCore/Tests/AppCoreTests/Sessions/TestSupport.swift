import Foundation
import ShinKitTesting
import XCTest

func eventually(
    _ what: String = "condition", file: StaticString = #filePath, line: UInt = #line,
    _ condition: @Sendable () async -> Bool
) async {
    // A wall-clock deadline, not a yield count: under a loaded parallel
    // check.sh, 200k yields ran out in ~1 s before the actor was scheduled.
    let deadline = Date().addingTimeInterval(10)
    while Date() < deadline {
        if await condition() { return }
        await Task.yield()
    }
    XCTFail("never happened: \(what)", file: file, line: line)
}

actor SessionRecorder<Value: Sendable> {
    private(set) var values: [Value] = []

    func add(_ value: Value) { values.append(value) }
}

func drive(
    _ clock: ManualClock, _ what: String = "condition", file: StaticString = #filePath, line: UInt = #line,
    until done: @Sendable () async -> Bool
) async {
    for _ in 0..<20_000 {
        for _ in 0..<40 {
            if await done() { return }
            await Task.yield()
        }
        clock.advance(by: .milliseconds(1))
    }
    XCTFail("never happened: \(what)", file: file, line: line)
}

func finish<T: Sendable>(_ clock: ManualClock, _ operation: @escaping @Sendable () async -> T) async -> T {
    let done = SessionRecorder<Bool>()
    let task = Task {
        let value = await operation()
        await done.add(true)
        return value
    }
    await drive(clock, "operation finished") { await !done.values.isEmpty }
    return await task.value
}

func text(_ data: Data) -> String { String(decoding: data, as: UTF8.self) }

final class Log<Value: Sendable>: @unchecked Sendable {
    private let lock = NSLock()
    private var kept: [Value] = []

    var values: [Value] { lock.withLock { kept } }

    func add(_ value: Value) { lock.withLock { kept.append(value) } }
}
