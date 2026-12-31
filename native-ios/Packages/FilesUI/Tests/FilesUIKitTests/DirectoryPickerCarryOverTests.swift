import Foundation
#if canImport(UIKit)
import FilesUI
import ShinDesign
import ShinFiles
import ShinModels
import UIKit
import XCTest
@testable import FilesUI

@MainActor
final class DirectoryPickerCarryOverTests: XCTestCase {
    private func makeVC(path: String) async -> DirectoryPickerViewController {
        let backend = CarryOverBackend()
        backend.dirs[path] = [RawDirectoryEntry(name: "docs", kind: .directory)]
        let lister = DirectoryLister(backend: backend)
        let server = DirectoryPickerServer(
            id: "s1",
            list: { p, includeHidden in try await lister.load(p, includeHidden: includeHidden) },
            realPath: { p in p }
        )
        let vc = DirectoryPickerViewController(
            model: DirectoryPickerModel(server: server, options: DirectoryPickerOptions()),
            theme: .shinphonyDark
        ) { _ in }
        vc.loadViewIfNeeded()
        vc.view.frame = CGRect(x: 0, y: 0, width: 393, height: 852)
        await vc.model.load(path)
        vc.view.layoutIfNeeded()
        return vc
    }

    func testPathBarHasNoDoubleSeparatorAfterRoot() async {
        let vc = await makeVC(path: "/home/user")
        let separators = labels(in: vc.view).filter { $0.accessibilityIdentifier == "dirpicker.pathSeparator" }
        XCTAssertEqual(separators.count, 1, "root segment is itself '/', so no separator may follow it; only home/user gets one")
        XCTAssertTrue(separators.allSatisfy { $0.text == "/" })
        let names = labels(in: vc.view).map(\.text)
        XCTAssertTrue(names.contains("home"))
        XCTAssertTrue(names.contains("user"))
    }

    func testShowHiddenAndFilterAlignWithGroupedSectionInset() async {
        let vc = await makeVC(path: "/home/user")
        let table = try! XCTUnwrap(findTable(in: vc.view))
        table.reloadData()
        vc.view.layoutIfNeeded()
        let cell = table.cellForRow(at: IndexPath(row: 0, section: 0))
            ?? table.visibleCells.first
            ?? table.dataSource?.tableView(table, cellForRowAt: IndexPath(row: 0, section: 0))
        let cellContentFrame = cell?.contentView.convert(cell!.contentView.bounds, to: vc.view)
        let hidden = try! XCTUnwrap(findView(identifier: "dirpicker.hiddenToggle", in: vc.view))
        let filter = try! XCTUnwrap(findView(identifier: "dirpicker.filter", in: vc.view))
        guard let cellContentFrame else {
            XCTFail("no listing cell to measure the grouped inset from")
            return
        }
        XCTAssertEqual(hidden.frame.minX, cellContentFrame.minX, accuracy: 1.5)
        XCTAssertEqual(filter.frame.minX, cellContentFrame.minX, accuracy: 1.5)
        XCTAssertEqual(hidden.frame.maxX, vc.view.bounds.width - cellContentFrame.minX, accuracy: 1.5)
        XCTAssertEqual(filter.frame.maxX, vc.view.bounds.width - cellContentFrame.minX, accuracy: 1.5)
    }

    private func labels(in view: UIView) -> [UILabel] {
        var result: [UILabel] = []
        if let label = view as? UILabel { result.append(label) }
        for subview in view.subviews { result += labels(in: subview) }
        return result
    }

    private func findTable(in view: UIView) -> UITableView? {
        if let table = view as? UITableView { return table }
        for subview in view.subviews {
            if let found = findTable(in: subview) { return found }
        }
        return nil
    }

    private func findView(identifier: String, in view: UIView) -> UIView? {
        if view.accessibilityIdentifier == identifier { return view }
        for subview in view.subviews {
            if let found = findView(identifier: identifier, in: subview) { return found }
        }
        return nil
    }
}

final class CarryOverBackend: RemoteDirectoryBackend, @unchecked Sendable {
    var dirs: [String: [RawDirectoryEntry]] = [:]
    func realPath(_ path: String) async throws -> String { path }
    func listRaw(_ path: String) async throws -> [RawDirectoryEntry] { dirs[path] ?? [] }
}
#endif
