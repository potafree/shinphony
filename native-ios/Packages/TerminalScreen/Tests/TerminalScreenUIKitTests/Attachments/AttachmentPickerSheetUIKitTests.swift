#if canImport(UIKit)
import HostRender
import ShinDesign
import UIKit
import XCTest
@testable import TerminalScreen

/// NR-52b: the attach menu lists photos/videos and files, and the clipboard
/// entry only when the clipboard has an image.
@MainActor
final class AttachmentPickerSheetUIKitTests: XCTestCase {
    func testThePickerSheetOffersPhotosAndFilesAndTheClipboardOnlyWithAnImage() {
        let withImage = AttachmentPickerSheetViewController(theme: .shinphonyDark, hasClipboardImage: true)
        HostRender.host(withImage, size: HostRender.Device.iPhone.size, theme: .dark)
        XCTAssertEqual(withImage.items.map(\.source), [.clipboardImage, .photos, .editImage, .files])
        XCTAssertEqual(withImage.tableView.numberOfRows(inSection: 0), 4)

        let withoutImage = AttachmentPickerSheetViewController(theme: .shinphonyDark, hasClipboardImage: false)
        HostRender.host(withoutImage, size: HostRender.Device.iPhone.size, theme: .dark)
        XCTAssertEqual(withoutImage.items.map(\.source), [.photos, .editImage, .files])
        XCTAssertEqual(withoutImage.tableView.numberOfRows(inSection: 0), 3)
        XCTAssertEqual(withoutImage.items.map(\.title), ["Choose photos or videos", "Edit an image", "Choose files"])
    }

    func testTappingAPickerRowChoosesThatSource() throws {
        let sheet = AttachmentPickerSheetViewController(theme: .shinphonyDark, hasClipboardImage: false)
        var selected: [AttachmentPickerSource] = []
        sheet.onSelect = { selected.append($0) }
        HostRender.host(sheet, size: HostRender.Device.iPhone.size, theme: .dark)
        sheet.tableView(sheet.tableView, didSelectRowAt: IndexPath(row: 0, section: 0))
        XCTAssertEqual(selected, [.photos])
    }
}
#endif
