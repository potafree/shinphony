import Foundation
#if canImport(UIKit)
import FilesUI
import HostRender
import ShinDesign
import ShinFiles
import UIKit
import XCTest
@testable import FilesUI

final class R4aPreviewBackend: FilePreviewBackend, @unchecked Sendable {
    private let lock = NSLock()
    private var storage: [String: Data] = [:]
    private var writes: [String] = []

    func seed(_ path: String, text: String) { lock.withLock { storage[path] = Data(text.utf8) } }
    func content(_ path: String) -> String? {
        lock.withLock { storage[path].flatMap { String(data: $0, encoding: .utf8) } }
    }
    var writePaths: [String] { lock.withLock { writes } }
    func credential() async throws -> String? { "" }
    func readBytes(path: String, secret: String?) async throws -> Data {
        lock.withLock { storage[path] ?? Data() }
    }
    func writeText(path: String, content: String, secret: String?) async throws {
        lock.withLock {
            storage[path] = Data(content.utf8)
            writes.append(path)
        }
    }
    func createFile(path: String, secret: String?) async throws {}
}

@MainActor
final class FilesR4aUIKitTests: XCTestCase {
    private static let opaqueFallback = ShinGlassEnvironment(
        glassAvailable: false, reduceTransparency: false, increaseContrast: false)

    private func browserBackend() -> FakeBrowserBackendUI {
        let b = FakeBrowserBackendUI()
        let date = Date(timeIntervalSince1970: 1_700_000_000)
        b.dirs["/home/user"] = [
            RemoteEntry(name: "docs", path: "/home/user/docs", kind: .directory),
            RemoteEntry(name: "photo.jpg", path: "/home/user/photo.jpg", kind: .file, size: 2048, modified: date),
            RemoteEntry(name: "notes.txt", path: "/home/user/notes.txt", kind: .file, size: 512, modified: date),
            RemoteEntry(name: "clip.mp4", path: "/home/user/clip.mp4", kind: .file, size: 3 * 1024 * 1024, modified: date),
        ]
        b.dirs["/home/user/docs"] = []
        return b
    }

    private func previewBackend() -> R4aPreviewBackend {
        let b = R4aPreviewBackend()
        b.seed("/workspace/main.dart", text: "import Foundation\nprint(\"hello\")\n")
        b.seed("/workspace/notes.txt", text: "hello")
        b.seed("/home/user/notes.txt", text: "hello")
        return b
    }

    private func browser(
        theme: ShinTheme = .appDark,
        startPath: String = "/home/user",
        withPreview: Bool = false
    ) async -> FileBrowserViewController {
        let model = FileBrowserModel(backend: browserBackend(), startPath: startPath)
        await model.load()
        let vc = FileBrowserViewController(
            model: model, theme: theme,
            previewBackend: withPreview ? previewBackend() : nil)
        return vc
    }

    private func previewEntry(_ name: String) -> RemoteEntry {
        RemoteEntry(name: name, path: "/workspace/\(name)", kind: .file)
    }

    private func previewVC(theme: ShinTheme = .appDark) async -> (FilePreviewViewController, FilePreviewModel) {
        let model = FilePreviewModel(backend: previewBackend(), directory: "/workspace")
        await model.open(previewEntry("notes.txt"))
        let vc = FilePreviewViewController(model: model, theme: theme)
        vc.glassEnvironment = Self.opaqueFallback
        return (vc, model)
    }

    private func editorVC(theme: ShinTheme = .appDark) async -> (FilePreviewEditorViewController, FilePreviewModel) {
        let model = FilePreviewModel(backend: previewBackend(), directory: "/workspace")
        await model.open(previewEntry("notes.txt"))
        let vc = FilePreviewEditorViewController(model: model, theme: theme)
        vc.glassEnvironment = Self.opaqueFallback
        return (vc, model)
    }

    private func findView(identifier: String, in root: UIView) -> UIView? {
        if root.accessibilityIdentifier == identifier { return root }
        for subview in root.subviews {
            if let found = findView(identifier: identifier, in: subview) { return found }
        }
        return nil
    }

    private func allViews(in root: UIView) -> [UIView] {
        var result = [root]
        for subview in root.subviews { result += allViews(in: subview) }
        return result
    }

    private func table(in vc: FileBrowserViewController) -> UITableView? {
        allViews(in: vc.view).compactMap { $0 as? UITableView }.first
    }

    private func cell(_ vc: FileBrowserViewController, row: Int) -> UITableViewCell? {
        guard let table = table(in: vc) else { return nil }
        return table.dataSource?.tableView(table, cellForRowAt: IndexPath(row: row, section: 0))
    }

    func testBreadcrumbPillsScrollHorizontallyAndBoldCurrentFolder() async {
        let vc = await browser(startPath: "/home/user/docs")
        HostRender.host(vc, size: HostRender.Device.iPhone.size, theme: .dark)
        vc.view.layoutIfNeeded()

        let scroll = vc.pathScroll
        XCTAssertEqual(scroll.accessibilityIdentifier, "files.pathBar")
        XCTAssertFalse(scroll.showsHorizontalScrollIndicator)
        let pills = vc.breadcrumbPills
        XCTAssertEqual(pills.count, 4, "root + home + user + docs")
        let current = pills.last!
        XCTAssertEqual(current.titleLabel?.text, "docs")
        XCTAssertGreaterThanOrEqual(current.titleLabel?.font.pointSize ?? 0, 15)
        let traits = current.titleLabel?.font.fontDescriptor.symbolicTraits ?? []
        XCTAssertTrue(traits.contains(.traitBold), "current folder pill is bold")
        let previousTraits = pills[0].titleLabel?.font.fontDescriptor.symbolicTraits ?? []
        XCTAssertFalse(previousTraits.contains(.traitBold), "ancestor pills are not bold")
        XCTAssertEqual(current.titleLabel?.textColor, vc.theme.text.uiColor)
        XCTAssertEqual(pills[0].titleLabel?.textColor, vc.theme.textSecondary.uiColor)
        for pill in pills {
            XCTAssertGreaterThanOrEqual(pill.bounds.height, 44)
            XCTAssertEqual(pill.layer.cornerCurve, .continuous)
            XCTAssertEqual(pill.layer.cornerRadius, pill.bounds.height / 2, accuracy: 1)
        }
        XCTAssertEqual(vc.pathStack.arrangedSubviews.count, pills.count, "pills replace slash separators")
        XCTAssertTrue(vc.pathStack.arrangedSubviews.allSatisfy { $0 is UIButton })
    }

    func testSearchFieldFiltersRowsAndEmptySearchShowsNoMatches() async {
        let vc = await browser()
        HostRender.host(vc, size: HostRender.Device.iPhone.size, theme: .dark)
        guard let search = findView(identifier: "files.search", in: vc.view) as? UISearchTextField else {
            XCTFail("missing search field files.search")
            return
        }
        XCTAssertGreaterThanOrEqual(search.bounds.height, 44)
        XCTAssertTrue(search.allTargets.contains(vc), "search field is wired to editingChanged")
        search.text = "photo"
        vc.searchChanged()
        vc.view.layoutIfNeeded()
        XCTAssertEqual(vc.model.visibleEntries.map(\.name), ["photo.jpg"])
        XCTAssertEqual(table(in: vc)?.numberOfRows(inSection: 0), 1)
        search.text = "zzz"
        vc.searchChanged()
        vc.view.layoutIfNeeded()
        XCTAssertEqual(table(in: vc)?.numberOfRows(inSection: 0), 0)
    }

    func testRegularWidthUsesTwoColumnsList40PercentAndPreviewEmptyStateWithFolderSummary() async {
        let vc = await browser(startPath: "/home/user", withPreview: true)
        HostRender.host(vc, size: CGSize(width: 1024, height: 1366), theme: .light)
        vc.view.layoutIfNeeded()
        XCTAssertTrue(vc.isTwoColumnActive)
        let listPane = vc.listPane
        let previewPane = vc.previewPane
        let listFrame = listPane.convert(listPane.bounds, to: vc.view)
        let previewFrame = previewPane.convert(previewPane.bounds, to: vc.view)
        XCTAssertEqual(listFrame.width / vc.view.bounds.width, 0.40, accuracy: 0.03)
        XCTAssertGreaterThan(previewFrame.width, vc.view.bounds.width * 0.55)
        XCTAssertGreaterThanOrEqual(previewFrame.minX, listFrame.maxX - 1)
        XCTAssertTrue(vc.previewEmptyState.isHidden == false)
        let texts = allViews(in: previewPane).compactMap { ($0 as? UILabel)?.text }
        XCTAssertTrue(texts.contains("Select a file"))
        XCTAssertTrue(texts.contains { $0.contains("4 items") && $0.contains("/home/user") }, "folder summary: \(texts)")
    }

    func testCompactWidthIsSingleColumnWithoutPreviewPane() async {
        let vc = await browser(withPreview: true)
        HostRender.host(vc, size: HostRender.Device.iPhone.size, theme: .dark)
        vc.view.layoutIfNeeded()
        XCTAssertFalse(vc.isTwoColumnActive)
        XCTAssertTrue(vc.previewPane.isHidden)
        let listFrame = vc.listPane.convert(vc.listPane.bounds, to: vc.view)
        XCTAssertEqual(listFrame.width, vc.view.bounds.width, accuracy: 1)
    }

    func testSelectingFileOnRegularLoadsPreviewInRightPane() async {
        let vc = await browser(withPreview: true)
        HostRender.host(vc, size: CGSize(width: 1024, height: 1366), theme: .dark)
        vc.view.layoutIfNeeded()
        guard let table = table(in: vc),
              let row = vc.model.visibleEntries.firstIndex(where: { $0.name == "notes.txt" }) else {
            XCTFail("missing table or notes.txt")
            return
        }
        table.delegate?.tableView?(table, didSelectRowAt: IndexPath(row: row, section: 0))
        for _ in 0..<300 where !allViews(in: vc.previewPane).contains(where: {
            if let textView = $0 as? UITextView { return textView.text.contains("hello") }
            return false
        }) {
            try? await Task.sleep(nanoseconds: 10_000_000)
            vc.view.layoutIfNeeded()
        }
        XCTAssertTrue(vc.previewEmptyState.isHidden, "embedded preview replaces the empty state")
        let previewTexts = allViews(in: vc.previewPane).compactMap { ($0 as? UITextView)?.text }
        XCTAssertTrue(previewTexts.contains { $0.contains("hello") }, "loaded preview content: \(previewTexts)")
        XCTAssertEqual(vc.selectedEntry?.name, "notes.txt")
    }

    func testRowIconsUseTextSecondaryAndMetadataIsMonoDotRightAlignedOnRegular() async {
        let theme = ShinTheme.appLight
        let vc = await browser(theme: theme)
        HostRender.host(vc, size: CGSize(width: 1024, height: 1366), theme: .light)
        vc.view.layoutIfNeeded()
        guard let row = vc.model.visibleEntries.firstIndex(where: { $0.name == "photo.jpg" }),
              let fileCell = cell(vc, row: row) as? FileBrowserCell else {
            XCTFail("missing FileBrowserCell")
            return
        }
        fileCell.layoutIfNeeded()
        XCTAssertEqual(fileCell.iconView.tintColor, theme.textSecondary.uiColor)
        XCTAssertEqual(fileCell.iconView.image?.renderingMode, .alwaysTemplate)
        XCTAssertEqual(fileCell.nameLabel.font, ShinTypography.font(for: .body, category: .large))
        XCTAssertEqual(fileCell.nameLabel.numberOfLines, 0)
        XCTAssertEqual(fileCell.metadataLabel.font, ShinTypography.font(for: .monoMeta, category: .large))
        let metadataText = fileCell.metadataLabel.text ?? ""
        XCTAssertTrue(metadataText.contains("2\u{00A0}KB"), "size is one non-breaking unit: \(metadataText)")
        let units = metadataText.components(separatedBy: " · ")
        XCTAssertEqual(units.count, 2, "metadata wraps only at the middle-dot separators: \(metadataText)")
        XCTAssertTrue(units.allSatisfy { !$0.contains(" ") }, "no regular spaces inside size/date units: \(metadataText)")
        XCTAssertTrue(units.last?.contains("\u{2011}") ?? false, "date hyphens are non-breaking: \(metadataText)")
        XCTAssertEqual(fileCell.metadataLabel.textAlignment, .right)
        let cellFrame = fileCell.metadataLabel.convert(fileCell.metadataLabel.bounds, to: fileCell.contentView)
        let cellBounds = fileCell.contentView.bounds
        XCTAssertLessThanOrEqual(abs(cellFrame.maxX - (cellBounds.maxX - 16)), 2.0, "metadata right edge \(cellFrame) in \(cellBounds)")

        let compact = await browser(theme: theme)
        HostRender.host(compact, size: HostRender.Device.iPhone.size, theme: .light)
        compact.view.layoutIfNeeded()
        guard let compactRow = compact.model.visibleEntries.firstIndex(where: { $0.name == "photo.jpg" }),
              let compactCell = cell(compact, row: compactRow) as? FileBrowserCell else {
            XCTFail("missing compact FileBrowserCell")
            return
        }
        compactCell.layoutIfNeeded()
        XCTAssertEqual(compactCell.metadataLabel.textAlignment, .left)
        let nameFrame = compactCell.nameLabel.convert(compactCell.nameLabel.bounds, to: compactCell.contentView)
        let metaFrame = compactCell.metadataLabel.convert(compactCell.metadataLabel.bounds, to: compactCell.contentView)
        XCTAssertGreaterThanOrEqual(metaFrame.minY, nameFrame.maxY - 1, "metadata stacks under the name on compact")
    }

    func testPreviewActionBarIsSingleGlassOpaqueFallbackWithShareTerminalEdit() async {
        let (vc, model) = await previewVC()
        var shared: RemoteEntry?
        var terminal: RemoteEntry?
        var edited = 0
        vc.onShare = { shared = $0 }
        vc.onOpenInTerminal = { terminal = $0 }
        vc.onEdit = { edited += 1 }
        HostRender.host(vc, size: HostRender.Device.iPhone.size, theme: .dark)
        vc.view.layoutIfNeeded()
        let bars = allViews(in: vc.view).compactMap { $0 as? UIVisualEffectView }
        XCTAssertEqual(bars.count, 1, "exactly one glass bar on preview")
        guard let bar = bars.first else { return }
        XCTAssertEqual(bar.accessibilityIdentifier, "preview.actionBar")
        XCTAssertTrue(ShinGlass.isOpaqueFallback(bar), "test forces the opaque fallback")
        let share = findView(identifier: "preview.share", in: vc.view) as? UIButton
        let open = findView(identifier: "preview.openTerminal", in: vc.view) as? UIButton
        let edit = findView(identifier: "preview.edit", in: vc.view) as? UIButton
        XCTAssertEqual(share?.configuration?.title, "Share")
        XCTAssertEqual(open?.configuration?.title, "Open in terminal")
        XCTAssertEqual(edit?.configuration?.title, "Edit")
        for button in [share, open, edit].compactMap({ $0 }) {
            XCTAssertGreaterThanOrEqual(button.bounds.height, 44)
            XCTAssertGreaterThanOrEqual(button.bounds.width, 44)
        }
        (share as? ShinButtonBase)?.tapForTesting()
        (open as? ShinButtonBase)?.tapForTesting()
        (edit as? ShinButtonBase)?.tapForTesting()
        XCTAssertEqual(shared?.name, "notes.txt")
        XCTAssertEqual(terminal?.name, "notes.txt")
        XCTAssertEqual(edited, 1)
        // Content layer is plain (not glass): the text view sits outside the action bar.
        let content = findView(identifier: "preview.code", in: vc.view) ?? findView(identifier: "preview.markdown", in: vc.view)
        XCTAssertNotNil(content)
        var ancestor = content?.superview
        while let current = ancestor {
            XCTAssertFalse(current is UIVisualEffectView, "content layer must not be glass")
            ancestor = current.superview
        }
        XCTAssertEqual(vc.view.backgroundColor, vc.theme.canvas.uiColor)
        XCTAssertNotNil(model.current)
    }

    func testEditorActionBarIsSingleGlassOpaqueFallbackWithShareTerminalSave() async {
        let (vc, model) = await editorVC()
        var shared: RemoteEntry?
        var terminal: RemoteEntry?
        vc.onShare = { shared = $0 }
        vc.onOpenInTerminal = { terminal = $0 }
        vc.editorTextView.text = "updated"
        vc.textViewDidChange(vc.editorTextView)
        HostRender.host(vc, size: HostRender.Device.iPhone.size, theme: .dark)
        vc.view.layoutIfNeeded()
        let bars = allViews(in: vc.view).compactMap { $0 as? UIVisualEffectView }
        XCTAssertEqual(bars.count, 1, "exactly one glass bar on editor")
        guard let bar = bars.first else { return }
        XCTAssertEqual(bar.accessibilityIdentifier, "editor.actionBar")
        XCTAssertTrue(ShinGlass.isOpaqueFallback(bar))
        let share = findView(identifier: "editor.share", in: vc.view) as? UIButton
        let open = findView(identifier: "editor.openTerminal", in: vc.view) as? UIButton
        let save = findView(identifier: "editor.save", in: vc.view) as? UIButton
        XCTAssertEqual(share?.configuration?.title, "Share")
        XCTAssertEqual(open?.configuration?.title, "Open in terminal")
        XCTAssertEqual(save?.configuration?.title, "Save")
        for button in [share, open, save].compactMap({ $0 }) {
            XCTAssertGreaterThanOrEqual(button.bounds.height, 44)
        }
        (share as? ShinButtonBase)?.tapForTesting()
        (open as? ShinButtonBase)?.tapForTesting()
        (save as? ShinButtonBase)?.tapForTesting()
        for _ in 0..<300 where model.isSaving || model.isDirty {
            try? await Task.sleep(nanoseconds: 10_000_000)
        }
        XCTAssertEqual(shared?.name, "notes.txt")
        XCTAssertEqual(terminal?.name, "notes.txt")
        XCTAssertFalse(model.isDirty)
    }

    func testActionBarStacksVerticallyAtAX3() async {
        let (vc, _) = await previewVC()
        HostRender.host(vc, size: HostRender.Device.iPhone.size, theme: .dark, contentSizeCategory: .accessibilityExtraExtraExtraLarge)
        vc.view.layoutIfNeeded()
        let share = findView(identifier: "preview.share", in: vc.view)!
        let open = findView(identifier: "preview.openTerminal", in: vc.view)!
        let edit = findView(identifier: "preview.edit", in: vc.view)!
        let frames = [share, open, edit].map { $0.convert($0.bounds, to: vc.view) }
        XCTAssertLessThan(frames[0].maxY, frames[1].minY, "Share above Open in terminal at AX3")
        XCTAssertLessThan(frames[1].maxY, frames[2].minY, "Open in terminal above Edit at AX3")
        for frame in frames {
            XCTAssertGreaterThanOrEqual(frame.minX, -0.5)
            XCTAssertLessThanOrEqual(frame.maxX, vc.view.bounds.width + 0.5)
        }
    }

    func testIPadPortraitAX3CollapsesToSingleColumnAndLandscapeKeepsTwoColumns() async {
        let portrait = await browser(withPreview: true)
        HostRender.host(
            portrait, size: CGSize(width: 834, height: 1194), theme: .light,
            contentSizeCategory: .accessibilityExtraExtraExtraLarge)
        portrait.view.layoutIfNeeded()
        XCTAssertFalse(portrait.isTwoColumnActive, "834 pt at AX text sizes collapses to a single column")
        XCTAssertTrue(portrait.previewPane.isHidden)
        let portraitList = portrait.listPane.convert(portrait.listPane.bounds, to: portrait.view)
        XCTAssertEqual(portraitList.width, portrait.view.bounds.width, accuracy: 1)

        let landscape = await browser(withPreview: true)
        HostRender.host(
            landscape, size: CGSize(width: 1366, height: 1024), theme: .dark,
            contentSizeCategory: .accessibilityExtraExtraExtraLarge)
        landscape.view.layoutIfNeeded()
        XCTAssertTrue(landscape.isTwoColumnActive, "1366 pt at AX text sizes keeps two columns")
    }

    func testR4aHostRendersFilesMatrix() async throws {
        let glass = Self.opaqueFallback
        let devices: [(String, CGSize)] = [
            ("iphone", HostRender.Device.iPhone.size),
            ("ipad-landscape-1366x1024", CGSize(width: 1366, height: 1024)),
            ("ipad-portrait-834x1194", CGSize(width: 834, height: 1194)),
        ]
        var written = 0
        func write(_ vc: UIViewController, name: String, size: CGSize, render: HostRender.Theme,
                   category: UIContentSizeCategory) throws {
            let data = try HostRender.png(of: vc, size: size, theme: render, contentSizeCategory: category)
            XCTAssertGreaterThan(data.count, 3000, name)
            if let dir = HostRender.outputDirectory {
                try HostRender.write(data, name: name, to: dir)
                written += 1
            }
        }
        for render in HostRender.Theme.allCases {
            let label = render == .dark ? "appDark" : "appLight"
            let theme = render == .dark ? ShinTheme.appDark : ShinTheme.appLight
            for (device, size) in devices {
                for (categoryLabel, category) in [("default", UIContentSizeCategory.large),
                                                  ("ax3", UIContentSizeCategory.accessibilityExtraExtraExtraLarge)] {
                    let vc = await browser(theme: theme, withPreview: true)
                    vc.glassEnvironment = glass
                    try write(vc, name: "browser-list-\(device)-\(label)-\(categoryLabel)",
                              size: size, render: render, category: category)

                    let selected = await browser(theme: theme, withPreview: true)
                    selected.glassEnvironment = glass
                    HostRender.host(selected, size: size, theme: render, contentSizeCategory: category)
                    if let table = table(in: selected),
                       let row = selected.model.visibleEntries.firstIndex(where: { $0.name == "notes.txt" }) {
                        table.delegate?.tableView?(table, didSelectRowAt: IndexPath(row: row, section: 0))
                        for _ in 0..<300 where !allViews(in: selected.view).contains(where: {
                            ($0 as? UITextView)?.text.contains("hello") == true
                        }) {
                            try? await Task.sleep(nanoseconds: 10_000_000)
                        }
                    }
                    try write(selected, name: "browser-selected-\(device)-\(label)-\(categoryLabel)",
                              size: size, render: render, category: category)

                    let (preview, _) = await previewVC(theme: theme)
                    preview.glassEnvironment = glass
                    try write(preview, name: "preview-\(device)-\(label)-\(categoryLabel)",
                              size: size, render: render, category: category)

                    let (editor, _) = await editorVC(theme: theme)
                    editor.glassEnvironment = glass
                    try write(editor, name: "editor-\(device)-\(label)-\(categoryLabel)",
                              size: size, render: render, category: category)
                }
            }
        }
        if HostRender.outputDirectory != nil { XCTAssertEqual(written, 48) }
    }

    func testRegularTwoColumnAccessibilityAuditCleanAtAX3() async {
        let vc = await browser(theme: .appLight, withPreview: true)
        let reports = AccessibilityAudit.matrix(
            "files-r4a-split", sizes: [CGSize(width: 834, height: 1194)],
            categories: [.accessibilityExtraLarge], theme: .light) {
            let fresh = FileBrowserViewController(
                model: FileBrowserModel(backend: self.browserBackend(), startPath: "/home/user"),
                theme: .appLight, previewBackend: self.previewBackend())
            return fresh
        }
        for report in reports where !report.isClean {
            XCTFail(report.detail())
        }
        XCTAssertNotNil(vc)
    }
}
#endif
