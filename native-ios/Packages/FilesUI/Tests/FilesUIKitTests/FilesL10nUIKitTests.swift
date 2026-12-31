#if canImport(UIKit)
import Foundation
import HostRender
import ShinDesign
import ShinFiles
import ShinL10n
import ShinModels
import UIKit
import XCTest
@testable import FilesUI

/// #906 PR 3 (criterion 3.2): the file browser, directory picker and file preview switch live on `applyLanguage()`
/// and never touch remote content: file names and the previewed code stay byte for byte as the server sent them.
@MainActor
final class FilesL10nUIKitTests: XCTestCase {
    override func setUp() async throws {
        try await super.setUp()
        ShinL10n.setLanguage(.english, notify: false)
    }

    override func tearDown() async throws {
        ShinL10n.setLanguage(.english, notify: false)
        try await super.tearDown()
    }

    private func assertClean(_ reports: [AccessibilityAuditReport], file: StaticString = #filePath, line: UInt = #line) {
        for report in reports where !report.isClean {
            XCTFail(report.detail(), file: file, line: line)
        }
    }

    private func allViews(_ root: UIView) -> [UIView] {
        [root] + root.subviews.flatMap { allViews($0) }
    }

    /// Every user-visible string reachable from `controller`: its title, bar items, labels, buttons, text views,
    /// accessibility labels and menu entries.
    private func texts(of controller: UIViewController) -> [String] {
        var found: [String] = []
        if let title = controller.title { found.append(title) }
        if let title = controller.navigationItem.title { found.append(title) }
        for item in (controller.navigationItem.leftBarButtonItems ?? []) + (controller.navigationItem.rightBarButtonItems ?? []) {
            if let title = item.title { found.append(title) }
            if let label = item.accessibilityLabel { found.append(label) }
        }
        for view in allViews(controller.view) {
            if let label = view as? UILabel, let text = label.text { found.append(text) }
            if let field = view as? UITextField {
                if let text = field.text { found.append(text) }
                if let placeholder = field.placeholder { found.append(placeholder) }
            }
            if let text = (view as? UITextView)?.text { found.append(text) }
            if let button = view as? UIButton {
                if let title = button.configuration?.title { found.append(title) }
                if let title = button.title(for: .normal) { found.append(title) }
                for child in button.menu?.children ?? [] { found.append(child.title) }
            }
            if let label = view.accessibilityLabel { found.append(label) }
        }
        return found
    }

    private let code = """
    import Foundation

    struct Preview {
        let title = "Files"
        func render() -> String { title }
    }
    """

    private func browserBackend() -> FakeBrowserBackendUI {
        let backend = FakeBrowserBackendUI()
        let date = Date(timeIntervalSince1970: 1_700_000_000)
        backend.dirs["/home/user"] = [
            RemoteEntry(name: "docs", path: "/home/user/docs", kind: .directory),
            RemoteEntry(name: "notes.txt", path: "/home/user/notes.txt", kind: .file, size: 512, modified: date),
        ]
        backend.dirs["/home/user/docs"] = []
        return backend
    }

    private func pickerBackend() -> UIKitFakeBackend {
        let backend = UIKitFakeBackend()
        backend.dirs["/home/user"] = []
        return backend
    }

    private func previewBackend() -> FakePreviewUIKitBackend {
        let backend = FakePreviewUIKitBackend()
        backend.seed("/workspace/main.swift", text: code)
        return backend
    }

    private func hosted(_ controller: UIViewController) {
        HostRender.host(UINavigationController(rootViewController: controller), size: HostRender.Device.iPhone.size,
                        theme: .dark)
    }

    private func menuTitles(_ controller: UIViewController, identifier: String) -> [String] {
        allViews(controller.view).compactMap { $0 as? UIButton }.filter { $0.accessibilityIdentifier == identifier }
            .flatMap { ($0.menu?.children ?? []).map(\.title) }
    }

    func testFileBrowserSwitchesLiveAndKeepsRemoteNames() async {
        let model = FileBrowserModel(backend: browserBackend(), startPath: "/home/user")
        await model.load()
        let browser = FileBrowserViewController(model: model, theme: .shinphonyDark)
        hosted(browser)
        XCTAssertTrue(texts(of: browser).contains("Add"), "\(texts(of: browser))")
        XCTAssertTrue(menuTitles(browser, identifier: "files.upload").contains("New Folder"))

        let expected: [(AppLanguage, String, String, String)] = [
            (.simplifiedChinese, "添加", "新建文件夹", "排序"),
            (.traditionalChinese, "新增", "新增資料夾", "排序"),
        ]
        for (language, add, newFolder, sort) in expected {
            ShinL10n.setLanguage(language, notify: false)
            browser.applyLanguage()
            browser.view.layoutIfNeeded()
            let found = texts(of: browser)
            XCTAssertTrue(found.contains(add), "\(language.rawValue): \(found)")
            XCTAssertTrue(found.contains(sort), "\(language.rawValue): \(found)")
            XCTAssertTrue(menuTitles(browser, identifier: "files.upload").contains(newFolder), language.rawValue)
            XCTAssertFalse(found.contains("Add"), "\(language.rawValue): no English left on the browser")
            XCTAssertTrue(found.contains("docs") && found.contains("notes.txt"), "remote names stay raw")
        }
        ShinL10n.setLanguage(.english, notify: false)
        browser.applyLanguage()
        XCTAssertTrue(texts(of: browser).contains("Add"))
    }

    func testEmptyFolderAndDirectoryPickerRenderInZhHansAndZhHantAndPassAX3Audit() async {
        let emptyModel = FileBrowserModel(backend: browserBackend(), startPath: "/home/user/docs")
        await emptyModel.load()
        let lister = DirectoryLister(backend: pickerBackend())
        let pickerModel = DirectoryPickerModel(
            server: DirectoryPickerServer(
                id: "s1", list: { path, hidden in try await lister.load(path, includeHidden: hidden) },
                realPath: { $0 }),
            options: DirectoryPickerOptions(showFiles: false))
        await pickerModel.load("/home/user")
        let expected: [(AppLanguage, String, String)] = [
            (.simplifiedChinese, "这里没有文件", "这里没有文件夹"),
            (.traditionalChinese, "這裡沒有檔案", "這裡沒有資料夾"),
        ]
        for (language, noFiles, noFolders) in expected {
            ShinL10n.setLanguage(language, notify: false)
            let name = language.rawValue
            let browser = FileBrowserViewController(model: emptyModel, theme: .shinphonyDark)
            hosted(browser)
            XCTAssertTrue(texts(of: browser).contains(noFiles), "\(name): \(texts(of: browser))")
            let picker = DirectoryPickerViewController(model: pickerModel, theme: .shinphonyDark) { _ in }
            hosted(picker)
            XCTAssertTrue(texts(of: picker).contains(noFolders), "\(name): \(texts(of: picker))")

            let sizes = [CGSize(width: 320, height: 852), HostRender.Device.iPhone.size]
            let categories: [UIContentSizeCategory] = [.large, .accessibilityExtraLarge]
            assertClean(AccessibilityAudit.matrix("files-l10n-browser-\(name)", sizes: sizes, categories: categories) {
                FileBrowserViewController(model: emptyModel, theme: .shinphonyDark)
            })
            assertClean(AccessibilityAudit.matrix("files-l10n-picker-\(name)", sizes: sizes, categories: categories) {
                DirectoryPickerViewController(model: pickerModel, theme: .shinphonyDark) { _ in }
            })
        }
    }

    func testFilePreviewSwitchesLiveAndKeepsTheCodeBufferByteForByte() async {
        let model = FilePreviewModel(backend: previewBackend(), directory: "/workspace")
        await model.open(RemoteEntry(name: "main.swift", path: "/workspace/main.swift", kind: .file))
        let preview = FilePreviewViewController(model: model, theme: .shinphonyDark)
        hosted(preview)
        XCTAssertTrue(texts(of: preview).contains("Share"), "\(texts(of: preview))")
        let rendered = texts(of: preview).first { $0.contains("struct Preview") }
        XCTAssertNotNil(rendered, "the code is on screen: \(texts(of: preview))")
        XCTAssertTrue(rendered?.contains("let title = \"Files\"") == true)

        let expected: [(AppLanguage, String, String)] = [
            (.simplifiedChinese, "共享", "在终端中打开"),
            (.traditionalChinese, "分享", "在終端機中開啟"),
        ]
        for (language, share, terminal) in expected {
            ShinL10n.setLanguage(language, notify: false)
            preview.applyLanguage()
            preview.view.layoutIfNeeded()
            let found = texts(of: preview)
            XCTAssertTrue(found.contains(share), "\(language.rawValue): \(found)")
            XCTAssertTrue(found.contains(terminal), "\(language.rawValue): \(found)")
            XCTAssertFalse(found.contains("Share"), "\(language.rawValue): no English left in the action bar")
            XCTAssertEqual(found.first { $0.contains("struct Preview") }, rendered,
                           "\(language.rawValue): the code buffer is untouched")
            XCTAssertEqual(model.draft, code, "\(language.rawValue): the model draft is untouched")
        }
        let editor = FilePreviewEditorViewController(model: model, theme: .shinphonyDark)
        ShinL10n.setLanguage(.traditionalChinese, notify: false)
        hosted(editor)
        XCTAssertTrue(texts(of: editor).contains("儲存"), "\(texts(of: editor))")
        XCTAssertTrue(texts(of: editor).contains(code))
    }

    /// Tier A evidence: the file browser in zh-Hans Dark, zh-Hant Light and zh-Hans at AX3 (`HOSTRENDER_OUT`).
    func testHostRendersFileBrowserInChinese() async throws {
        let model = FileBrowserModel(backend: browserBackend(), startPath: "/home/user")
        await model.load()
        var written = 0
        let variants: [(String, AppLanguage, ShinTheme, HostRender.Theme, UIContentSizeCategory)] = [
            ("zh-Hans-dark", .simplifiedChinese, .appDark, .dark, .large),
            ("zh-Hant-light", .traditionalChinese, .appLight, .light, .large),
            ("zh-Hans-ax3", .simplifiedChinese, .appDark, .dark, .accessibilityExtraLarge),
        ]
        for (variant, language, theme, host, category) in variants {
            ShinL10n.setLanguage(language, notify: false)
            let data = try HostRender.png(
                of: UINavigationController(rootViewController: FileBrowserViewController(model: model, theme: theme)),
                size: HostRender.Device.iPhone.size, theme: host, contentSizeCategory: category)
            XCTAssertGreaterThan(data.count, 5_000)
            if let directory = HostRender.outputDirectory {
                try HostRender.write(data, name: "i18n-file-browser-\(variant)", to: directory)
            }
            written += 1
        }
        XCTAssertEqual(written, 3)
    }
}
#endif
