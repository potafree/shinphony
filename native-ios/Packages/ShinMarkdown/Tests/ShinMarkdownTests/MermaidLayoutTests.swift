import XCTest
@testable import ShinMarkdown

final class MermaidLayoutTests: XCTestCase {
    private func layout(
        _ source: String, options: MermaidLayoutOptions = .init(), measure: MermaidLayoutEngine.Measure? = nil,
        file: StaticString = #filePath, line: UInt = #line
    ) throws -> MermaidDiagram {
        switch MermaidLayoutEngine.layout(source, options: options, measure: measure) {
        case .success(let diagram):
            return diagram
        case .failure(let error):
            XCTFail("layout failed: \(error)", file: file, line: line)
            throw error
        }
    }

    private func failure(_ source: String) -> MermaidLayoutError? {
        if case .failure(let error) = MermaidLayoutEngine.layout(source) { return error }
        return nil
    }

    private static let nodeFillRoles: Set<MermaidColorRole> = [.nodeFill, .accentFill]
    private static let nodeTextRoles: Set<MermaidColorRole> = [.nodeText, .accentText]

    private func frame(of command: MermaidCommand) -> MermaidRect {
        guard !command.points.isEmpty else { return command.rect }
        let xs = command.points.map(\.x), ys = command.points.map(\.y)
        let minX = xs.min()!, minY = ys.min()!
        return MermaidRect(x: minX, y: minY, width: xs.max()! - minX, height: ys.max()! - minY)
    }

    private struct Node {
        var fill: MermaidCommand
        var frame: MermaidRect
        var label: MermaidCommand
        var commands: [MermaidCommand]
    }

    private func nodes(_ diagram: MermaidDiagram) -> [String: Node] {
        var result: [String: Node] = [:]
        var current: (MermaidCommand, [MermaidCommand])?
        for command in diagram.commands {
            if Self.nodeFillRoles.contains(command.role), command.kind != .text {
                current = (command, [command])
            } else if Self.nodeTextRoles.contains(command.role), command.kind == .text, let (fill, parts) = current {
                result[command.text] = Node(fill: fill, frame: frame(of: fill), label: command, commands: parts + [command])
                current = nil
            } else if current != nil {
                current?.1.append(command)
            }
        }
        return result
    }

    private func node(_ diagram: MermaidDiagram, _ label: String, file: StaticString = #filePath, line: UInt = #line) throws -> Node {
        try XCTUnwrap(nodes(diagram)[label], "no node labelled \(label)", file: file, line: line)
    }

    private func center(_ rect: MermaidRect) -> MermaidPoint {
        MermaidPoint(x: rect.x + rect.width / 2, y: rect.y + rect.height / 2)
    }

    private func commands(_ diagram: MermaidDiagram, kind: MermaidCommand.Kind, role: MermaidColorRole) -> [MermaidCommand] {
        diagram.commands.filter { $0.kind == kind && $0.role == role }
    }

    private func curves(_ diagram: MermaidDiagram) -> [MermaidCommand] {
        commands(diagram, kind: .strokeCubic, role: .edgeStroke)
    }

    private func arrows(_ diagram: MermaidDiagram) -> [MermaidCommand] {
        commands(diagram, kind: .fillPolygon, role: .edgeArrow)
    }

    private func edgeLabels(_ diagram: MermaidDiagram) -> [String: MermaidCommand] {
        Dictionary(commands(diagram, kind: .text, role: .edgeLabelText).map { ($0.text, $0) }, uniquingKeysWith: { a, _ in a })
    }

    private func samples(_ curve: MermaidCommand, steps: Int = 24) -> [MermaidPoint] {
        let p = curve.points
        var out: [MermaidPoint] = []
        var index = 0
        while index + 3 < p.count {
            let (a, b, c, d) = (p[index], p[index + 1], p[index + 2], p[index + 3])
            for step in 0...steps {
                let t = Float(step) / Float(steps), u = 1 - t
                let x = u * u * u * a.x + 3 * u * u * t * b.x + 3 * u * t * t * c.x + t * t * t * d.x
                let y = u * u * u * a.y + 3 * u * u * t * b.y + 3 * u * t * t * c.y + t * t * t * d.y
                out.append(MermaidPoint(x: x, y: y))
            }
            index += 3
        }
        return out
    }

    private func inset(_ rect: MermaidRect, _ amount: Float) -> MermaidRect {
        MermaidRect(x: rect.x + amount, y: rect.y + amount, width: rect.width - 2 * amount, height: rect.height - 2 * amount)
    }

    private func inside(_ point: MermaidPoint, _ rect: MermaidRect) -> Bool {
        point.x > rect.x && point.x < rect.maxX && point.y > rect.y && point.y < rect.maxY
    }

    private func allFloats(_ diagram: MermaidDiagram) -> [Float] {
        var values = [diagram.bounds.x, diagram.bounds.y, diagram.bounds.width, diagram.bounds.height]
        for command in diagram.commands {
            values += [command.rect.x, command.rect.y, command.rect.width, command.rect.height,
                       command.radius, command.lineWidth, command.fontSize]
            values += command.points.flatMap { [$0.x, $0.y] }
        }
        return values
    }

    private func assertNoSiblingOverlap(_ diagram: MermaidDiagram, file: StaticString = #filePath, line: UInt = #line) {
        let frames = diagram.commands.filter { Self.nodeFillRoles.contains($0.role) && $0.kind != .text }.map(frame(of:))
        XCTAssertEqual(frames.count, diagram.nodeCount, file: file, line: line)
        for i in frames.indices {
            for j in frames.indices where j > i {
                XCTAssertFalse(frames[i].intersects(frames[j]), "nodes \(i) and \(j) overlap: \(frames[i]) \(frames[j])", file: file, line: line)
            }
        }
    }


    func testTopDownChainRanksDownward() throws {
        let diagram = try layout("flowchart TD\n  A --> B --> C")
        let a = try node(diagram, "A").frame, b = try node(diagram, "B").frame, c = try node(diagram, "C").frame
        XCTAssertLessThan(a.maxY, b.y)
        XCTAssertLessThan(b.maxY, c.y)
        XCTAssertEqual(center(a).x, center(c).x, accuracy: 1)
    }

    func testGraphKeywordAndTopBottomAliasMatchTopDown() throws {
        let td = try layout("flowchart TD\nA-->B")
        XCTAssertEqual(try layout("graph TB\nA-->B"), td)
        XCTAssertEqual(try layout("graph TD\nA-->B"), td)
    }

    func testDefaultDirectionIsTopDown() throws {
        XCTAssertEqual(try layout("flowchart\nA-->B"), try layout("flowchart TD\nA-->B"))
    }

    func testBottomTopRanksUpward() throws {
        let diagram = try layout("flowchart BT\nA --> B")
        XCTAssertGreaterThan(try node(diagram, "A").frame.y, try node(diagram, "B").frame.maxY)
    }

    func testLeftRightRanksAcross() throws {
        let diagram = try layout("graph LR\nA --> B --> C")
        let a = try node(diagram, "A").frame, b = try node(diagram, "B").frame, c = try node(diagram, "C").frame
        XCTAssertLessThan(a.maxX, b.x)
        XCTAssertLessThan(b.maxX, c.x)
        XCTAssertEqual(center(a).y, center(c).y, accuracy: 1)
        XCTAssertGreaterThan(diagram.bounds.width, diagram.bounds.height)
    }

    func testRightLeftRanksLeftward() throws {
        let diagram = try layout("flowchart RL\nA --> B")
        XCTAssertGreaterThan(try node(diagram, "A").frame.x, try node(diagram, "B").frame.maxX)
    }


    func testRectAndRoundedShapes() throws {
        let diagram = try layout("flowchart TD\nA[Rect] --> B(Rounded)")
        let rect = try node(diagram, "Rect").fill, rounded = try node(diagram, "Rounded").fill
        XCTAssertEqual(rect.kind, .fillRoundedRect)
        XCTAssertEqual(rounded.kind, .fillRoundedRect)
        XCTAssertGreaterThan(rounded.radius, rect.radius)
        XCTAssertLessThan(rounded.radius, rounded.rect.height / 2)
    }

    func testStadiumRadiusIsHalfHeight() throws {
        let fill = try node(try layout("flowchart TD\nA([Stadium])"), "Stadium").fill
        XCTAssertEqual(fill.kind, .fillRoundedRect)
        XCTAssertEqual(fill.radius, fill.rect.height / 2, accuracy: 0.01)
    }

    func testDiamondIsRhombusContainingLabel() throws {
        let decision = try node(try layout("flowchart TD\nA{Is it ready?}"), "Is it ready?")
        XCTAssertEqual(decision.fill.kind, .fillPolygon)
        XCTAssertEqual(decision.fill.points.count, 4)
        let c = center(decision.frame), hw = decision.frame.width / 2, hh = decision.frame.height / 2
        let text = decision.label.rect
        for corner in [(text.x, text.y), (text.maxX, text.y), (text.x, text.maxY), (text.maxX, text.maxY)] {
            XCTAssertLessThanOrEqual(abs(corner.0 - c.x) / hw + abs(corner.1 - c.y) / hh, 1.0001)
        }
    }

    func testCircleIsEllipseWithEqualSides() throws {
        let circle = try node(try layout("flowchart TD\nA((Hub))"), "Hub")
        XCTAssertEqual(circle.fill.kind, .fillEllipse)
        XCTAssertEqual(circle.fill.rect.width, circle.fill.rect.height, accuracy: 0.01)
        XCTAssertTrue(circle.commands.contains { $0.kind == .strokeEllipse && $0.role == .nodeStroke })
    }

    func testSubroutineHasTwoInnerRails() throws {
        let sub = try node(try layout("flowchart TD\nA[[Routine]]"), "Routine")
        XCTAssertEqual(sub.fill.kind, .fillRoundedRect)
        let rails = sub.commands.filter { $0.kind == .strokePolyline && $0.role == .nodeStroke }
        XCTAssertEqual(rails.count, 2)
        for rail in rails { XCTAssertTrue(sub.frame.contains(frame(of: rail))) }
    }

    func testCylinderHasOutlineAndTopEllipse() throws {
        let db = try node(try layout("flowchart TD\nA[(Database)]"), "Database")
        XCTAssertEqual(db.fill.kind, .fillPolygon)
        XCTAssertGreaterThan(db.fill.points.count, 8)
        XCTAssertTrue(db.commands.contains { $0.kind == .strokeEllipse && $0.role == .nodeStroke })
        XCTAssertTrue(db.commands.contains { $0.kind == .strokePolygon && $0.role == .nodeStroke })
        XCTAssertTrue(db.frame.contains(db.label.rect))
    }

    func testHexagonIsSixPointPolygon() throws {
        let hex = try node(try layout("flowchart TD\nA{{Prepare}}"), "Prepare")
        XCTAssertEqual(hex.fill.kind, .fillPolygon)
        XCTAssertEqual(hex.fill.points.count, 6)
        XCTAssertTrue(hex.frame.contains(hex.label.rect))
    }

    func testBareIdUsesIdAsLabelAndRectShape() throws {
        let diagram = try layout("flowchart TD\nstart --> finish")
        XCTAssertEqual(try node(diagram, "start").fill.kind, .fillRoundedRect)
        XCTAssertNotNil(nodes(diagram)["finish"])
    }

    func testEveryShapeKeepsLabelInsideItsFrame() throws {
        let diagram = try layout("flowchart LR\na[Rect] --> b(Round) --> c([Stadium]) --> d{Diamond}\n"
            + "d --> e((Circle)) --> f[[Sub]] --> g[(Cylinder)] --> h{{Hexagon}}")
        XCTAssertEqual(diagram.nodeCount, 8)
        for (_, entry) in nodes(diagram) { XCTAssertTrue(entry.frame.contains(entry.label.rect), "\(entry.label.text)") }
    }


    func testQuotedLabelKeepsBracketsAndParentheses() throws {
        let diagram = try layout("flowchart TD\nA[\"text (with) [brackets]\"] --> B(\"a {b}\")")
        XCTAssertNotNil(nodes(diagram)["text (with) [brackets]"])
        XCTAssertNotNil(nodes(diagram)["a {b}"])
    }

    func testLineBreakVariantsBecomeNewlines() throws {
        let diagram = try layout("flowchart TD\nA[one<br>two] --> B[three<br/>four] --> C[five<br />six] --> D[\"seven\\neight\"]")
        for label in ["one\ntwo", "three\nfour", "five\nsix", "seven\neight"] {
            XCTAssertNotNil(nodes(diagram)[label], label)
        }
    }

    func testMultilineLabelIsTallerThanSingleLine() throws {
        let diagram = try layout("flowchart LR\nA[one] --> B[one<br/>two<br/>three]")
        XCTAssertGreaterThan(try node(diagram, "one\ntwo\nthree").frame.height, try node(diagram, "one").frame.height * 1.8)
    }

    func testCJKMultilineLabelFitsInsideNode() throws {
        let diagram = try layout("flowchart TD\nA[\"你好<br/>世界\"] --> B{检查完成？}")
        let hello = try node(diagram, "你好\n世界"), check = try node(diagram, "检查完成？")
        XCTAssertTrue(hello.frame.contains(hello.label.rect))
        XCTAssertGreaterThanOrEqual(hello.label.rect.width, 2 * 14 * 0.9)
        XCTAssertTrue(check.frame.contains(check.label.rect))
    }

    func testCustomMeasureSizesNodes() throws {
        var calls = 0
        let diagram = try layout("flowchart TD\nA[Hello] --> B", measure: { _, fontSize, _ in
            calls += 1
            return (width: 100, height: fontSize + 6, lines: 1)
        })
        XCTAssertGreaterThan(calls, 0)
        let hello = try node(diagram, "Hello")
        XCTAssertEqual(hello.label.rect.width, 100, accuracy: 0.01)
        XCTAssertEqual(hello.frame.width, 100 + 2 * MermaidLayoutOptions().nodePaddingX, accuracy: 0.01)
    }

    func testLongLabelWrapsAtMaxLabelWidth() throws {
        let words = Array(repeating: "wrapping", count: 30).joined(separator: " ")
        let diagram = try layout("flowchart TD\nA[\(words)]", options: .init(maxLabelWidth: 160))
        let entry = try node(diagram, words)
        XCTAssertLessThanOrEqual(entry.label.rect.width, 160.01)
        XCTAssertGreaterThan(entry.label.rect.height, 14 * 3)
    }

    func testLaterShapeDefinitionWinsAndNodeIsCountedOnce() throws {
        let diagram = try layout("flowchart TD\nA --> B\nA[Start] --> C\nB --> A")
        XCTAssertEqual(diagram.nodeCount, 3)
        XCTAssertNotNil(nodes(diagram)["Start"])
        XCTAssertNil(nodes(diagram)["A"])
    }

    func testHyphenatedAndDottedIds() throws {
        let diagram = try layout("flowchart TD\nmy-node --> other.node\nmy-node-->x")
        XCTAssertEqual(diagram.nodeCount, 3)
        XCTAssertNotNil(nodes(diagram)["my-node"])
        XCTAssertNotNil(nodes(diagram)["other.node"])
    }


    func testChainedEdgesCreateEachLink() throws {
        let diagram = try layout("flowchart TD\nA --> B --> C --> D")
        XCTAssertEqual(diagram.edgeCount, 3)
        XCTAssertEqual(curves(diagram).count, 3)
        XCTAssertEqual(arrows(diagram).count, 3)
    }

    func testAmpersandFanOutAndFanIn() throws {
        let diagram = try layout("flowchart TD\nA & B --> C & D")
        XCTAssertEqual(diagram.nodeCount, 4)
        XCTAssertEqual(diagram.edgeCount, 4)
        let a = try node(diagram, "A").frame, c = try node(diagram, "C").frame
        XCTAssertLessThan(a.maxY, c.y)
    }

    func testEdgeStylesMapToStrokeAndArrows() throws {
        let cases: [(String, MermaidStrokeStyle, Int)] = [
            ("-->", .solid, 1), ("---", .solid, 0), ("-.->", .dashed, 1), ("-.-", .dashed, 0),
            ("==>", .thick, 1), ("===", .thick, 0), ("<-->", .solid, 2), ("---->", .solid, 1)
        ]
        for (token, style, arrowCount) in cases {
            let diagram = try layout("flowchart TD\nA \(token) B")
            let edges = curves(diagram)
            XCTAssertEqual(edges.count, 1, token)
            XCTAssertEqual(edges.first?.strokeStyle, style, token)
            XCTAssertEqual(arrows(diagram).count, arrowCount, token)
        }
        let thick = try XCTUnwrap(curves(try layout("flowchart TD\nA ==> B")).first)
        let thin = try XCTUnwrap(curves(try layout("flowchart TD\nA --> B")).first)
        XCTAssertGreaterThan(thick.lineWidth, thin.lineWidth)
    }

    func testCurvesAreCubicTriples() throws {
        let diagram = try layout("flowchart TD\nA --> B\nA --> C --> D\nA --> D")
        for curve in curves(diagram) {
            XCTAssertGreaterThanOrEqual(curve.points.count, 4)
            XCTAssertEqual((curve.points.count - 1) % 3, 0)
        }
    }

    func testPipeAndInlineEdgeLabels() throws {
        let diagram = try layout("""
        flowchart TD
          A -->|yes| B
          A -- maybe later --> C
          A -. optional .-> D
          A == must ==> E
          A ---|plain| F
        """)
        let labels = edgeLabels(diagram)
        XCTAssertEqual(Set(labels.keys), ["yes", "maybe later", "optional", "must", "plain"])
        XCTAssertEqual(diagram.edgeCount, 5)
        let styles = curves(diagram).map(\.strokeStyle)
        XCTAssertEqual(styles.filter { $0 == .dashed }.count, 1)
        XCTAssertEqual(styles.filter { $0 == .thick }.count, 1)
        XCTAssertEqual(arrows(diagram).count, 4)
    }

    func testEdgeLabelSitsOnPillBetweenEndpoints() throws {
        let diagram = try layout("flowchart TD\nA -->|approved| B")
        let label = try XCTUnwrap(edgeLabels(diagram)["approved"])
        let pills = commands(diagram, kind: .fillRoundedRect, role: .edgeLabelBackground)
        XCTAssertEqual(pills.count, 1)
        XCTAssertTrue(pills[0].rect.contains(label.rect))
        let a = try node(diagram, "A").frame, b = try node(diagram, "B").frame
        XCTAssertGreaterThanOrEqual(pills[0].rect.y, a.maxY - 0.01)
        XCTAssertLessThanOrEqual(pills[0].rect.maxY, b.y + 0.01)
        let pillIndex = try XCTUnwrap(diagram.commands.firstIndex(of: pills[0]))
        let curveIndex = try XCTUnwrap(diagram.commands.firstIndex(of: curves(diagram)[0]))
        XCTAssertGreaterThan(pillIndex, curveIndex)
    }

    func testEdgeLabelsDoNotOverlap() throws {
        let diagram = try layout("flowchart TD\nA -->|first label| B\nA -->|second label| C\nA -->|third| D\nB -->|x| D")
        let pills = commands(diagram, kind: .fillRoundedRect, role: .edgeLabelBackground).map(\.rect)
        XCTAssertEqual(pills.count, 4)
        for i in pills.indices { for j in pills.indices where j > i { XCTAssertFalse(pills[i].intersects(pills[j])) } }
        let frames = nodes(diagram).values.map(\.frame)
        for pill in pills { for frame in frames { XCTAssertFalse(pill.intersects(frame)) } }
    }

    func testArrowTipTouchesTargetBoundary() throws {
        let diagram = try layout("flowchart TD\nA --> B")
        let b = try node(diagram, "B").frame
        let arrow = try XCTUnwrap(arrows(diagram).first)
        let tip = try XCTUnwrap(arrow.points.max { $0.y < $1.y })
        XCTAssertEqual(tip.y, b.y, accuracy: 1.5)
        XCTAssertTrue(tip.x >= b.x && tip.x <= b.maxX)
        let curve = try XCTUnwrap(curves(diagram).first)
        let a = try node(diagram, "A").frame
        XCTAssertEqual(curve.points[0].y, a.maxY, accuracy: 1.5)
    }

    func testArrowheadIsTangentAligned() throws {
        let diagram = try layout("flowchart LR\nA --> B")
        let arrow = try XCTUnwrap(arrows(diagram).first)
        XCTAssertEqual(arrow.points.count, 3)
        let xs = arrow.points.map(\.x).sorted()
        XCTAssertEqual(xs[0], xs[1], accuracy: 0.5)
        XCTAssertGreaterThan(xs[2] - xs[1], 4)
    }

    func testCycleTerminatesAndKeepsArrowDirection() throws {
        let diagram = try layout("flowchart TD\nA --> B --> C --> A")
        XCTAssertEqual(diagram.edgeCount, 3)
        XCTAssertEqual(arrows(diagram).count, 3)
        let a = inset(try node(diagram, "A").frame, -1.5)
        let intoA = arrows(diagram).filter { arrow in arrow.points.contains { inside($0, a) } }
        XCTAssertEqual(intoA.count, 1)
    }

    func testDenseCyclesAndSelfLoopsTerminate() throws {
        var source = "flowchart TD\n"
        for i in 0..<40 {
            source += "n\(i) --> n\((i + 1) % 40)\nn\(i) --> n\((i * 7 + 3) % 40)\nn\(i) --> n\(i)\n"
        }
        let diagram = try layout(source)
        XCTAssertEqual(diagram.nodeCount, 40)
        XCTAssertEqual(diagram.edgeCount, 120)
        assertNoSiblingOverlap(diagram)
    }

    func testSelfLoopDrawsCurveAndArrowOutsideNode() throws {
        let diagram = try layout("flowchart TD\nA --> A")
        let a = try node(diagram, "A").frame
        let curve = try XCTUnwrap(curves(diagram).first)
        XCTAssertEqual(arrows(diagram).count, 1)
        XCTAssertTrue(samples(curve).contains { $0.x > a.maxX + 4 })
    }

    func testLongEdgeRoutesAroundIntermediateNodes() throws {
        let diagram = try layout("flowchart TD\nA --> B --> C --> D\nA --> D")
        let b = try node(diagram, "B").frame, c = try node(diagram, "C").frame
        let a = try node(diagram, "A").frame, d = try node(diagram, "D").frame
        let long = try XCTUnwrap(curves(diagram).first { curve in
            let first = curve.points.first!, last = curve.points.last!
            return first.y <= a.maxY + 2 && last.y >= d.y - 12 && curve.points.count > 4
        })
        for point in samples(long) {
            XCTAssertFalse(inside(point, inset(b, 1)))
            XCTAssertFalse(inside(point, inset(c, 1)))
        }
    }

    func testInvisibleLinkLaysOutWithoutDrawing() throws {
        let diagram = try layout("flowchart TD\nA ~~~ B")
        XCTAssertTrue(curves(diagram).isEmpty)
        XCTAssertLessThan(try node(diagram, "A").frame.maxY, try node(diagram, "B").frame.y)
    }


    func testSubgraphBoxContainsMembersAndTitle() throws {
        let diagram = try layout("""
        flowchart TD
          subgraph api [Public API]
            A --> B
          end
          B --> C
        """)
        let boxes = commands(diagram, kind: .fillRoundedRect, role: .subgraphFill)
        XCTAssertEqual(boxes.count, 1)
        let box = boxes[0].rect
        XCTAssertTrue(box.contains(try node(diagram, "A").frame))
        XCTAssertTrue(box.contains(try node(diagram, "B").frame))
        XCTAssertFalse(box.intersects(try node(diagram, "C").frame))
        let title = try XCTUnwrap(commands(diagram, kind: .text, role: .subgraphTitle).first)
        XCTAssertEqual(title.text, "Public API")
        XCTAssertTrue(box.contains(title.rect))
        XCTAssertFalse(title.rect.intersects(try node(diagram, "A").frame))
        XCTAssertEqual(commands(diagram, kind: .strokeRoundedRect, role: .subgraphStroke).count, 1)
    }

    func testSubgraphTitleForms() throws {
        let diagram = try layout("flowchart TD\nsubgraph one\nA\nend\nsubgraph two[Second]\nB\nend\nsubgraph \"Third one\"\nC\nend")
        let titles = Set(commands(diagram, kind: .text, role: .subgraphTitle).map(\.text))
        XCTAssertEqual(titles, ["one", "Second", "Third one"])
    }

    func testNestedSubgraphsNestBoxes() throws {
        let diagram = try layout("""
        flowchart LR
          subgraph outer [Outer]
            X --> Y
            subgraph inner [Inner]
              P --> Q
            end
          end
          Q --> Z
        """)
        let fills = commands(diagram, kind: .fillRoundedRect, role: .subgraphFill)
        XCTAssertEqual(fills.count, 2)
        let titles = commands(diagram, kind: .text, role: .subgraphTitle)
        XCTAssertEqual(titles.map(\.text), ["Outer", "Inner"])
        let outer = fills[0].rect, inner = fills[1].rect
        XCTAssertTrue(outer.contains(inner))
        XCTAssertTrue(inner.contains(try node(diagram, "P").frame))
        XCTAssertTrue(inner.contains(try node(diagram, "Q").frame))
        XCTAssertTrue(outer.contains(try node(diagram, "X").frame))
        XCTAssertFalse(inner.intersects(try node(diagram, "X").frame))
        XCTAssertFalse(outer.intersects(try node(diagram, "Z").frame))
    }

    func testSubgraphsAreEmittedBeforeEdgesAndNodes() throws {
        let diagram = try layout("flowchart TD\nsubgraph s [S]\nA --> B\nend\nB --> C")
        let lastSubgraph = try XCTUnwrap(diagram.commands.lastIndex { [.subgraphFill, .subgraphStroke, .subgraphTitle].contains($0.role) })
        let firstOther = try XCTUnwrap(diagram.commands.firstIndex { ![.surface, .subgraphFill, .subgraphStroke, .subgraphTitle].contains($0.role) })
        XCTAssertLessThan(lastSubgraph, firstOther)
        let firstNode = try XCTUnwrap(diagram.commands.firstIndex { Self.nodeFillRoles.contains($0.role) })
        let lastCurve = try XCTUnwrap(diagram.commands.lastIndex { $0.role == .edgeStroke })
        XCTAssertLessThan(lastCurve, firstNode)
    }

    func testSiblingSubgraphsDoNotOverlap() throws {
        let diagram = try layout("""
        flowchart TD
          subgraph left [Left]
            A --> B --> C
          end
          subgraph right [Right]
            D --> E
          end
          A --> E
          D --> C
          subgraph third [Third]
            F
          end
          C --> F
        """)
        let boxes = commands(diagram, kind: .fillRoundedRect, role: .subgraphFill).map(\.rect)
        XCTAssertEqual(boxes.count, 3)
        for i in boxes.indices { for j in boxes.indices where j > i { XCTAssertFalse(boxes[i].intersects(boxes[j])) } }
        assertNoSiblingOverlap(diagram)
    }

    func testEdgesCanTargetSubgraphIds() throws {
        let diagram = try layout("""
        flowchart TD
          A --> cluster
          subgraph cluster [Cluster]
            B --> C
          end
          cluster --> D
        """)
        XCTAssertEqual(diagram.nodeCount, 4)
        XCTAssertNil(nodes(diagram)["cluster"])
        XCTAssertEqual(diagram.edgeCount, 3)
        XCTAssertEqual(curves(diagram).count, 3)
        let box = try XCTUnwrap(commands(diagram, kind: .fillRoundedRect, role: .subgraphFill).first).rect
        XCTAssertLessThan(try node(diagram, "A").frame.maxY, box.y)
        XCTAssertGreaterThan(try node(diagram, "D").frame.y, box.maxY)
    }


    func testCommentsAndDirectivesAreIgnored() throws {
        let plain = try layout("flowchart TD\nA --> B")
        let commented = try layout("%%{init: {'theme': 'dark'}}%%\nflowchart TD\n%% a comment line\nA --> B %% trailing\n  %% indented")
        XCTAssertEqual(commented, plain)
    }

    func testFrontMatterIsSkipped() throws {
        let diagram = try layout("---\ntitle: Example\n---\nflowchart LR\nA --> B")
        XCTAssertEqual(diagram.nodeCount, 2)
    }

    func testSemicolonSeparators() throws {
        let diagram = try layout("graph TD; A-->B; B-->C;")
        XCTAssertEqual(diagram.nodeCount, 3)
        XCTAssertEqual(diagram.edgeCount, 2)
    }

    func testClassDefAndClassStatementMakeAccent() throws {
        let diagram = try layout("""
        flowchart TD
          A[Normal] --> B[Hot] --> C[Also hot]
          classDef hot fill:#f96,stroke:#333
          class B,C hot
        """)
        XCTAssertEqual(try node(diagram, "Normal").fill.role, .nodeFill)
        XCTAssertEqual(try node(diagram, "Hot").fill.role, .accentFill)
        XCTAssertEqual(try node(diagram, "Also hot").label.role, .accentText)
        XCTAssertTrue(try node(diagram, "Hot").commands.contains { $0.role == .accentStroke })
    }

    func testTripleColonClassAttachmentMakesAccent() throws {
        let diagram = try layout("flowchart LR\nA[Plain] --> B[Picked]:::chosen\nclassDef chosen fill:#9f6")
        XCTAssertEqual(try node(diagram, "Picked").fill.role, .accentFill)
        XCTAssertEqual(try node(diagram, "Plain").fill.role, .nodeFill)
    }

    func testDecisionDiamondDefaultsToAccent() throws {
        let diagram = try layout("flowchart TD\nA[Step] --> B{Choice}")
        XCTAssertEqual(try node(diagram, "Choice").fill.role, .accentFill)
        XCTAssertEqual(try node(diagram, "Step").fill.role, .nodeFill)
    }

    func testStyleLinkStyleAndClickStatementsDoNotBreakLayout() throws {
        let diagram = try layout("flowchart TD\nA --> B\nstyle A fill:#f9f\nlinkStyle 0 stroke:#f00\nclick B \"https://example.com\"")
        XCTAssertEqual(diagram.nodeCount, 2)
        XCTAssertEqual(try node(diagram, "A").fill.role, .accentFill)
    }


    func testUnsupportedDiagramKindsReportTheirKeyword() {
        let kinds = ["sequenceDiagram", "stateDiagram", "stateDiagram-v2", "classDiagram", "erDiagram", "gantt",
                     "pie", "gitGraph", "mindmap", "timeline", "journey", "quadrantChart"]
        for kind in kinds {
            XCTAssertEqual(failure("\(kind)\n  A->>B: hi\n"), .unsupportedDiagram(kind), kind)
        }
        XCTAssertEqual(failure("%% note\npie title Pets\n\"Dogs\" : 3"), .unsupportedDiagram("pie"))
    }

    func testEmptyOrCommentOnlySourceIsParseError() {
        for source in ["", "   \n\n", "%% only a comment\n"] {
            guard case .parseError? = failure(source) else { return XCTFail("expected parse error for \(source.debugDescription)") }
        }
    }

    func testMalformedSourceIsParseError() {
        let sources = ["hello world", "flowchart TD\nA -->", "flowchart TD\nA[unclosed --> B", "flowchart TD\nend",
                       "flowchart TD\nsubgraph s\nA", "flowchart XY\nA-->B", "flowchart TD\nA -- label without end B",
                       "flowchart TD\n--> B"]
        for source in sources {
            guard case .parseError(let message)? = failure(source) else {
                XCTFail("expected parse error for \(source.debugDescription)")
                continue
            }
            XCTAssertFalse(message.isEmpty)
        }
    }

    func testHeaderOnlyFlowchartIsEmptyButValid() throws {
        let diagram = try layout("flowchart TD\n")
        XCTAssertEqual(diagram.nodeCount, 0)
        XCTAssertTrue(nodes(diagram).isEmpty)
    }


    func testAllCoordinatesAreFiniteEvenWithHostileMeasure() throws {
        let source = MermaidLayoutSpeedTests.flowchart(nodes: 80)
        let hostile: MermaidLayoutEngine.Measure = { text, _, _ in
            text.count % 3 == 0 ? (width: .nan, height: .infinity, lines: 1) : (width: -5, height: .greatestFiniteMagnitude, lines: -2)
        }
        let weird = MermaidLayoutOptions(fontSize: 0, edgeLabelFontSize: -3, nodePaddingX: .nan, nodePaddingY: .infinity,
                                         rankGap: -1, nodeGap: 0, maxLabelWidth: .nan, padding: -4)
        for diagram in [try layout(source), try layout(source, measure: hostile), try layout(source, options: weird)] {
            XCTAssertTrue(allFloats(diagram).allSatisfy(\.isFinite))
            XCTAssertGreaterThan(diagram.bounds.width, 0)
        }
    }

    func testEverythingLiesInsideBounds() throws {
        let diagram = try layout(MermaidLayoutSpeedTests.flowchart(nodes: 60))
        XCTAssertEqual(diagram.bounds.x, 0)
        XCTAssertEqual(diagram.bounds.y, 0)
        let bounds = diagram.bounds
        for command in diagram.commands {
            XCTAssertTrue(bounds.contains(frame(of: command), tolerance: 0.5), "\(command.kind) \(command.role)")
        }
    }

    func testSiblingNodesNeverOverlap() throws {
        var source = "flowchart TD\nroot --> "
        source += (0..<30).map { "n\($0)[\(String(repeating: "w", count: $0 % 7 + 1)) \($0)]" }.joined(separator: " & ")
        let wide = try layout(source)
        XCTAssertEqual(wide.nodeCount, 31)
        assertNoSiblingOverlap(wide)
        assertNoSiblingOverlap(try layout(MermaidLayoutSpeedTests.flowchart(nodes: 120)))
        assertNoSiblingOverlap(try layout(MermaidLayoutSpeedTests.flowchart(nodes: 120).replacingOccurrences(of: "flowchart TD", with: "flowchart LR")))
    }

    func testNodesAndLabelsUseFontSizes() throws {
        let diagram = try layout("flowchart TD\nA -->|go| B", options: .init(fontSize: 16, edgeLabelFontSize: 11))
        XCTAssertEqual(try node(diagram, "A").label.fontSize, 16)
        XCTAssertEqual(edgeLabels(diagram)["go"]?.fontSize, 11)
    }

    func testSurfaceCoversBounds() throws {
        let diagram = try layout("flowchart TD\nA --> B")
        let surface = try XCTUnwrap(diagram.commands.first)
        XCTAssertEqual(surface.role, .surface)
        XCTAssertEqual(surface.rect, diagram.bounds)
    }

    func testLayoutIsDeterministic() throws {
        let source = MermaidLayoutSpeedTests.flowchart(nodes: 120)
        XCTAssertEqual(try layout(source), try layout(source))
    }
}
