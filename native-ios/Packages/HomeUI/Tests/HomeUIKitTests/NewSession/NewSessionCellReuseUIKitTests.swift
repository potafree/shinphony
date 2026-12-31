import Foundation
#if canImport(UIKit)
import HostRender
import Sessions
import ShinDesign
import ShinModels
import UIKit
import XCTest
@testable import HomeUI

/// Issue #856: `UIListContentView` cells must never lose their content view when the table reuses them (a folder
/// pick calls `reloadForm()`), and hiding the keyboard must not collapse the sheet back to `.medium`.
@MainActor
final class NewSessionCellReuseUIKitTests: XCTestCase {
    private let size = CGSize(width: 393, height: 852)

    private func probe() -> NewSessionProbe {
        NewSessionProbe(
            supportedKinds: [.herdr, .rex, .tmux],
            herdrSpaces: [HerdrSpace(id: "sp1", name: "proj", live: 1)],
            tmuxSessions: ["main", "work"])
    }

    private func makePanel(
        theme: ShinTheme = .shinphonyDark,
        presenter: @escaping NewSessionFolderPickerPresenter = { _, _, _ in }
    ) -> NewSessionViewController {
        let model = NewSessionModel(
            probe: probe(),
            operationId: "0123456789abcdef0123456789abcdef",
            nowMillis: { 1_763_250_000_000 })
        let vc = NewSessionViewController(
            theme: theme,
            model: model,
            creator: FakeNewSessionCreator(),
            presentFolderPicker: presenter,
            computerName: "Mac mini")
        HostRender.host(vc, size: size, theme: theme.isDark ? .dark : .light)
        vc.configureSheetPresentation()
        vc.view.layoutIfNeeded()
        return vc
    }

    private func findCell(in root: UIView, identifier: String) -> UITableViewCell? {
        if let cell = root as? UITableViewCell, cell.accessibilityIdentifier == identifier { return cell }
        for subview in root.subviews {
            if let cell = findCell(in: subview, identifier: identifier) { return cell }
        }
        return nil
    }

    /// Visible text drawn by the cell's content view. Mac Catalyst renders a `UIListContentConfiguration` as
    /// `UILabel`s directly in `contentView`, the iOS simulator uses a `UIListContentView`; this accepts either.
    private func visibleContentText(in cell: UITableViewCell) -> String? {
        var parts: [String] = []
        func walk(_ view: UIView) {
            if let label = view as? UILabel, let text = label.text, !text.isEmpty,
               !label.isHidden, label.alpha > 0, label.bounds.width > 0, label.bounds.height > 0 {
                parts.append(text)
            }
            view.subviews.forEach(walk)
        }
        walk(cell.contentView)
        return parts.isEmpty ? nil : parts.joined(separator: " / ")
    }

    private func assertValueAndCheckCellsShowText(
        _ vc: NewSessionViewController, _ context: String,
        file: StaticString = #filePath, line: UInt = #line
    ) {
        let identifiers = [
            "newSession.computer", "newSession.folder", "newSession.space",
            "newSession.kind.herdr", "newSession.kind.rex", "newSession.kind.tmux",
        ]
        for identifier in identifiers {
            guard let cell = findCell(in: vc.view, identifier: identifier) else {
                XCTFail("\(context): no cell \(identifier)", file: file, line: line)
                continue
            }
            let text = visibleContentText(in: cell)
            XCTAssertNotNil(
                text,
                "\(context): \(identifier) has no visible content -> the row is blank",
                file: file, line: line)
            XCTAssertFalse(text?.isEmpty ?? true, "\(context): \(identifier) text is empty", file: file, line: line)
        }
    }

    /// A folder pick calls `reloadForm()`, which throws every cell into the reuse queue. Each value/check cell is
    /// built with only `UIListContentConfiguration`, so it must keep UIKit's `UIListContentView` attached.
    func testReloadingAfterFolderPickKeepsAllValueAndCheckCellsAttachedWithVisibleText() throws {
        var completion: ((String?) -> Void)?
        let presenter: NewSessionFolderPickerPresenter = { _, _, done in completion = done }
        let vc = makePanel(presenter: presenter)

        assertValueAndCheckCellsShowText(vc, "before folder pick")

        vc.openFolderPicker()
        let picked = try XCTUnwrap(completion, "the folder picker presenter was not asked to present")
        picked("/home/user/quotr")
        vc.view.layoutIfNeeded()

        XCTAssertEqual(vc.folderValueText, "/home/user/quotr")
        assertValueAndCheckCellsShowText(vc, "after folder pick")
    }

    /// R9 (#712) opens the sheet large; hiding the keyboard (tapping Folder, or Done) must not snap it to `.medium`
    /// and push the `Run with` rows below the fold.
    func testKeyboardHideAfterOpeningLargeDoesNotCollapseSheetToMedium() throws {
        let vc = makePanel()
        let sheet = try XCTUnwrap(vc.sheetPresentationController)
        XCTAssertEqual(sheet.selectedDetentIdentifier, .large, "the form opens large on iPhone")

        NotificationCenter.default.post(
            name: UIResponder.keyboardWillShowNotification, object: nil,
            userInfo: [
                UIResponder.keyboardFrameEndUserInfoKey: NSValue(
                    cgRect: CGRect(x: 0, y: size.height - 336, width: size.width, height: 336)),
                UIResponder.keyboardAnimationDurationUserInfoKey: NSNumber(value: 0),
                UIResponder.keyboardAnimationCurveUserInfoKey: NSNumber(value: UIView.AnimationCurve.easeInOut.rawValue),
            ])
        XCTAssertEqual(sheet.selectedDetentIdentifier, .large)

        NotificationCenter.default.post(
            name: UIResponder.keyboardWillHideNotification, object: nil,
            userInfo: [
                UIResponder.keyboardAnimationDurationUserInfoKey: NSNumber(value: 0),
                UIResponder.keyboardAnimationCurveUserInfoKey: NSNumber(value: UIView.AnimationCurve.easeInOut.rawValue),
            ])

        XCTAssertFalse(vc.keyboardVisible)
        XCTAssertEqual(sheet.selectedDetentIdentifier, .large,
                       "hiding the keyboard must not collapse the sheet to .medium")
    }
}
#endif
