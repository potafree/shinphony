import XCTest
@testable import ShinMarkdown

final class MermaidLayoutSpeedTests: XCTestCase {
    static func flowchart(nodes count: Int) -> String {
        var text = "flowchart TD\n"
        let shapes = [("[", "]"), ("(", ")"), ("{", "}"), ("([", "])"), ("[[", "]]"), ("[(", ")]"), ("{{", "}}"), ("((", "))")]
        let groupSize = 20
        for group in stride(from: 0, to: count, by: groupSize) {
            let open = group / groupSize % 3 != 2
            if open { text += "subgraph g\(group) [Stage \(group / groupSize)]\n" }
            for i in group..<min(group + groupSize, count) {
                let shape = shapes[i % shapes.count]
                text += "  n\(i)\(shape.0)Step \(i) handles input\(shape.1)\n"
            }
            if open { text += "end\n" }
        }
        for i in 0..<count {
            if i + 1 < count, i % 20 != 19 { text += "n\(i) --> n\(i + 1)\n" }
            if i + 3 < count, i % 4 == 0, i % 20 <= 16 { text += "n\(i) -->|path \(i)| n\(i + 3)\n" }
            if i + 21 < count, i % 6 == 0, (i + 21) % 20 < 8 { text += "n\(i) -.-> n\(i + 21)\n" }
            if i % 20 == 19 { text += "n\(i) ==>|retry| n\(i - 6)\n" }
        }
        text += "classDef hot fill:#f96\nclass n3,n7 hot\n"
        return text
    }

    private static var budgetScale: Double {
        #if DEBUG
        20.0
        #else
        1.0
        #endif
    }

    private func medianMilliseconds(_ source: String, runs: Int = 31) -> Double {
        _ = MermaidLayoutEngine.layout(source)
        var samples: [Double] = []
        for _ in 0..<runs {
            let start = ContinuousClock.now
            let result = MermaidLayoutEngine.layout(source)
            let elapsed = start.duration(to: .now)
            samples.append(Double(elapsed.components.seconds) * 1000 + Double(elapsed.components.attoseconds) / 1e15)
            if case .failure(let error) = result { XCTFail("\(error)") }
        }
        return samples.sorted()[runs / 2]
    }

    func testFixturesHaveRequestedNodeCounts() throws {
        for count in [120, 600] {
            guard case .success(let diagram) = MermaidLayoutEngine.layout(Self.flowchart(nodes: count)) else {
                return XCTFail("fixture \(count) failed")
            }
            XCTAssertEqual(diagram.nodeCount, count)
            XCTAssertGreaterThan(diagram.edgeCount, count)
        }
    }

    func testLays120NodesWithinOneAndAHalfMilliseconds() {
        let median = medianMilliseconds(Self.flowchart(nodes: 120))
        print("CMermaid 120-node layout median ms: \(median)")
        XCTAssertLessThanOrEqual(median, 1.5 * Self.budgetScale)
    }

    func testLays600NodesWithinFiveMilliseconds() {
        let median = medianMilliseconds(Self.flowchart(nodes: 600), runs: 15)
        print("CMermaid 600-node layout median ms: \(median)")
        XCTAssertLessThanOrEqual(median, 5.0 * Self.budgetScale)
    }
}
