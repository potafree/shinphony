import Foundation
#if canImport(UIKit)
import FilesUI
import HostRender
import ShinDesign
import ShinFiles
import ShinMarkdown
import UIKit
import XCTest
@testable import FilesUI

final class FakePreviewUIKitBackend: FilePreviewBackend, @unchecked Sendable {
    enum Failure: Error, LocalizedError {
        case exists
        var errorDescription: String? { "File already exists" }
    }

    private let lock = NSLock()
    private var storage: [String: Data] = [:]
    private var holdWrites = false
    private var writeContinuations: [CheckedContinuation<Void, Error>] = []

    func seed(_ path: String, text: String) { lock.withLock { storage[path] = Data(text.utf8) } }
    func seed(_ path: String, data: Data) { lock.withLock { storage[path] = data } }
    func content(_ path: String) -> String? {
        lock.withLock { storage[path].flatMap { String(data: $0, encoding: .utf8) } }
    }
    func holdNextWrites() { lock.withLock { holdWrites = true } }
    var hasWriteWaiter: Bool { lock.withLock { !writeContinuations.isEmpty } }
    func releaseWrite() {
        let continuations = lock.withLock { () -> [CheckedContinuation<Void, Error>] in
            let found = writeContinuations
            writeContinuations = []
            return found
        }
        continuations.forEach { $0.resume() }
    }
    func credential() async throws -> String? { "" }
    func readBytes(path: String, secret: String?) async throws -> Data {
        lock.withLock { storage[path] ?? Data() }
    }
    func writeText(path: String, content: String, secret: String?) async throws {
        let hold = lock.withLock { () -> Bool in
            let armed = holdWrites
            holdWrites = false
            return armed
        }
        if hold {
            try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
                lock.withLock { writeContinuations.append(continuation) }
            }
        }
        lock.withLock { storage[path] = Data(content.utf8) }
    }
    func createFile(path: String, secret: String?) async throws {
        try lock.withLock {
            guard storage[path] == nil else { throw Failure.exists }
            storage[path] = Data()
        }
    }
}

@MainActor
final class FilePreviewRenderTests: XCTestCase {
    private func sampleImageData() -> Data {
        let renderer = UIGraphicsImageRenderer(size: CGSize(width: 160, height: 120))
        let image = renderer.image { context in
            UIColor.systemTeal.setFill()
            context.fill(CGRect(x: 0, y: 0, width: 160, height: 120))
            UIColor.white.setFill()
            context.cgContext.fillEllipse(in: CGRect(x: 32, y: 24, width: 96, height: 72))
        }
        return image.pngData() ?? Data()
    }

    private func backend() -> FakePreviewUIKitBackend {
        let backend = FakePreviewUIKitBackend()
        backend.seed("/workspace/main.dart", text: """
        import Foundation

        struct Preview {
            let title = "Files"
            let count = 3
            func render() -> String { title }
        }
        """)
        backend.seed("/workspace/README.md", text: """
        # Files

        | Feature | Status |
        | --- | --- |
        | Copy paste | Done |

        Some **bold text** and `code`.
        """)
        backend.seed("/workspace/photo.png", data: sampleImageData())
        backend.seed("/workspace/notes.txt", text: "hello")
        return backend
    }

    private func model(_ backend: FakePreviewUIKitBackend) -> FilePreviewModel {
        FilePreviewModel(backend: backend, directory: "/workspace")
    }

    private func entry(_ name: String) -> RemoteEntry {
        RemoteEntry(name: name, path: "/workspace/\(name)", kind: .file)
    }

    private func wrap(_ vc: UIViewController, theme: ShinTheme, titleText: String) -> UIViewController {
        let container = UIViewController()
        container.view.backgroundColor = theme.canvas.uiColor
        let header = UIView()
        header.backgroundColor = theme.canvas.uiColor
        header.translatesAutoresizingMaskIntoConstraints = false
        container.view.addSubview(header)
        let title = UILabel()
        title.text = titleText
        title.font = ShinTypography.font(for: .headline)
        title.textColor = theme.text.uiColor
        title.textAlignment = .center
        title.translatesAutoresizingMaskIntoConstraints = false
        header.addSubview(title)
        let hairline = UIView()
        hairline.backgroundColor = theme.hairline.uiColor
        hairline.translatesAutoresizingMaskIntoConstraints = false
        header.addSubview(hairline)
        container.addChild(vc)
        vc.view.translatesAutoresizingMaskIntoConstraints = false
        container.view.addSubview(vc.view)
        vc.didMove(toParent: container)
        NSLayoutConstraint.activate([
            header.topAnchor.constraint(equalTo: container.view.topAnchor),
            header.leadingAnchor.constraint(equalTo: container.view.leadingAnchor),
            header.trailingAnchor.constraint(equalTo: container.view.trailingAnchor),
            header.heightAnchor.constraint(equalToConstant: 60),
            title.centerXAnchor.constraint(equalTo: header.centerXAnchor),
            title.centerYAnchor.constraint(equalTo: header.centerYAnchor),
            hairline.leadingAnchor.constraint(equalTo: header.leadingAnchor),
            hairline.trailingAnchor.constraint(equalTo: header.trailingAnchor),
            hairline.bottomAnchor.constraint(equalTo: header.bottomAnchor),
            hairline.heightAnchor.constraint(equalToConstant: 1),
            vc.view.topAnchor.constraint(equalTo: header.bottomAnchor),
            vc.view.leadingAnchor.constraint(equalTo: container.view.leadingAnchor),
            vc.view.trailingAnchor.constraint(equalTo: container.view.trailingAnchor),
            vc.view.bottomAnchor.constraint(equalTo: container.view.bottomAnchor),
        ])
        container.view.layoutIfNeeded()
        return container
    }

    func testHostRendersSixPreviewAndEditorScenesBothThemes() async throws {
        let themes: [(String, ShinTheme, HostRender.Theme)] = [
            ("dark", .appDark, .dark),
            ("light", .appLight, .light),
        ]
        var written = 0
        func scene(_ name: String, _ vc: UIViewController, _ themeName: String, _ hostTheme: HostRender.Theme) throws {
            let data = try HostRender.png(
                of: vc, size: HostRender.Device.iPhone.size, theme: hostTheme, contentSizeCategory: .large
            )
            XCTAssertGreaterThan(data.count, 3000, "\(name)-\(themeName)")
            if let directory = HostRender.outputDirectory {
                try HostRender.write(data, name: "nr74-files-\(name)-\(themeName)", to: directory)
                written += 1
            }
        }

        for (themeName, theme, hostTheme) in themes {
            let b = backend()

            let codeModel = model(b)
            await codeModel.open(entry("main.dart"))
            let code = FilePreviewViewController(model: codeModel, theme: theme)
            try scene("code", wrap(code, theme: theme, titleText: "main.dart"), themeName, hostTheme)

            let markdownModel = model(b)
            await markdownModel.open(entry("README.md"))
            let markdown = FilePreviewViewController(model: markdownModel, theme: theme)
            try scene("markdown", wrap(markdown, theme: theme, titleText: "README.md"), themeName, hostTheme)

            let imageModel = model(b)
            await imageModel.open(entry("photo.png"))
            let image = FilePreviewViewController(model: imageModel, theme: theme)
            try scene("image", wrap(image, theme: theme, titleText: "photo.png"), themeName, hostTheme)

            let mediaModel = model(b)
            await mediaModel.open(entry("clip.mp4"))
            let media = FilePreviewViewController(model: mediaModel, theme: theme)
            try scene("unsupported", wrap(media, theme: theme, titleText: "clip.mp4"), themeName, hostTheme)

            let dirtyModel = model(b)
            await dirtyModel.open(entry("notes.txt"))
            dirtyModel.setDraft("hello world\nedited")
            let dirty = FilePreviewEditorViewController(model: dirtyModel, theme: theme)
            try scene("editor-dirty", wrap(dirty, theme: theme, titleText: "notes.txt"), themeName, hostTheme)

            let savingBackend = backend()
            savingBackend.holdNextWrites()
            let savingModel = model(savingBackend)
            await savingModel.open(entry("notes.txt"))
            savingModel.setDraft("hello world\nsaving")
            let saveTask = Task { await savingModel.save() }
            for _ in 0..<300 where !savingBackend.hasWriteWaiter {
                try? await Task.sleep(nanoseconds: 10_000_000)
            }
            let saving = FilePreviewEditorViewController(model: savingModel, theme: theme)
            try scene("editor-saving", wrap(saving, theme: theme, titleText: "notes.txt"), themeName, hostTheme)
            savingBackend.releaseWrite()
            await saveTask.value
        }
        if HostRender.outputDirectory != nil { XCTAssertEqual(written, 12) }
    }

    func testPreviewAndEditorViewControllersDeallocateWhenReleased() async {
        weak var weakPreview: FilePreviewViewController?
        weak var weakEditor: FilePreviewEditorViewController?
        do {
            let b = backend()
            let m = model(b)
            await m.open(entry("notes.txt"))
            let preview = FilePreviewViewController(model: m, theme: .shinphonyDark)
            preview.loadViewIfNeeded()
            weakPreview = preview
            let editor = FilePreviewEditorViewController(model: m, theme: .shinphonyDark)
            editor.loadViewIfNeeded()
            weakEditor = editor
            XCTAssertNotNil(weakPreview)
            XCTAssertNotNil(weakEditor)
        }
        for _ in 0..<200 where weakPreview != nil || weakEditor != nil {
            try? await Task.sleep(nanoseconds: 10_000_000)
        }
        XCTAssertNil(weakPreview, "FilePreviewViewController leaked after release")
        XCTAssertNil(weakEditor, "FilePreviewEditorViewController leaked after release")
    }

    func testCompactWidthEditingSavesThroughModel() async {
        let b = backend()
        let m = model(b)
        await m.open(entry("notes.txt"))
        let vc = FilePreviewEditorViewController(model: m, theme: .shinphonyDark)
        HostRender.host(vc, size: HostRender.Device.iPhone.size, theme: .dark)
        XCTAssertEqual(vc.editorTextView.text, "hello")
        vc.editorTextView.text = "updated"
        vc.textViewDidChange(vc.editorTextView)
        XCTAssertTrue(m.isDirty)
        vc.saveTapped()
        for _ in 0..<300 where m.isSaving || b.content("/workspace/notes.txt") != "updated" {
            try? await Task.sleep(nanoseconds: 10_000_000)
        }
        XCTAssertEqual(b.content("/workspace/notes.txt"), "updated")
        XCTAssertFalse(m.isDirty)
    }

    func testPreviewShowsLargeAndBinaryMessages() async {
        let b = backend()
        b.seed("/workspace/binary.dat", data: Data([0x00, 0x01]))
        let m = model(b)
        await m.open(RemoteEntry(name: "large.bin", path: "/workspace/large.bin", kind: .file, size: 2 * 1024 * 1024))
        let vc = FilePreviewViewController(model: m, theme: .shinphonyDark)
        HostRender.host(vc, size: HostRender.Device.iPhone.size, theme: .dark)
        XCTAssertTrue(allLabelText(in: vc.view).contains { $0.contains("larger than 1 MB") })

        await m.open(entry("binary.dat"))
        vc.reload()
        XCTAssertTrue(allLabelText(in: vc.view).contains { $0.contains("looks binary") })
    }

    private func allLabelText(in view: UIView) -> [String] {
        var result: [String] = []
        if let label = view as? UILabel, let text = label.text { result.append(text) }
        if let textView = view as? UITextView { result.append(textView.text) }
        for child in view.subviews { result += allLabelText(in: child) }
        return result
    }

    // MARK: - Rich Atlas Tier A HostRender Matrix (Dark/Light × Default/AX3)

    private func richMockupImageData(theme: ShinTheme) -> Data {
        let size = CGSize(width: 720, height: 450)
        let format = UIGraphicsImageRendererFormat()
        format.opaque = true
        format.scale = 2
        let image = UIGraphicsImageRenderer(size: size, format: format).image { ctx in
            let cg = ctx.cgContext
            theme.canvas.uiColor.setFill()
            cg.fill(CGRect(origin: .zero, size: size))
            theme.raised.uiColor.setFill()
            cg.fill(CGRect(x: 0, y: 0, width: size.width, height: 52))
            theme.hairline.uiColor.setFill()
            cg.fill(CGRect(x: 0, y: 51, width: size.width, height: 1))
            theme.surfaceRaised.uiColor.setFill()
            cg.fill(CGRect(x: 0, y: 52, width: 184, height: size.height - 52))
            theme.hairline.uiColor.setFill()
            cg.fill(CGRect(x: 183, y: 52, width: 1, height: size.height - 52))
            let dotColors: [UIColor] = [theme.danger.uiColor, theme.warning.uiColor, theme.accent.uiColor]
            for (idx, color) in dotColors.enumerated() {
                color.setFill()
                cg.fillEllipse(in: CGRect(x: 18 + idx * 18, y: 20, width: 10, height: 10))
            }
            let titleAttrs: [NSAttributedString.Key: Any] = [
                .font: UIFont.systemFont(ofSize: 15, weight: .semibold),
                .foregroundColor: theme.text.uiColor,
            ]
            let subAttrs: [NSAttributedString.Key: Any] = [
                .font: UIFont.monospacedSystemFont(ofSize: 12, weight: .regular),
                .foregroundColor: theme.textSecondary.uiColor,
            ]
            let accentAttrs: [NSAttributedString.Key: Any] = [
                .font: UIFont.monospacedSystemFont(ofSize: 12, weight: .semibold),
                .foregroundColor: theme.accent.uiColor,
            ]
            ("Fieldnotes · Card Layout Spec (720×450)" as NSString).draw(at: CGPoint(x: 84, y: 17), withAttributes: titleAttrs)
            for (idx, item) in ["Overview", "Card.tsx", "Metrics", "Tests (25)", "Deployments"].enumerated() {
                let y = 72 + idx * 36
                if idx == 1 {
                    theme.accent.uiColor.withAlphaComponent(0.18).setFill()
                    UIBezierPath(roundedRect: CGRect(x: 12, y: y - 4, width: 160, height: 28), cornerRadius: ShinRadius.control).fill()
                }
                (item as NSString).draw(at: CGPoint(x: 24, y: y + 2), withAttributes: idx == 1 ? accentAttrs : subAttrs)
            }
            let cards: [(String, String, UIColor)] = [
                ("Tests Passed", "25 / 25", theme.accent.uiColor),
                ("P95 Latency", "14.2 ms", theme.info.uiColor),
                ("Bundle Delta", "-3.4 KB", theme.warning.uiColor),
            ]
            for (idx, card) in cards.enumerated() {
                let x = 204 + idx * 168
                let rect = CGRect(x: x, y: 72, width: 156, height: 84)
                theme.raised.uiColor.setFill()
                UIBezierPath(roundedRect: rect, cornerRadius: ShinRadius.card).fill()
                theme.hairline.uiColor.setStroke()
                UIBezierPath(roundedRect: rect, cornerRadius: ShinRadius.card).stroke()
                (card.0 as NSString).draw(at: CGPoint(x: x + 14, y: 86), withAttributes: subAttrs)
                let valAttrs: [NSAttributedString.Key: Any] = [
                    .font: UIFont.systemFont(ofSize: 22, weight: .bold),
                    .foregroundColor: card.2,
                ]
                (card.1 as NSString).draw(at: CGPoint(x: x + 14, y: 112), withAttributes: valAttrs)
            }
            let codeRect = CGRect(x: 204, y: 174, width: 492, height: 252)
            theme.raised.uiColor.setFill()
            UIBezierPath(roundedRect: codeRect, cornerRadius: ShinRadius.card).fill()
            theme.hairline.uiColor.setStroke()
            UIBezierPath(roundedRect: codeRect, cornerRadius: ShinRadius.card).stroke()
            let codeLines = [
                "diff --git a/src/Card.tsx b/src/Card.tsx",
                "@@ -12,6 +12,8 @@ export function Card({ title, body }) {",
                "-  padding: 8px 12px;",
                "+  padding: 12px 16px;",
                "+  border-radius: 14px;",
                "   display: flex; gap: 10px;",
                "   // Verified on iPhone 16 Pro & iPad Air",
                "   ✓ 25 unit & snapshot checks passed (0.84s)",
            ]
            for (idx, line) in codeLines.enumerated() {
                let y = 192 + idx * 27
                if line.hasPrefix("+") {
                    theme.accent.uiColor.withAlphaComponent(0.14).setFill()
                    cg.fill(CGRect(x: 214, y: y - 3, width: 472, height: 22))
                } else if line.hasPrefix("-") {
                    theme.danger.uiColor.withAlphaComponent(0.14).setFill()
                    cg.fill(CGRect(x: 214, y: y - 3, width: 472, height: 22))
                }
                (line as NSString).draw(at: CGPoint(x: 222, y: y), withAttributes: line.hasPrefix("+") ? accentAttrs : subAttrs)
            }
        }
        return image.pngData() ?? Data()
    }

    func testRichAtlasFixturesDarkLightDefaultAX3() async throws {
        let richMarkdown = """
        # Sync Pipeline & Architecture Spec
        ## Release Verification Overview
        ### Native UIKit + Metal Rendering
        #### Tier A HostRender Contract
        ##### Determinism & Theme Parity
        ###### Build Metadata (v1.3.4)

        Fieldnotes syncs **offline edits**, *staged attachments*, ~~retired edge gestures~~, and inline `hc send` envelopes via [the sync spec](https://docs.shinphony.example/sync). 支持中文排版与混排折行验证。

        | Surface | Render Engine | Dark & Light | AX3 |
        | :--- | :---: | :---: | ---: |
        | Markdown + Mermaid | CoreText + CG | Verified | 100% |
        | Git Workspace | UIKit Diff | Verified | 100% |
        | Host Key Warning | ServerUI | Verified | 100% |

        - [x] Verify GFM table alignment and horizontal scroll
        - [x] Render all five GitHub-style callout tones cleanly
        - [ ] Ship PR 2 SwiftUI ImageRenderer extension catalog

        > [!NOTE]
        > Tier A Mac Catalyst HostRender runs in seconds with zero simulator boots.

        > [!TIP]
        > Tap any Mermaid diagram to open the pinch-to-zoom fullscreen viewer.

        > [!IMPORTANT]
        > Keep all demo fixtures inside `#if DEBUG` so Release archives contain zero debug symbols.

        > [!WARNING]
        > A changed host key fingerprint blocks connection until verified out-of-band.

        > [!CAUTION]
        > Never force-push over shared integration branches without passing all review gates.

        ```mermaid
        flowchart TD
            Phone["iPhone App · 移动端"] --> Relay["Push Relay"]
            Relay --> Check{"25 Tests Pass?"}
            Check -->|Yes| Ship["Ship Release"]
            Check -->|No| Fix["Fix & Re-verify"]
        ```

        ```mermaid
        graph LR
            Draft["Draft PR"] --> HostRender["Tier A HostRender"]
            HostRender --> Review["Impeccable Review"]
            Review --> Merge["Merge Main"]
        ```

        ```swift
        struct SyncBatch: Sendable {
            let cursor: String
            let entries: [String]
        }
        ```
        """

        let mermaidErrMarkdown = """
        # Mermaid Fallback Verification

        Malformed syntax must fall back gracefully to a readable source card with no blank box.

        ```mermaid
        flowchart TD
            A[Start] ---> %%% broken syntax (((
            B -->
        ```
        """

        let complexMermaid = """
        flowchart TD
            subgraph Client["移动端 · iOS App"]
                Tap["用户点击 · Tap"] --> Parse["解析链路 · Parse"]
            end
            subgraph Hub["协同主机 · Hub"]
                Parse --> Stat{"检查完成？"}
                Stat -->|是 · File| Preview["原生预览 · Preview"]
                Stat -->|是 · Dir| Browser["文件浏览 · Browser"]
                Stat -->|否 · Missing| NotFound["错误提示 · Not Found"]
            end
        """

        let highlightedSwift = """
        import Foundation
        import ShinModels

        public actor SyncPipelineCoordinator {
            private var pending: [String] = []
            private var generation: Int = 0

            public init() {}

            public func enqueue(_ item: String) {
                pending.append(item)
            }

            public func flushBatch(limit: Int = 32) async throws -> [String] {
                generation += 1
                let slice = Array(pending.prefix(limit))
                pending.removeFirst(slice.count)
                return slice
            }

            public func count() -> Int { pending.count }
        }
        """

        let themes: [(String, ShinTheme, HostRender.Theme)] = [
            ("dark", .appDark, .dark),
            ("light", .appLight, .light),
        ]
        let categories: [(String, UIContentSizeCategory)] = [
            ("default", .large),
            ("ax3", .accessibilityExtraLarge),
        ]

        func emit(_ name: String, _ vc: UIViewController, _ hostTheme: HostRender.Theme, _ category: UIContentSizeCategory) throws {
            let data = try HostRender.png(
                of: vc, size: HostRender.Device.iPhone.size, theme: hostTheme, contentSizeCategory: category
            )
            XCTAssertGreaterThan(data.count, 3000, name)
            if let dir = HostRender.outputDirectory {
                try HostRender.write(data, name: name, to: dir)
            }
        }

        for (tName, theme, hostTheme) in themes {
            for (cName, category) in categories {
                let suffix = "\(tName)-\(cName)"
                let b = FakePreviewUIKitBackend()
                b.seed("/workspace/architecture-rich.md", text: richMarkdown)
                b.seed("/workspace/mermaid-broken.md", text: mermaidErrMarkdown)
                b.seed("/workspace/dashboard-mockup.png", data: richMockupImageData(theme: theme))
                b.seed("/workspace/release-notes.pdf", data: Data("%PDF-1.7\n".utf8))
                b.seed("/workspace/SyncPipelineCoordinator.swift", text: highlightedSwift)

                // 1. Kitchen-sink Markdown (top + callouts + bottom Mermaid diagrams)
                let mdModel = model(b)
                await mdModel.open(entry("architecture-rich.md"))
                let mdVC = FilePreviewViewController(model: mdModel, theme: theme)
                let mdWrapped = wrap(mdVC, theme: theme, titleText: "architecture-rich.md")
                try emit("atlas-files-markdown-rich-\(suffix)", mdWrapped, hostTheme, category)
                let cv = mdVC.markdownDocumentView.collectionView!
                cv.layoutIfNeeded()
                let totalItems = cv.numberOfItems(inSection: 0)
                if totalItems > 4 {
                    cv.scrollToItem(at: IndexPath(item: totalItems - 1, section: 0), at: .bottom, animated: false)
                    cv.layoutIfNeeded()
                    let maxY = max(0, cv.contentSize.height - cv.bounds.height)
                    cv.setContentOffset(CGPoint(x: 0, y: maxY), animated: false)
                    cv.layoutIfNeeded()
                    try emit("atlas-files-markdown-rich-mermaid-\(suffix)", mdWrapped, hostTheme, category)
                }

                // 2. Malformed Mermaid graceful fallback
                let errModel = model(b)
                await errModel.open(entry("mermaid-broken.md"))
                let errVC = FilePreviewViewController(model: errModel, theme: theme)
                try emit("atlas-files-mermaid-err-\(suffix)", wrap(errVC, theme: theme, titleText: "mermaid-broken.md"), hostTheme, category)

                // 3. Synthetic PNG Image preview
                let imgModel = model(b)
                await imgModel.open(entry("dashboard-mockup.png"))
                let imgVC = FilePreviewViewController(model: imgModel, theme: theme)
                try emit("atlas-files-image-\(suffix)", wrap(imgVC, theme: theme, titleText: "dashboard-mockup.png"), hostTheme, category)

                // 4. PDF Open Locally placeholder
                let pdfModel = model(b)
                await pdfModel.open(entry("release-notes.pdf"))
                let pdfVC = FilePreviewViewController(model: pdfModel, theme: theme)
                try emit("atlas-files-pdf-\(suffix)", wrap(pdfVC, theme: theme, titleText: "release-notes.pdf"), hostTheme, category)

                // 5. Missing file Not Found error state
                let nfModel = model(b)
                nfModel.showNotFound(path: "/home/me/fieldnotes/src/MissingModule.swift")
                let nfVC = FilePreviewViewController(model: nfModel, theme: theme)
                try emit("atlas-files-notfound-\(suffix)", wrap(nfVC, theme: theme, titleText: "MissingModule.swift"), hostTheme, category)

                // 6. Code target line highlight (#958)
                let codeModel = model(b)
                await codeModel.open(entry("SyncPipelineCoordinator.swift"), lineTarget: FilePreviewLineTarget(start: 14, end: 18))
                let codeVC = FilePreviewViewController(model: codeModel, theme: theme)
                try emit("atlas-files-code-highlight-\(suffix)", wrap(codeVC, theme: theme, titleText: "SyncPipelineCoordinator.swift"), hostTheme, category)
                XCTAssertNotNil(codeVC.highlightedLineRange)

                // 7. Mermaid Fullscreen Viewer (complex flowchart TD + CJK)
                let measurer = MermaidTextMeasurer(category: category)
                let laid = try MermaidLayoutEngine.layout(
                    complexMermaid,
                    options: MermaidTextMeasurer.layoutOptions(category: category),
                    measure: { measurer.measure($0, fontSize: $1, maxWidth: $2) }
                ).get()
                let fullVC = MermaidFullscreenViewController(source: complexMermaid, diagram: laid, theme: theme)
                try emit("atlas-files-mermaid-fullscreen-\(suffix)", fullVC, hostTheme, category)
            }
        }
    }
}
#endif
