#if canImport(UIKit)
import OnboardingUI
import ShinDesign
import ShinModels
import UIKit
import XCTest

/// MO-1: the SSH-config import sheet answers through a `SheetHandle`, which keeps the sheet weakly; a closure that
/// captured the sheet itself would keep the import page alive after dismissal.
@MainActor
final class SheetHandleLifetimeTests: XCTestCase {
    func testSshConfigImportPageIsReleasedAfterImport() {
        weak var weakPage: OpenSshImportViewController?
        weak var weakSheet: UIViewController?
        autoreleasepool {
            let handle = SheetHandle()
            let page = OpenSshImportViewController(
                theme: .appDark, existing: [],
                onImport: { _ in handle.dismiss() }, onCancel: { handle.dismiss() })
            weakPage = page
            let sheet = UINavigationController(rootViewController: page)
            sheet.modalPresentationStyle = .formSheet
            weakSheet = sheet
            handle.attach(sheet)
        }
        RunLoop.current.run(until: Date().addingTimeInterval(0.05))
        XCTAssertNil(weakPage, "the import page outlived its sheet")
        XCTAssertNil(weakSheet, "the sheet outlived its page")
    }
}
#endif
