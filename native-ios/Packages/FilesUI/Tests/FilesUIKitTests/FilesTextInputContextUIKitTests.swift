import Foundation
#if canImport(UIKit)
import HostRender
import ShinDesign
import ShinFiles
import UIKit
import XCTest
@testable import FilesUI

/// #906 §2.2: the file editor keeps the code keyboard (`.codeEditor`); browser search uses the general bucket.
@MainActor
final class FilesTextInputContextUIKitTests: XCTestCase {
    func testRespondersExposeDistinctPublicTextInputContextIdentifiersAndSafeTraits() async {
        let backend = R4aPreviewBackend()
        backend.seed("/workspace/notes.txt", text: "hello")
        let model = FilePreviewModel(backend: backend, directory: "/workspace")
        await model.open(RemoteEntry(name: "notes.txt", path: "/workspace/notes.txt", kind: .file))
        let editor = FilePreviewEditorViewController(model: model, theme: .appDark)
        editor.loadViewIfNeeded()
        XCTAssertEqual(editor.editorTextView.textInputContextIdentifier, "net.potafree.shinphony.input.code")
        XCTAssertEqual(editor.editorTextView.smartQuotesType, .no)
        XCTAssertEqual(editor.editorTextView.smartDashesType, .no)
        XCTAssertEqual(editor.editorTextView.autocorrectionType, .no)
        XCTAssertEqual(editor.editorTextView.autocapitalizationType, .none)
    }

    /// #906 PR 3: the remaining Files fields keep the general bucket (names and search), never the code one.
    func testBrowserSearchPickerFilterAndNameFieldsKeepTheGeneralBucket() async {
        let backend = FakeBrowserBackendUI()
        backend.dirs["/home/user"] = [RemoteEntry(name: "notes.txt", path: "/home/user/notes.txt", kind: .file)]
        let model = FileBrowserModel(backend: backend, startPath: "/home/user")
        await model.load()
        let browser = FileBrowserViewController(model: model, theme: .appDark)
        browser.loadViewIfNeeded()
        XCTAssertEqual(browser.searchField.textInputContextIdentifier, "net.potafree.shinphony.input.general")
        XCTAssertEqual(browser.searchField.autocorrectionType, .no)
        let create = FileBrowserCreateViewController(model: model, theme: .appDark, kind: .file)
        create.loadViewIfNeeded()
        XCTAssertEqual(create.textField.textInputContextIdentifier, "net.potafree.shinphony.input.general")
        model.requestRename(RemoteEntry(name: "notes.txt", path: "/home/user/notes.txt", kind: .file))
        let rename = FileBrowserRenameViewController(model: model, theme: .appDark)
        rename.loadViewIfNeeded()
        XCTAssertEqual(rename.textField.textInputContextIdentifier, "net.potafree.shinphony.input.general")
    }
}
#endif
