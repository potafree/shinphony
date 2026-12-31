import Foundation
#if canImport(UIKit)
import HostRender
import ShinDesign
import ShinFiles
import ShinModels
import UIKit
import XCTest
@testable import FilesUI

/// Wave F4a (#754, B8–B10): the file browser's Sort and Upload are part of the page (they were bar items, gone when
/// the workspace embeds the browser); swipe actions are readable in Dark; the browser, the folder picker and the
/// rename page are grouped pages whose cards show in Light; the preview and editor bars are one glass with plain
/// buttons; the editor asks before it drops unsaved edits and leaves code text alone.
@MainActor
final class F4FilesUIKitTests: XCTestCase {
    private static let opaque = ShinGlassEnvironment(glassAvailable: false, reduceTransparency: false, increaseContrast: false)
    private static let white = ShinColor(hex: 0xFFFFFF)

    private func find(_ identifier: String, in root: UIView) -> UIView? {
        if root.accessibilityIdentifier == identifier { return root }
        for subview in root.subviews { if let found = find(identifier, in: subview) { return found } }
        return nil
    }

    private func views(in root: UIView) -> [UIView] { [root] + root.subviews.flatMap { views(in: $0) } }

    private func browserBackend() -> FakeBrowserBackendUI {
        let backend = FakeBrowserBackendUI()
        let date = Date(timeIntervalSince1970: 1_700_000_000)
        backend.dirs["/home/user"] = [
            RemoteEntry(name: "docs", path: "/home/user/docs", kind: .directory),
            RemoteEntry(name: "notes.txt", path: "/home/user/notes.txt", kind: .file, size: 512, modified: date),
        ]
        return backend
    }

    private func browser(theme: ShinTheme = .appDark, preview: Bool = false, size: CGSize = CGSize(width: 393, height: 760),
                         category: UIContentSizeCategory = .large) async -> FileBrowserViewController {
        let model = FileBrowserModel(backend: browserBackend(), startPath: "/home/user")
        await model.load()
        let backend = R4aPreviewBackend()
        backend.seed("/home/user/notes.txt", text: "hello")
        let vc = FileBrowserViewController(model: model, theme: theme, previewBackend: preview ? backend : nil)
        // Hosted as the workspace hosts it: a child view, no navigation controller.
        HostRender.host(vc, size: size, theme: theme.isDark ? .dark : .light, contentSizeCategory: category)
        vc.view.layoutIfNeeded()
        vc.tableView.layoutIfNeeded()
        return vc
    }

    // MARK: - Browser

    func testSortAndUploadSitInThePageSoAnEmbeddedBrowserShowsThem() async throws {
        let vc = await browser()
        let sort = try XCTUnwrap(find("files.sort", in: vc.view) as? UIButton)
        let upload = try XCTUnwrap(find("files.upload", in: vc.view) as? UIButton)
        let path = try XCTUnwrap(find("files.pathBar", in: vc.view))
        let pathFrame = path.convert(path.bounds, to: vc.view)
        var lastMaxX = pathFrame.maxX
        for button in [sort, upload] {
            let frame = button.convert(button.bounds, to: vc.view)
            XCTAssertGreaterThanOrEqual(frame.width, 44)
            XCTAssertGreaterThanOrEqual(frame.height, 44)
            XCTAssertLessThanOrEqual(frame.maxX, vc.view.bounds.width)
            XCTAssertEqual(frame.midY, pathFrame.midY, accuracy: 1, "one row with the path")
            XCTAssertGreaterThanOrEqual(frame.minX, lastMaxX - 0.5, "after the path, never over it")
            lastMaxX = frame.maxX
            XCTAssertTrue(button.showsMenuAsPrimaryAction)
            XCTAssertNotNil(button.menu)
        }
        XCTAssertEqual(upload.menu?.children.map(\.title), ["New Folder", "New File", "Upload from Files", "Upload from Photos"])
        XCTAssertGreaterThan(pathFrame.width, 150, "the path keeps most of the row")
        XCTAssertTrue((vc.navigationItem.rightBarButtonItems ?? []).isEmpty, "not only in a bar that an embedded page does not have")
    }

    func testSwipeRenameIsReadableInDarkAndLight() async throws {
        for theme in [ShinTheme.appDark, ShinTheme.appLight] {
            let vc = await browser(theme: theme)
            let swipe = try XCTUnwrap(vc.tableView(vc.tableView, trailingSwipeActionsConfigurationForRowAt: IndexPath(row: 0, section: 0)))
            let rename = try XCTUnwrap(swipe.actions.first { $0.title == "Rename" })
            XCTAssertEqual(rename.backgroundColor, theme.swipeNeutral.uiColor)
            XCTAssertNotEqual(rename.backgroundColor, theme.accent.uiColor, "white on the Dark accent is white on white")
            XCTAssertGreaterThanOrEqual(Self.white.contrast(with: theme.swipeNeutral), 4.5)
            XCTAssertEqual(swipe.actions.first?.style, .destructive)
        }
    }

    func testBrowserIsAGroupedPageWhoseCardsShowInLight() async throws {
        for theme in [ShinTheme.appDark, ShinTheme.appLight] {
            let vc = await browser(theme: theme)
            XCTAssertEqual(vc.view.backgroundColor, theme.groupedListBackground.uiColor)
            XCTAssertEqual(vc.tableView.backgroundColor, theme.groupedListBackground.uiColor)
            let cell = try XCTUnwrap(vc.tableView.cellForRow(at: IndexPath(row: 0, section: 0)))
            XCTAssertEqual(cell.backgroundConfiguration?.backgroundColor, theme.raised.uiColor)
            XCTAssertNotEqual(theme.groupedListBackground, theme.raised, "a card differs from the page")
            XCTAssertEqual(vc.searchField.backgroundColor, theme.groupedFieldBackground.uiColor)
        }
    }

    func testWideLayoutNeedsSomethingToPreviewWith() async {
        let size = CGSize(width: 1024, height: 768)
        let plain = await browser(preview: false, size: size)
        XCTAssertFalse(plain.isTwoColumnActive, "no preview backend: no empty 60% pane")
        XCTAssertTrue(plain.previewPane.isHidden)
        XCTAssertEqual(plain.listPane.frame.width, 1024, accuracy: 0.5)
        let split = await browser(preview: true, size: size)
        XCTAssertTrue(split.isTwoColumnActive)
        XCTAssertFalse(split.previewPane.isHidden)
    }

    func testRowMenuOffersCopyPathAndKeepsDeleteLast() async throws {
        let vc = await browser()
        var copied: [String] = []
        vc.copyText = { copied.append($0) }
        let file = try XCTUnwrap(vc.model.visibleEntries.first { $0.name == "notes.txt" })
        let folder = try XCTUnwrap(vc.model.visibleEntries.first { $0.name == "docs" })
        XCTAssertEqual(vc.contextMenuActions(for: file).map(\.title), ["Rename", "Copy path", "Download", "Delete"])
        XCTAssertEqual(vc.contextMenuActions(for: folder).map(\.title), ["Rename", "Copy path", "Delete"])
        XCTAssertTrue(try XCTUnwrap(vc.contextMenuActions(for: file).last).attributes.contains(.destructive))
        vc.copyPath(of: file)
        XCTAssertEqual(copied, ["/home/user/notes.txt"])
    }

    func testRenameFieldIsPaddedOnBothSidesOnAGroupedPage() async throws {
        for theme in [ShinTheme.appDark, ShinTheme.appLight] {
            let model = FileBrowserModel(backend: browserBackend(), startPath: "/home/user")
            await model.load()
            let vc = FileBrowserRenameViewController(model: model, theme: theme)
            HostRender.host(UINavigationController(rootViewController: vc), size: CGSize(width: 393, height: 600),
                            theme: theme.isDark ? .dark : .light)
            let left = try XCTUnwrap(vc.textField.leftView)
            let right = try XCTUnwrap(vc.textField.rightView)
            XCTAssertFalse(left === right, "one view cannot be on both sides; the left padding was lost")
            XCTAssertEqual(left.bounds.width, CGFloat(ShinSpacing.md))
            XCTAssertEqual(right.bounds.width, CGFloat(ShinSpacing.md))
            XCTAssertEqual(vc.view.backgroundColor, theme.groupedListBackground.uiColor)
            XCTAssertEqual(vc.textField.backgroundColor, theme.raised.uiColor)
            XCTAssertEqual(vc.textField.smartQuotesType, .no)
            XCTAssertEqual(vc.textField.autocapitalizationType, UITextAutocapitalizationType.none)
        }
    }

    // MARK: - Folder picker

    private func pickerBackend() -> UIKitFakeBackend {
        let backend = UIKitFakeBackend()
        backend.dirs["/home/user"] = [
            RawDirectoryEntry(name: "docs", kind: .directory),
            RawDirectoryEntry(name: "notes.txt", kind: .file),
        ]
        backend.dirs["/home/user/docs"] = []
        return backend
    }

    private func picker(theme: ShinTheme, backend: UIKitFakeBackend, size: CGSize = CGSize(width: 393, height: 760),
                        category: UIContentSizeCategory = .large, path: String = "/home/user")
        async -> (UINavigationController, DirectoryPickerViewController) {
        let lister = DirectoryLister(backend: backend)
        let server = DirectoryPickerServer(
            id: "s1",
            list: { path, hidden in try await lister.load(path, includeHidden: hidden) },
            realPath: { path in try await backend.realPath(path) })
        let model = DirectoryPickerModel(server: server, options: DirectoryPickerOptions(showFiles: true))
        let vc = DirectoryPickerViewController(model: model, theme: theme) { _ in }
        let nav = UINavigationController(rootViewController: vc)
        HostRender.host(nav, size: size, theme: theme.isDark ? .dark : .light, contentSizeCategory: category)
        await model.load(path)
        nav.view.setNeedsLayout()
        nav.view.layoutIfNeeded()
        return (nav, vc)
    }

    func testPickerLeavesTheNavigationBarToTheSystem() async {
        let (nav, vc) = await picker(theme: .appDark, backend: pickerBackend())
        vc.viewWillAppear(false)
        let untouched = UINavigationBar()
        XCTAssertEqual(nav.navigationBar.standardAppearance.backgroundColor, untouched.standardAppearance.backgroundColor,
                       "no hand-made opaque bar (D2: bars are the system's glass)")
        XCTAssertNil(nav.navigationBar.scrollEdgeAppearance)
        XCTAssertNil(nav.navigationBar.compactAppearance)
        XCTAssertTrue(vc.navigationItem.shinBarNeverMinimizes, "Choose and Cancel stay on screen")
    }

    func testPickerIsAGroupedPageWithVisibleCardsFieldAndAPlainSwitch() async throws {
        for theme in [ShinTheme.appDark, ShinTheme.appLight] {
            let (_, vc) = await picker(theme: theme, backend: pickerBackend())
            XCTAssertEqual(vc.view.backgroundColor, theme.groupedListBackground.uiColor)
            let table = try XCTUnwrap(find("dirpicker.table", in: vc.view) as? UITableView)
            XCTAssertEqual(table.backgroundColor, theme.groupedListBackground.uiColor)
            table.layoutIfNeeded()
            let cell = try XCTUnwrap(table.visibleCells.first)
            XCTAssertEqual(cell.backgroundConfiguration?.backgroundColor, theme.raised.uiColor)
            let filter = try XCTUnwrap(find("dirpicker.filter", in: vc.view))
            XCTAssertEqual(filter.backgroundColor, theme.groupedFieldBackground.uiColor)
            XCTAssertNotEqual(theme.groupedFieldBackground, theme.groupedListBackground, "the field shows on the page")
            let toggle = try XCTUnwrap(find("dirpicker.hiddenToggle", in: vc.view))
            for control in views(in: toggle).compactMap({ $0 as? UISwitch }) {
                // The spec's "grey block behind the switch" is ShinSwitch's own off track, clipped to the
                // switch's pill (checked in the render); the picker adds nothing behind it.
                XCTAssertTrue(control.layer.masksToBounds)
                XCTAssertTrue(control.superview is ShinSwitch)
            }
        }
    }

    func testPickerErrorGrowsWithItsTextInsteadOfBeingCutAt44() async throws {
        let backend = pickerBackend()
        backend.deniedPaths = ["/home/user/a-folder-with-a-rather-long-name-that-cannot-be-read"]
        let (nav, vc) = await picker(
            theme: .appDark, backend: backend, size: CGSize(width: 320, height: 760),
            category: .accessibilityExtraExtraExtraLarge,
            path: "/home/user/a-folder-with-a-rather-long-name-that-cannot-be-read")
        let banner = try XCTUnwrap(find("dirpicker.banner", in: vc.view) as? UILabel)
        XCTAssertFalse(banner.isHidden)
        XCTAssertFalse((banner.text ?? "").isEmpty)
        nav.view.layoutIfNeeded()
        let needed = banner.sizeThatFits(CGSize(width: banner.bounds.width, height: .greatestFiniteMagnitude)).height
        XCTAssertGreaterThan(needed, 60, "the fixture wraps at this size")
        XCTAssertGreaterThanOrEqual(banner.bounds.height, needed - 0.5)
        let retry = try XCTUnwrap(find("dirpicker.retry", in: vc.view))
        XCTAssertGreaterThanOrEqual(retry.bounds.height, 44)
        let table = try XCTUnwrap(find("dirpicker.table", in: vc.view))
        XCTAssertGreaterThanOrEqual(table.frame.minY, banner.convert(banner.bounds, to: vc.view).maxY)
    }

    // MARK: - Preview and editor

    private func previewModel() async -> FilePreviewModel {
        let backend = R4aPreviewBackend()
        backend.seed("/workspace/notes.txt", text: "hello")
        backend.seed("/workspace/README.md", text: "# Title\n\n```\nlet x = 1\n```\n")
        let model = FilePreviewModel(backend: backend, directory: "/workspace")
        await model.open(RemoteEntry(name: "notes.txt", path: "/workspace/notes.txt", kind: .file))
        return model
    }

    func testBarButtonsArePlainInsideTheOneGlassBar() async throws {
        let model = await previewModel()
        let preview = FilePreviewViewController(model: model, theme: .appDark)
        preview.glassEnvironment = Self.opaque
        HostRender.host(preview, size: HostRender.Device.iPhone.size, theme: .dark)
        let editor = FilePreviewEditorViewController(model: model, theme: .appDark)
        editor.glassEnvironment = Self.opaque
        HostRender.host(editor, size: HostRender.Device.iPhone.size, theme: .dark)
        for (root, ids, primary) in [
            (preview.view!, ["preview.share", "preview.openTerminal", "preview.edit"], "preview.edit"),
            (editor.view!, ["editor.share", "editor.openTerminal", "editor.save"], "editor.save"),
        ] {
            root.layoutIfNeeded()
            XCTAssertEqual(views(in: root).filter { $0 is UIVisualEffectView }.count, 1)
            for id in ids {
                let button = try XCTUnwrap(find(id, in: root))
                XCTAssertFalse(button is ShinGlassButton, "\(id): glass does not sit on glass (D2)")
                let action = try XCTUnwrap(button as? ShinTextAction, id)
                XCTAssertEqual(action.confirm, id == primary, "\(id): the main action is the 600-weight one")
                XCTAssertGreaterThanOrEqual(button.bounds.height, 44)
            }
        }
    }

    func testEditorLeavesCodeTextAlone() async {
        let editor = FilePreviewEditorViewController(model: await previewModel(), theme: .appDark)
        editor.loadViewIfNeeded()
        let text = editor.editorTextView
        XCTAssertEqual(text.autocorrectionType, .no)
        XCTAssertEqual(text.smartQuotesType, .no)
        XCTAssertEqual(text.smartDashesType, .no)
        XCTAssertEqual(text.smartInsertDeleteType, .no)
        XCTAssertEqual(text.spellCheckingType, .no)
        XCTAssertEqual(text.autocapitalizationType, UITextAutocapitalizationType.none)
    }

    func testDoneWithUnsavedEditsAsksBeforeDroppingThem() async throws {
        let model = await previewModel()
        let editor = FilePreviewEditorViewController(model: model, theme: .appDark)
        editor.glassEnvironment = Self.opaque
        HostRender.host(editor, size: HostRender.Device.iPhone.size, theme: .dark)
        var done = 0
        var asked: [UIAlertController] = []
        editor.onDone = { done += 1 }
        editor.presentDiscardConfirmation = { asked.append($0) }
        // A host test has no application to route a control's target-action, so Done is called directly.
        XCTAssertNotNil(find("editor.done", in: editor.view) as? UIButton)

        editor.doneTapped()
        XCTAssertEqual(done, 1, "nothing edited: Done leaves at once")
        XCTAssertTrue(asked.isEmpty)

        editor.editorTextView.text = "changed"
        editor.textViewDidChange(editor.editorTextView)
        XCTAssertTrue(model.isDirty)
        editor.doneTapped()
        XCTAssertEqual(done, 1, "unsaved edits: Done asks first")
        let alert = try XCTUnwrap(asked.first)
        XCTAssertEqual(alert.actions.map(\.title), ["Discard Changes", "Keep Editing"])
        XCTAssertEqual(alert.actions.map(\.style), [.destructive, .cancel])
        XCTAssertTrue(model.isDirty, "asking changes nothing")

        editor.discardChanges()
        XCTAssertFalse(model.isDirty)
        XCTAssertEqual(model.draft, "hello")
        XCTAssertEqual(editor.editorTextView.text, "hello")
        XCTAssertEqual(done, 2)
    }

    func testPreviewCopiesTheFileText() async throws {
        let preview = FilePreviewViewController(model: await previewModel(), theme: .appDark)
        preview.glassEnvironment = Self.opaque
        var copied: [String] = []
        preview.copyText = { copied.append($0) }
        HostRender.host(preview, size: HostRender.Device.iPhone.size, theme: .dark)
        preview.view.layoutIfNeeded()
        let copy = try XCTUnwrap(find("preview.copy", in: preview.view) as? ShinIconButton)
        XCTAssertFalse(copy.isHidden)
        XCTAssertEqual(copy.accessibilityLabel, "Copy")
        XCTAssertGreaterThanOrEqual(copy.bounds.width, 44)
        XCTAssertGreaterThanOrEqual(copy.bounds.height, 44)
        copy.onTap?()
        XCTAssertEqual(copied, ["hello"])
    }

    func testCodePreviewFollowsTheTextSize() {
        func size(_ category: UIContentSizeCategory) -> CGFloat {
            let text = CodePreviewFormatter.attributed(text: "let x = 1", name: "a.swift", theme: .appDark, category: category)
            return (text.attribute(.font, at: text.length - 1, effectiveRange: nil) as? UIFont)?.pointSize ?? 0
        }
        XCTAssertEqual(size(.large), 13, accuracy: 0.01)
        XCTAssertGreaterThan(size(.accessibilityExtraExtraExtraLarge), 20)
    }

    func testMarkdownCodeFollowsTheTextSize() {
        let normal = FilePreviewViewController.markdownCodeFont(category: .large, weight: .regular)
        let large = FilePreviewViewController.markdownCodeFont(category: .accessibilityExtraExtraExtraLarge, weight: .regular)
        XCTAssertEqual(normal.pointSize, 13, accuracy: 0.01)
        XCTAssertGreaterThan(large.pointSize, 20)
        XCTAssertTrue(large.fontDescriptor.symbolicTraits.contains(.traitMonoSpace))
    }

    /// F4 round 2 (review-round-01): at AX3 the error read "Permissi / on denied" beside Retry. Retry moves under
    /// the message at accessibility sizes, so the message has the full width and words stay whole.
    func testPickerErrorKeepsWordsWholeAtAX3() async throws {
        let size = CGSize(width: 393, height: 852)
        func failed(_ category: UIContentSizeCategory) async throws -> DirectoryPickerViewController {
            let denied = pickerBackend()
            denied.deniedPaths = ["/home/user/private"]
            let (nav, _) = await picker(theme: .appLight, backend: denied, size: size, category: category, path: "/home/user/private")
            nav.view.layoutIfNeeded()
            return try XCTUnwrap(nav.viewControllers.first as? DirectoryPickerViewController)
        }
        let large = try await failed(.accessibilityExtraExtraExtraLarge)
        let label = large.bannerLabel
        let text = try XCTUnwrap(label.text)
        XCTAssertFalse(label.isHidden)
        XCTAssertTrue(large.bannerIsStacked)
        let longest = text.split(separator: " ").map {
            (String($0) as NSString).size(withAttributes: [.font: label.font as Any]).width
        }.max() ?? 0
        XCTAssertLessThanOrEqual(longest, label.bounds.width + 0.5, "\(text): the longest word fits one line")
        let retry = large.retryButton.convert(large.retryButton.bounds, to: large.view)
        let banner = label.convert(label.bounds, to: large.view)
        XCTAssertGreaterThanOrEqual(retry.minY, banner.maxY - 0.5, "Retry is under the message")
        XCTAssertEqual(retry.minX, banner.minX, accuracy: 1)
        XCTAssertGreaterThanOrEqual(retry.height, 44)
        XCTAssertGreaterThan(try XCTUnwrap(large.retryButton.titleLabel).font.pointSize, 30, "Retry follows the page's size")

        let regular = try await failed(.large)
        XCTAssertFalse(regular.bannerIsStacked)
        XCTAssertEqual(regular.retryButton.frame.midY, regular.bannerLabel.frame.midY, accuracy: 1, "one line at standard sizes")
    }

    // MARK: - Renders

    func testF4FilesRenders() async throws {
        var written = 0
        let devices: [(String, CGSize)] = [("iphone", CGSize(width: 393, height: 852)), ("ipad", CGSize(width: 820, height: 760))]
        let themes: [(String, ShinTheme)] = [("light", .appLight), ("dark", .appDark)]
        let sizes: [(String, UIContentSizeCategory)] = [("default", .large), ("ax3", .accessibilityExtraExtraExtraLarge)]
        func write(_ page: String, _ device: String, _ themeName: String, _ sizeName: String, _ vc: UIViewController,
                   _ size: CGSize, _ theme: ShinTheme, _ category: UIContentSizeCategory) throws {
            let data = try HostRender.png(of: vc, size: size, theme: theme.isDark ? .dark : .light, contentSizeCategory: category)
            XCTAssertGreaterThan(data.count, 3000, page)
            if let directory = HostRender.outputDirectory {
                try HostRender.write(data, name: "f4-\(page)-\(device)-\(themeName)-\(sizeName)", to: directory)
                written += 1
            }
        }
        for (device, size) in devices {
            for (themeName, theme) in themes {
                for (sizeName, category) in sizes {
                    let browserModel = FileBrowserModel(backend: browserBackend(), startPath: "/home/user")
                    await browserModel.load()
                    try write("files-embedded", device, themeName, sizeName,
                              FileBrowserViewController(model: browserModel, theme: theme), size, theme, category)

                    let renameModel = FileBrowserModel(backend: browserBackend(), startPath: "/home/user")
                    await renameModel.load()
                    if let entry = renameModel.visibleEntries.first(where: { $0.name == "notes.txt" }) {
                        renameModel.requestRename(entry)
                    }
                    try write("files-rename", device, themeName, sizeName,
                              UINavigationController(rootViewController: FileBrowserRenameViewController(model: renameModel, theme: theme)),
                              size, theme, category)

                    let (pickerNav, _) = await picker(theme: theme, backend: pickerBackend(), size: size, category: category)
                    try write("picker", device, themeName, sizeName, pickerNav, size, theme, category)

                    let denied = pickerBackend()
                    denied.deniedPaths = ["/home/user/private"]
                    let (errorNav, _) = await picker(theme: theme, backend: denied, size: size, category: category, path: "/home/user/private")
                    try write("picker-error", device, themeName, sizeName, errorNav, size, theme, category)

                    let model = await previewModel()
                    let preview = FilePreviewViewController(model: model, theme: theme)
                    preview.glassEnvironment = Self.opaque
                    try write("preview", device, themeName, sizeName, preview, size, theme, category)

                    let editor = FilePreviewEditorViewController(model: await previewModel(), theme: theme)
                    editor.glassEnvironment = Self.opaque
                    try write("editor", device, themeName, sizeName, editor, size, theme, category)
                }
            }
        }
        if HostRender.outputDirectory != nil { XCTAssertEqual(written, 48) }
    }
}
#endif
