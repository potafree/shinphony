#if canImport(UIKit)
import HostRender
import ShinDesign
import UIKit
import XCTest
@testable import SettingsUI

/// A Settings list page with text fields in its last rows (like Voice input keys or notification endpoints).
@MainActor
private final class FieldsListPage: SettingsListViewController {
    let fields: [ShinTextField]
    init() {
        fields = (0 ..< 10).map { ShinTextField(theme: .appLight, label: "Field \($0)") }
        super.init(theme: .appLight)
    }
    required init?(coder: NSCoder) { fatalError() }
    override func numberOfSections(in tableView: UITableView) -> Int { 1 }
    override func tableView(_ tableView: UITableView, numberOfRowsInSection section: Int) -> Int { fields.count }
    override func tableView(_ tableView: UITableView, cellForRowAt indexPath: IndexPath) -> UITableViewCell {
        let cell = UITableViewCell(style: .default, reuseIdentifier: nil)
        let field = fields[indexPath.row]
        field.translatesAutoresizingMaskIntoConstraints = false
        cell.contentView.addSubview(field)
        NSLayoutConstraint.activate([
            field.topAnchor.constraint(equalTo: cell.contentView.topAnchor, constant: 4),
            field.bottomAnchor.constraint(equalTo: cell.contentView.bottomAnchor, constant: -4),
            field.leadingAnchor.constraint(equalTo: cell.contentView.leadingAnchor, constant: 16),
            field.trailingAnchor.constraint(equalTo: cell.contentView.trailingAnchor, constant: -16),
        ])
        return cell
    }
}

/// R7d (Duo run 4): Settings list pages keep the focused field above the keyboard on a short screen.
@MainActor
final class R7dSettingsKeyboardUIKitTests: XCTestCase {
    static let size = CGSize(width: 393, height: 560)
    static let keyboardHeight: CGFloat = 300

    static func postKeyboard(top: CGFloat) {
        NotificationCenter.default.post(
            name: UIResponder.keyboardWillChangeFrameNotification, object: nil,
            userInfo: [
                UIResponder.keyboardFrameEndUserInfoKey: CGRect(x: 0, y: top, width: size.width, height: size.height - top),
                UIResponder.keyboardAnimationDurationUserInfoKey: NSNumber(value: 0),
                UIResponder.keyboardAnimationCurveUserInfoKey: NSNumber(value: UIView.AnimationCurve.easeInOut.rawValue),
            ])
    }

    /// Focuses `field`, raises a keyboard over the bottom 300 pt, and checks the field ends above it.
    static func assertStaysAboveTheKeyboard(_ field: UITextField, in root: UIView, name: String,
                                            file: StaticString = #filePath, line: UInt = #line) {
        NotificationCenter.default.post(name: UITextField.textDidBeginEditingNotification, object: field)
        let top = size.height - keyboardHeight
        postKeyboard(top: top)
        root.layoutIfNeeded()
        let frame = field.convert(field.bounds, to: root)
        XCTAssertLessThanOrEqual(frame.maxY, top + 0.5, "\(name): focused field ends above the keyboard: \(frame)", file: file, line: line)
        XCTAssertGreaterThanOrEqual(frame.minY, 0, "\(name): and is on screen: \(frame)", file: file, line: line)
        postKeyboard(top: size.height)
    }

    func testSettingsListPageKeepsAFocusedFieldAboveTheKeyboard() throws {
        let page = FieldsListPage()
        HostRender.host(UINavigationController(rootViewController: page), size: Self.size, theme: .light)
        page.view.layoutIfNeeded()
        // The lowest row that is on screen before the keyboard comes up.
        let visible = page.tableView.indexPathsForVisibleRows ?? []
        let row = try XCTUnwrap(visible.max())
        let field = page.fields[row.row]
        Self.assertStaysAboveTheKeyboard(field.textField, in: page.view, name: "settings list row \(row.row)")
    }
}
#endif
