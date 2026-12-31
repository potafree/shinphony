import Foundation
#if canImport(UIKit)
import HostRender
import ShinDesign
import ShinFiles
import ShinL10n
import ShinMarkdown
import UIKit
import XCTest
@testable import FilesUI

enum MermaidFixture {
    static let decision = """
    flowchart TD
      A[Start] --> B{Is the request valid?}
      B -->|Yes| C[Process request]
      B -->|No| D[Show error]
      C --> E((Done))
      D -.-> A
      classDef hot fill:#f96
      class B hot
    """

    static let pipeline = """
    flowchart LR
      subgraph Build [Build stage]
        S[Source] --> K[Compile]
      end
      subgraph Ship [Ship stage]
        T[Test suite] --> R([Release])
      end
      K --> T
      R -.->|telemetry| M[(Metrics)]
    """

    static let cycle = """
    graph TD
      I[Idle] --> W[Running]
      W --> P[Paused]
      P --> I
      W ==> X["完成 / 完了<br/>Stopped"]
    """

    static let sequence = """
    sequenceDiagram
      Alice->>Bob: Hello
    """

    static let invalid = "flowchart TD\nA[unclosed --> B"

    static func fenced(_ code: String) -> String { "```mermaid\n\(code)\n```" }

    static let rich = """
    # Mermaid diagrams

    A decision flowchart:

    \(fenced(decision))

    A pipeline with subgraphs:

    \(fenced(pipeline))

    A state cycle:

    \(fenced(cycle))

    Sequence diagrams are not drawn yet and show their source:

    \(fenced(sequence))
    """
}

@MainActor
final class MermaidDiagramViewTests: XCTestCase {
    private func hostedDocument(
        _ markdown: String, theme: ShinTheme = .appLight, width: CGFloat = 393, height: CGFloat = 6000,
        category: UIContentSizeCategory = .large
    ) -> MarkdownDocumentView {
        #if targetEnvironment(macCatalyst)
        DynamicTypeEmulation.installIfNeeded()
        #endif
        let view = MarkdownDocumentView(theme: theme)
        view.frame = CGRect(x: 0, y: 0, width: width, height: height)
        view.traitOverrides.preferredContentSizeCategory = category
        view.apply(MarkdownParser.parse(markdown), category: category)
        view.layoutIfNeeded()
        view.collectionView.layoutIfNeeded()
        return view
    }

    private func codeViews(in view: MarkdownDocumentView) -> [MarkdownCodeBlockView] {
        view.renderedCells().compactMap { ($0 as? MarkdownCodeBlockCell)?.codeView }
    }

    private func layout(_ code: String, category: UIContentSizeCategory = .large) throws -> MermaidDiagram {
        try MermaidLayoutCache().layout(code, category: category).get()
    }

    private func image(of view: UIView) -> UIImage {
        UIGraphicsImageRenderer(bounds: view.bounds).image { view.layer.render(in: $0.cgContext) }
    }

    func testDecisionFlowchartRendersADiagramView() throws {
        let view = hostedDocument(MarkdownFixture.mermaidOnly(MermaidFixture.decision))
        let code = try XCTUnwrap(codeViews(in: view).first)
        XCTAssertTrue(code.isMermaid)
        XCTAssertTrue(code.hasDiagram)
        XCTAssertTrue(code.isShowingDiagram)
        XCTAssertFalse(code.diagramScrollView.isHidden)
        XCTAssertTrue(code.scrollView.isHidden, "source is hidden in diagram mode")
        let diagram = try XCTUnwrap(code.diagramView.diagram)
        XCTAssertFalse(diagram.commands.isEmpty)
        XCTAssertEqual(diagram.nodeCount, 5)
        XCTAssertGreaterThan(code.diagramView.bounds.width, 40)
        XCTAssertGreaterThan(code.diagramView.bounds.height, 40)
        XCTAssertFalse(code.mermaidPill.isHidden)
    }

    func testDiagramViewDrawsAllCommandKinds() throws {
        let diagram = try layout(MermaidFixture.pipeline)
        let kinds = Set(diagram.commands.map(\.kind))
        XCTAssertTrue(kinds.isSuperset(of: [.fillRoundedRect, .strokeRoundedRect, .text, .fillPolygon]))
        let view = MermaidDiagramView(theme: .appLight)
        view.diagram = diagram
        view.frame = CGRect(origin: .zero, size: view.naturalSize)
        _ = image(of: view)
        XCTAssertEqual(view.drawnCommandCount, diagram.commands.count)
        XCTAssertGreaterThan(view.naturalSize.width, view.naturalSize.height, "LR is wider than tall")
    }

    func testLRSubgraphPipelineAndCycleRender() throws {
        let view = hostedDocument(MarkdownFixture.mermaidOnly(MermaidFixture.pipeline) + "\n\n"
            + MarkdownFixture.mermaidOnly(MermaidFixture.cycle))
        let codes = codeViews(in: view)
        XCTAssertEqual(codes.count, 2)
        for code in codes {
            XCTAssertTrue(code.hasDiagram)
            XCTAssertGreaterThan(code.diagramView.diagram?.commands.count ?? 0, 10)
            XCTAssertLessThanOrEqual(code.frame.maxX, view.collectionView.bounds.width + 0.5)
        }
        let pipeline = try XCTUnwrap(codes.first?.diagramView.diagram)
        XCTAssertTrue(pipeline.commands.contains { $0.role == .subgraphFill })
        let cycle = try XCTUnwrap(codes.last?.diagramView.diagram)
        XCTAssertEqual(cycle.nodeCount, 4)
        XCTAssertTrue(cycle.commands.contains { $0.kind == .text && $0.text.contains("完成") })
    }

    func testNodeLabelsFitTheirMeasuredBoxes() throws {
        for category in [UIContentSizeCategory.large, .accessibilityExtraExtraExtraLarge] {
            let measurer = MermaidTextMeasurer(category: category)
            let diagram = try layout(MermaidFixture.cycle, category: category)
            for command in diagram.commands where command.kind == .text {
                let size = measurer.measure(command.text, fontSize: command.fontSize, maxWidth: command.rect.width + 0.5)
                XCTAssertLessThanOrEqual(size.width, command.rect.width + 1, "\(command.text) width at \(category)")
                XCTAssertLessThanOrEqual(size.height, command.rect.height + 1, "\(command.text) height at \(category)")
            }
        }
    }

    func testMeasurerHandlesLatinCJKAndLineBreaks() {
        let measurer = MermaidTextMeasurer(category: .large)
        let one = measurer.measure("Process", fontSize: 14, maxWidth: 0)
        let two = measurer.measure("Process\nrequest", fontSize: 14, maxWidth: 0)
        XCTAssertEqual(one.lines, 1)
        XCTAssertEqual(two.lines, 2)
        XCTAssertGreaterThan(two.height, one.height * 1.6)
        let cjk = measurer.measure("完成完了完成完了", fontSize: 14, maxWidth: 0)
        XCTAssertGreaterThan(cjk.width, 14 * 7)
        let wrapped = measurer.measure(String(repeating: "word ", count: 30), fontSize: 14, maxWidth: 120)
        XCTAssertLessThanOrEqual(wrapped.width, 120)
        XCTAssertGreaterThan(wrapped.lines, 3)
        let ax3 = MermaidTextMeasurer(category: .accessibilityExtraExtraExtraLarge)
        XCTAssertGreaterThan(
            MermaidTextMeasurer.layoutOptions(category: .accessibilityExtraExtraExtraLarge).fontSize,
            MermaidTextMeasurer.layoutOptions(category: .large).fontSize)
        XCTAssertEqual(ax3.measure("Process", fontSize: 14, maxWidth: 0).width, one.width, accuracy: 0.5)
    }

    func testDiagramSourceToggleSwitchesTheVisibleView() throws {
        let view = hostedDocument(MarkdownFixture.mermaidOnly(MermaidFixture.decision))
        let code = try XCTUnwrap(codeViews(in: view).first)
        let toggle = code.sourceToggleButton
        XCTAssertFalse(toggle.isHidden)
        XCTAssertEqual(toggle.accessibilityLabel, L10n.Files.mermaidShowSource)
        toggle.tapForTesting()
        XCTAssertFalse(code.isShowingDiagram)
        XCTAssertTrue(code.diagramScrollView.isHidden)
        XCTAssertFalse(code.scrollView.isHidden)
        XCTAssertEqual(toggle.accessibilityLabel, L10n.Files.mermaidShowDiagram)
        toggle.tapForTesting()
        XCTAssertTrue(code.isShowingDiagram)
        XCTAssertFalse(code.diagramScrollView.isHidden)
        XCTAssertTrue(code.scrollView.isHidden)
    }

    func testHeaderButtonsAreAtLeast44pt() throws {
        for category in [UIContentSizeCategory.large, .accessibilityExtraExtraExtraLarge] {
            let view = hostedDocument(MarkdownFixture.mermaidOnly(MermaidFixture.decision), category: category)
            let code = try XCTUnwrap(codeViews(in: view).first)
            for button in [code.copyButton, code.expandButton, code.sourceToggleButton] {
                XCTAssertFalse(button.isHidden)
                XCTAssertGreaterThanOrEqual(button.bounds.width, ShinHitSize.touch)
                XCTAssertGreaterThanOrEqual(button.bounds.height, ShinHitSize.touch)
            }
            XCTAssertEqual(code.expandButton.accessibilityLabel, L10n.Files.mermaidExpand)
            XCTAssertEqual(code.copyButton.accessibilityLabel, L10n.Common.copy)
        }
    }

    func testCopyAndExpandCallbacks() throws {
        let view = hostedDocument(MarkdownFixture.mermaidOnly(MermaidFixture.decision))
        var copied: [String] = []
        var expanded: [(String, MermaidDiagram)] = []
        view.onCopyCode = { copied.append($0) }
        view.onExpandMermaid = { expanded.append(($0, $1)) }
        let code = try XCTUnwrap(codeViews(in: view).first)
        code.copyButton.tapForTesting()
        XCTAssertEqual(copied, [MermaidFixture.decision])
        code.expandButton.tapForTesting()
        XCTAssertEqual(expanded.count, 1)
        XCTAssertEqual(expanded.first?.0, MermaidFixture.decision)
        XCTAssertEqual(expanded.first?.1, code.diagramView.diagram)
        code.diagramTapForTesting()
        XCTAssertEqual(expanded.count, 2, "tapping the diagram opens it too")
    }

    func testFullscreenViewerZoomsFromHalfToFourTimes() throws {
        let diagram = try layout(MermaidFixture.decision)
        let vc = MermaidFullscreenViewController(source: MermaidFixture.decision, diagram: diagram, theme: .appDark)
        var copied: [String] = []
        vc.copyText = { copied.append($0) }
        HostRender.host(vc, size: HostRender.Device.iPhone.size, theme: .dark)
        vc.view.layoutIfNeeded()
        XCTAssertEqual(vc.scrollView.minimumZoomScale, 0.5)
        XCTAssertEqual(vc.scrollView.maximumZoomScale, 4.0)
        XCTAssertTrue(vc.viewForZooming(in: vc.scrollView) === vc.diagramView)
        XCTAssertEqual(vc.diagramView.diagram, diagram)
        for button in [vc.copyButton, vc.doneButton] as [UIView] {
            XCTAssertGreaterThanOrEqual(button.bounds.width, ShinHitSize.touch)
            XCTAssertGreaterThanOrEqual(button.bounds.height, ShinHitSize.touch)
        }
        XCTAssertEqual(vc.doneButton.accessibilityLabel, L10n.Common.done)
        XCTAssertEqual(vc.titleLabel.text, "Mermaid")
        vc.copyButton.tapForTesting()
        XCTAssertEqual(copied, [MermaidFixture.decision])
        vc.scrollView.zoomScale = 1
        vc.toggleZoom(at: CGPoint(x: 20, y: 20))
        XCTAssertEqual(vc.scrollView.zoomScale, 2.2, accuracy: 0.01)
        vc.toggleZoom(at: CGPoint(x: 20, y: 20))
        XCTAssertEqual(vc.scrollView.zoomScale, 1, accuracy: 0.01)
        XCTAssertTrue(vc.diagramView.gestureRecognizers?.contains { ($0 as? UITapGestureRecognizer)?.numberOfTapsRequired == 2 } ?? false)
    }

    func testPreviewControllerPresentsTheFullscreenViewer() async throws {
        let backend = MarkdownUIKitBackend()
        backend.seed("/srv/flow.md", MarkdownFixture.mermaidOnly(MermaidFixture.decision))
        let model = FilePreviewModel(backend: backend, directory: "/srv")
        let vc = FilePreviewViewController(model: model, theme: .appLight)
        var presented: [UIViewController] = []
        vc.presentMermaid = { presented.append($0) }
        HostRender.host(vc, size: HostRender.Device.iPhone.size, theme: .light)
        await model.open(RemoteEntry(name: "flow.md", path: "/srv/flow.md", kind: .file))
        let diagram = try layout(MermaidFixture.decision)
        vc.markdownDocumentView.onExpandMermaid?(MermaidFixture.decision, diagram)
        let viewer = try XCTUnwrap(presented.first as? MermaidFullscreenViewController)
        XCTAssertEqual(viewer.source, MermaidFixture.decision)
        XCTAssertEqual(viewer.diagramView.diagram, diagram)
    }

    func testUnsupportedAndInvalidMermaidFallBackToTheCodeCard() throws {
        let view = hostedDocument(MarkdownFixture.mermaidOnly(MermaidFixture.sequence) + "\n\n"
            + MarkdownFixture.mermaidOnly(MermaidFixture.invalid))
        let codes = codeViews(in: view)
        XCTAssertEqual(codes.count, 2)
        for code in codes {
            XCTAssertTrue(code.isMermaid)
            XCTAssertFalse(code.hasDiagram)
            XCTAssertFalse(code.isShowingDiagram)
            XCTAssertTrue(code.diagramScrollView.isHidden)
            XCTAssertFalse(code.scrollView.isHidden)
            XCTAssertTrue(code.sourceToggleButton.isHidden)
            XCTAssertTrue(code.expandButton.isHidden)
            XCTAssertFalse(code.copyButton.isHidden)
            XCTAssertFalse(code.mermaidPill.isHidden)
            XCTAssertGreaterThan(code.bounds.height, 60, "no blank box")
        }
    }

    func testLayoutIsCachedAcrossCellReuseAndThemeFlip() throws {
        let view = hostedDocument(MermaidFixture.rich)
        let cache = view.mermaidCache
        let runs = cache.layoutRuns
        XCTAssertEqual(runs, 4, "one layout per Mermaid block")
        view.apply(view.document, category: .large)
        view.layoutIfNeeded()
        view.collectionView.layoutIfNeeded()
        XCTAssertEqual(cache.layoutRuns, runs, "a reapply reuses cached layouts")
        let code = try XCTUnwrap(codeViews(in: view).first { $0.hasDiagram })
        let before = code.diagramView.drawCount
        code.diagramView.theme = .appDark
        XCTAssertEqual(code.diagramView.palette.color(.nodeText), ShinTheme.appDark.text)
        _ = image(of: code.diagramView)
        XCTAssertGreaterThan(code.diagramView.drawCount, before)
        XCTAssertEqual(cache.layoutRuns, runs, "a theme flip never re-runs layout")
    }

    func testThemeRedrawIsUnderTwoMilliseconds() throws {
        let diagram = try layout(MermaidFixture.pipeline)
        let view = MermaidDiagramView(theme: .appLight)
        view.diagram = diagram
        view.frame = CGRect(origin: .zero, size: view.naturalSize)
        let renderer = UIGraphicsImageRenderer(bounds: view.bounds)
        _ = renderer.image { view.draw(diagramIn: $0.cgContext) }
        var samples: [Double] = []
        for index in 0 ..< 21 {
            view.theme = index.isMultiple(of: 2) ? .appDark : .appLight
            _ = renderer.image { context in
                let start = DispatchTime.now().uptimeNanoseconds
                view.draw(diagramIn: context.cgContext)
                samples.append(Double(DispatchTime.now().uptimeNanoseconds - start) / 1_000_000)
            }
        }
        let median = samples.sorted()[samples.count / 2]
        print("#967 PR3B theme redraw ms: median \(String(format: "%.3f", median))")
        if let directory = HostRender.outputDirectory {
            try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            try? "theme redraw median_ms=\(median) commands=\(diagram.commands.count)\n"
                .write(to: directory.appendingPathComponent("perf-mermaid-redraw.txt"), atomically: true, encoding: .utf8)
        }
        XCTAssertLessThan(median, 2)
    }

    func testPaletteUsesThemeTokens() {
        for theme in [ShinTheme.appLight, .appDark] {
            let palette = MermaidPalette(theme: theme)
            XCTAssertEqual(palette.color(.nodeFill), theme.surfaceRaised)
            XCTAssertEqual(palette.color(.nodeStroke), theme.border)
            XCTAssertEqual(palette.color(.nodeText), theme.text)
            XCTAssertEqual(palette.color(.accentStroke), theme.info)
            XCTAssertEqual(palette.color(.subgraphStroke), theme.hairline)
            XCTAssertEqual(palette.color(.edgeArrow), theme.textSecondary)
            XCTAssertEqual(palette.color(.edgeLabelBackground), theme.raised)
            for role in MermaidColorRole.allCases { _ = palette.color(role) }
        }
    }

    func testHostRendersMermaidScenes() async throws {
        let devices: [HostRender.Device] = [.iPhone, .iPad]
        let themes: [(String, ShinTheme, HostRender.Theme)] = [("light", .appLight, .light), ("dark", .appDark, .dark)]
        let categories: [(String, UIContentSizeCategory)] = [
            ("default", .large), ("ax3", .accessibilityExtraExtraExtraLarge),
        ]
        var written = 0
        var scenes = 0
        for device in devices {
            for (themeName, theme, hostTheme) in themes {
                for (categoryName, category) in categories {
                    let name = "mermaid-\(device.name)-\(themeName)-\(categoryName)"
                    let document = MarkdownDocumentView(theme: theme)
                    let host = UIViewController()
                    host.view.backgroundColor = theme.canvas.uiColor
                    host.view.addSubview(document)
                    let width = device.size.width - 2 * CGFloat(ShinSpacing.lg)
                    document.frame = CGRect(x: ShinSpacing.lg, y: ShinSpacing.lg, width: width, height: device.size.height)
                    HostRender.host(host, size: device.size, theme: hostTheme, contentSizeCategory: category)
                    document.apply(MarkdownParser.parse(MermaidFixture.rich), category: category)
                    var height = device.size.height
                    for _ in 0 ..< 4 {
                        document.layoutIfNeeded()
                        document.collectionView.layoutIfNeeded()
                        height = max(height, document.collectionView.contentSize.height
                            + document.collectionView.adjustedContentInset.top
                            + document.collectionView.adjustedContentInset.bottom)
                        document.frame.size.height = height
                    }
                    let full = try HostRender.png(
                        of: host, size: CGSize(width: device.size.width, height: height + 2 * CGFloat(ShinSpacing.lg)),
                        theme: hostTheme, contentSizeCategory: category)
                    XCTAssertGreaterThan(full.count, 3000, name)
                    let codes = codeViews(in: document)
                    XCTAssertEqual(codes.filter(\.hasDiagram).count, 3, name)
                    XCTAssertEqual(codes.filter { !$0.hasDiagram }.count, 1, "\(name) sequence fallback")
                    for code in codes {
                        XCTAssertLessThanOrEqual(code.convert(code.bounds, to: document).maxX, document.bounds.width + 0.5, name)
                        for button in [code.copyButton, code.expandButton, code.sourceToggleButton] where !button.isHidden {
                            XCTAssertGreaterThanOrEqual(button.bounds.width, ShinHitSize.touch, name)
                            XCTAssertGreaterThanOrEqual(button.bounds.height, ShinHitSize.touch, name)
                        }
                    }
                    scenes += 1
                    if let directory = HostRender.outputDirectory {
                        try HostRender.write(full, name: name, to: directory)
                        written += 1
                    }
                }
            }
            for (themeName, theme, hostTheme) in themes {
                let name = "mermaid-fullscreen-\(device.name)-\(themeName)"
                let diagram = try layout(MermaidFixture.pipeline)
                let vc = MermaidFullscreenViewController(source: MermaidFixture.pipeline, diagram: diagram, theme: theme)
                let data = try HostRender.png(of: vc, size: device.size, theme: hostTheme)
                XCTAssertGreaterThan(data.count, 3000, name)
                vc.scrollView.setZoomScale(2.2, animated: false)
                let zoomed = try HostRender.png(of: vc, size: device.size, theme: hostTheme)
                scenes += 1
                if let directory = HostRender.outputDirectory {
                    try HostRender.write(data, name: name, to: directory)
                    try HostRender.write(zoomed, name: name + "-zoom", to: directory)
                    written += 2
                }
            }
        }
        XCTAssertEqual(scenes, 12)
        if HostRender.outputDirectory != nil { XCTAssertEqual(written, 16) }
    }
}

extension MarkdownFixture {
    static func mermaidOnly(_ code: String) -> String { MermaidFixture.fenced(code) }
}
#endif
