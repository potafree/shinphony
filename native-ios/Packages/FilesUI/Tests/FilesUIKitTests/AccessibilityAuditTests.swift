#if canImport(UIKit)
import FilesUI
import HostRender
import ShinDesign
import ShinFiles
import ShinModels
import UIKit
import XCTest
@testable import FilesUI

@MainActor
final class AccessibilityAuditTests: XCTestCase {
    private func assertClean(_ reports: [AccessibilityAuditReport], file: StaticString = #filePath, line: UInt = #line) {
        for report in reports where !report.isClean {
            XCTFail(report.detail(), file: file, line: line)
        }
    }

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

    private func pickerBackend() -> UIKitFakeBackend {
        let backend = UIKitFakeBackend()
        backend.dirs["/home/user"] = [
            RawDirectoryEntry(name: "docs", kind: .directory),
            RawDirectoryEntry(name: "projects", kind: .directory),
            RawDirectoryEntry(name: "notes.txt", kind: .file),
        ]
        backend.dirs["/home/user/docs"] = []
        return backend
    }

    private func pickerServer(_ backend: UIKitFakeBackend) -> DirectoryPickerServer {
        let lister = DirectoryLister(backend: backend)
        return DirectoryPickerServer(
            id: "s1",
            list: { path, includeHidden in try await lister.load(path, includeHidden: includeHidden) },
            realPath: { path in try await backend.realPath(path) })
    }

    private func previewBackend() -> FakePreviewUIKitBackend {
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
        backend.seed("/workspace/notes.txt", text: "hello")
        return backend
    }

    private func previewEntry(_ name: String) -> RemoteEntry {
        RemoteEntry(name: name, path: "/workspace/\(name)", kind: .file)
    }

    func testFileBrowserRenameAndPickerHaveNoAX3OrAX5Violations() async {
        let listModel = FileBrowserModel(backend: browserBackend(), startPath: "/home/user")
        await listModel.load()
        let listReports = AccessibilityAudit.matrix("files-browser") {
            FileBrowserViewController(model: listModel, theme: .shinphonyDark)
        }
        assertClean(listReports)

        let renameModel = FileBrowserModel(backend: browserBackend(), startPath: "/home/user")
        await renameModel.load()
        renameModel.requestRename(RemoteEntry(name: "notes.txt", path: "/home/user/notes.txt", kind: .file))
        let renameReports = AccessibilityAudit.matrix("files-rename") {
            FileBrowserRenameViewController(model: renameModel, theme: .shinphonyDark)
        }
        assertClean(renameReports)

        let backend = pickerBackend()
        let pickerModel = DirectoryPickerModel(
            server: pickerServer(backend), options: DirectoryPickerOptions(showFiles: true))
        await pickerModel.loadRecents()
        await pickerModel.load("/home/user")
        let pickerReports = AccessibilityAudit.matrix("files-picker") {
            DirectoryPickerViewController(model: pickerModel, theme: .shinphonyDark) { _ in }
        }
        assertClean(pickerReports)
    }

    func testFilePreviewAndEditorHaveNoAX3OrAX5Violations() async {
        for name in ["main.dart", "README.md", "notes.txt"] {
            let model = FilePreviewModel(backend: previewBackend(), directory: "/workspace")
            await model.open(previewEntry(name))
            let reports = AccessibilityAudit.matrix("files-preview-\(name)") {
                FilePreviewViewController(model: model, theme: .shinphonyDark)
            }
            assertClean(reports)
        }
        let editModel = FilePreviewModel(backend: previewBackend(), directory: "/workspace")
        await editModel.open(previewEntry("notes.txt"))
        editModel.setDraft("hello world\nedited")
        let editorReports = AccessibilityAudit.matrix("files-editor") {
            FilePreviewEditorViewController(model: editModel, theme: .shinphonyDark)
        }
        assertClean(editorReports)
    }

    func testHostRendersNR78AX3FilesScenes() async throws {
        var written = 0
        for (name, theme, hostTheme) in [
            ("dark", ShinTheme.appDark, HostRender.Theme.dark),
            ("light", ShinTheme.appLight, HostRender.Theme.light),
        ] {
            let model = FileBrowserModel(backend: browserBackend(), startPath: "/home/user")
            await model.load()
            let vc = FileBrowserViewController(model: model, theme: theme)
            let png = try HostRender.png(
                of: vc, size: HostRender.Device.iPhone.size, theme: hostTheme,
                contentSizeCategory: .accessibilityExtraLarge)
            XCTAssertGreaterThan(png.count, 3000)
            if let directory = HostRender.outputDirectory {
                try HostRender.write(png, name: "nr78-files-\(name)", to: directory)
                written += 1
            }
        }
        if HostRender.outputDirectory != nil { XCTAssertEqual(written, 2) }
    }
}
#endif
