#if canImport(UIKit)
import Foundation
import HostRender
import ShinDesign
import ShinFiles
import UIKit
import XCTest
@testable import FilesUI

/// Issue #895 (Line B — FilesUI): RED-first regression tests for
/// - P0-2: FileBrowser listPane/previewPane pinned to view.safeAreaLayoutGuide on Duo
/// - P1-3: FileBrowser create/rename sheets use .formSheet (440x300 / 440x280) + compact fitted detent
/// - P1-4: DirectoryPicker .insetGrouped tableView pinned to view edges (preserving 16pt corners on Duo)
/// - P1-6: FilePreview middle-truncates path metadata without .byClipping, and FileBrowser pathScroll fades overflow
@MainActor
final class AtlasFixBFilesUIKitTests: XCTestCase {
    private func find(_ identifier: String, in root: UIView) -> UIView? {
        if root.accessibilityIdentifier == identifier { return root }
        for child in root.subviews { if let found = find(identifier, in: child) { return found } }
        return nil
    }

    private func allLabels(in root: UIView) -> [UILabel] {
        var result: [UILabel] = []
        if let label = root as? UILabel { result.append(label) }
        for child in root.subviews { result += allLabels(in: child) }
        return result
    }

    private func browserBackend() -> FakeBrowserBackendUI {
        let b = FakeBrowserBackendUI()
        let date = Date(timeIntervalSince1970: 1_763_492_760)
        b.dirs["/home/me/projects/shinphony/fieldnotes"] = [
            RemoteEntry(name: "src", path: "/home/me/projects/shinphony/fieldnotes/src", kind: .directory, modified: date),
            RemoteEntry(name: "Card.tsx", path: "/home/me/projects/shinphony/fieldnotes/Card.tsx", kind: .file, size: 420, modified: date),
        ]
        return b
    }

    // MARK: - P0-2: FileBrowser Duo safeArea

    func testFileBrowserListAndPreviewPanesRespectDuoSafeArea() async throws {
        let model = FileBrowserModel(backend: browserBackend(), startPath: "/home/me/projects/shinphony/fieldnotes")
        await model.load()
        let previewBackend = R4aPreviewBackend()
        let vc = FileBrowserViewController(model: model, theme: .appDark, previewBackend: previewBackend)
        HostRender.host(vc, size: CGSize(width: 466, height: 678), theme: .dark)
        vc.view.setNeedsLayout()
        vc.view.layoutIfNeeded()

        let viewSafe = vc.view.safeAreaLayoutGuide
        let listSafe = vc.listPane.safeAreaLayoutGuide
        func pinned(_ constraints: [NSLayoutConstraint], _ item: AnyObject, _ attr: NSLayoutConstraint.Attribute, to target: AnyObject) -> Bool {
            constraints.contains { c in
                let a = (c.firstItem === item && c.firstAttribute == attr && c.secondItem === target && c.secondAttribute == attr)
                let b = (c.secondItem === item && c.secondAttribute == attr && c.firstItem === target && c.firstAttribute == attr)
                return a || b
            }
        }
        XCTAssertTrue(pinned(vc.view.constraints, vc.listPane, .leading, to: vc.view), "compact listPane pins to view.leading so .insetGrouped table keeps 16pt Duo corners")
        XCTAssertTrue(pinned(vc.view.constraints, vc.listPane, .trailing, to: vc.view), "compact listPane pins to view.trailing so .insetGrouped table keeps 16pt Duo corners")
        XCTAssertTrue(pinned(vc.listPane.constraints, vc.headerStack, .leading, to: listSafe), "headerStack leading must pin to listPane.safeAreaLayoutGuide")
        XCTAssertTrue(pinned(vc.listPane.constraints, vc.headerStack, .trailing, to: listSafe), "headerStack trailing must pin to listPane.safeAreaLayoutGuide so '+' and Search clear Duo right rail")
        XCTAssertTrue(pinned(vc.view.constraints, vc.previewPane, .trailing, to: viewSafe), "previewPane trailing must pin to view.safeAreaLayoutGuide")
        let upload = try XCTUnwrap(find("files.upload", in: vc.view))
        XCTAssertLessThanOrEqual(upload.convert(upload.bounds, to: vc.listPane).maxX, vc.listPane.bounds.maxX + 0.5)
        XCTAssertLessThanOrEqual(vc.searchField.convert(vc.searchField.bounds, to: vc.listPane).maxX, vc.listPane.bounds.maxX + 0.5)
    }

    // MARK: - P1-3: FileBrowser create/rename .formSheet + compact detent

    func testFileBrowserRenameUsesFormSheetInsteadOfPageSheet() async throws {
        let model = FileBrowserModel(backend: browserBackend(), startPath: "/home/me/projects/shinphony/fieldnotes")
        await model.load()
        let vc = FileBrowserViewController(model: model, theme: .appDark)
        var captured: UINavigationController?
        vc.onPresentSheet = { captured = $0 }
        HostRender.host(vc, size: CGSize(width: 1032, height: 1376), theme: .dark)
        vc.view.layoutIfNeeded()
        vc.tableView.layoutIfNeeded()

        let swipe = try XCTUnwrap(vc.tableView(vc.tableView, trailingSwipeActionsConfigurationForRowAt: IndexPath(row: 0, section: 0)))
        let renameAction = try XCTUnwrap(swipe.actions.first { $0.title == "Rename" })
        renameAction.handler(renameAction, vc.view) { _ in }

        let presented = try XCTUnwrap(captured, "expected rename sheet presentation")
        XCTAssertEqual(
            presented.modalPresentationStyle,
            .formSheet,
            "FileBrowserRenameViewController must present as .formSheet (not .pageSheet, which ignores preferredContentSize on iPad)"
        )
        XCTAssertEqual(presented.preferredContentSize.width, 440, accuracy: 0.5)
        XCTAssertEqual(presented.preferredContentSize.height, 280, accuracy: 2.0)
    }

    func testFileBrowserCreateAndRenamePresentationsHonorIPadSizeAndCompactFittedDetent() async throws {
        let model = FileBrowserModel(backend: browserBackend(), startPath: "/home/me/projects/shinphony/fieldnotes")
        await model.load()
        model.requestCreation(of: .file)

        let createIPad = FileBrowserCreateViewController(model: model, theme: .appDark, kind: .file)
            .makePresentation(compactWidth: false)
        XCTAssertEqual(createIPad.modalPresentationStyle, .formSheet)
        XCTAssertEqual(createIPad.preferredContentSize.width, 440, accuracy: 0.5)
        XCTAssertEqual(createIPad.preferredContentSize.height, 300, accuracy: 2.0)

        let createCompact = FileBrowserCreateViewController(model: model, theme: .appDark, kind: .file)
            .makePresentation(compactWidth: true)
        XCTAssertEqual(createCompact.modalPresentationStyle, .formSheet)
        let createSheet = try XCTUnwrap(createCompact.sheetPresentationController)
        XCTAssertEqual(createSheet.detents.map(\.identifier), [FileBrowserCreateViewController.fitDetentIdentifier, .large])
        XCTAssertTrue(createSheet.prefersGrabberVisible)

        let renameIPad = FileBrowserRenameViewController(model: model, theme: .appDark)
            .makePresentation(compactWidth: false)
        XCTAssertEqual(renameIPad.modalPresentationStyle, .formSheet)
        XCTAssertEqual(renameIPad.preferredContentSize.width, 440, accuracy: 0.5)
        XCTAssertEqual(renameIPad.preferredContentSize.height, 280, accuracy: 2.0)

        let renameCompact = FileBrowserRenameViewController(model: model, theme: .appDark)
            .makePresentation(compactWidth: true)
        XCTAssertEqual(renameCompact.modalPresentationStyle, .formSheet)
        let renameSheet = try XCTUnwrap(renameCompact.sheetPresentationController)
        XCTAssertEqual(renameSheet.detents.map(\.identifier), [FileBrowserRenameViewController.fitDetentIdentifier, .large])
        XCTAssertTrue(renameSheet.prefersGrabberVisible)
    }

    func testTierAHostRendersForAtlasFixBFiles() async throws {
        guard let dir = HostRender.outputDirectory else { return }
        let model = FileBrowserModel(backend: browserBackend(), startPath: "/home/me/projects/shinphony/fieldnotes")
        await model.load()
        let browserVC = FileBrowserViewController(model: model, theme: .appDark)
        let browserPng = try HostRender.png(of: browserVC, size: CGSize(width: 393, height: 852), theme: .dark)
        try HostRender.write(browserPng, name: "atlas-fix-b-files-browser-iphone", to: dir)

        let previewBackend = R4aPreviewBackend()
        let path = "/home/me/projects/shinphony/fieldnotes/src/Card.tsx"
        previewBackend.seed(path, text: "export function Card({ title }: { title: string }) {\n  return <article>{title}</article>;\n}\n")
        let previewModel = FilePreviewModel(backend: previewBackend, directory: "/home/me/projects/shinphony/fieldnotes/src")
        await previewModel.open(RemoteEntry(
            name: "Card.tsx", path: path, kind: .file, size: 420,
            modified: Date(timeIntervalSince1970: 1_763_492_760)
        ))
        let previewVC = FilePreviewViewController(model: previewModel, theme: .appDark)
        let previewPng = try HostRender.png(of: previewVC, size: CGSize(width: 393, height: 852), theme: .dark)
        try HostRender.write(previewPng, name: "atlas-fix-b-files-preview-iphone", to: dir)

        model.requestCreation(of: .file)
        let createNav = FileBrowserCreateViewController(model: model, theme: .appDark, kind: .file)
            .makePresentation(compactWidth: false)
        let createPng = try HostRender.png(of: createNav, size: FileBrowserCreateViewController.formSheetSize, theme: .dark)
        try HostRender.write(createPng, name: "atlas-fix-b-files-create-ipad-sheet", to: dir)

        if let entry = model.visibleEntries.first(where: { $0.name == "Card.tsx" }) {
            model.requestRename(entry)
        }
        let renameNav = FileBrowserRenameViewController(model: model, theme: .appDark)
            .makePresentation(compactWidth: false)
        let renamePng = try HostRender.png(of: renameNav, size: FileBrowserRenameViewController.formSheetSize, theme: .dark)
        try HostRender.write(renamePng, name: "atlas-fix-b-files-rename-ipad-sheet", to: dir)
    }

    // MARK: - P1-4: DirectoryPicker .insetGrouped pinned to view edges on Duo

    func testDirectoryPickerPinsInsetGroupedTableToViewEdgesOnDuo() async throws {
        let backend = UIKitFakeBackend()
        backend.dirs["/home/me/fieldnotes"] = [
            RawDirectoryEntry(name: "src", kind: .directory),
            RawDirectoryEntry(name: "tests", kind: .directory),
        ]
        let lister = DirectoryLister(backend: backend)
        let server = DirectoryPickerServer(
            id: "prod",
            list: { path, hidden in try await lister.load(path, includeHidden: hidden) },
            realPath: { path in try await backend.realPath(path) }
        )
        let model = DirectoryPickerModel(server: server, options: DirectoryPickerOptions(showFiles: false))
        let vc = DirectoryPickerViewController(model: model, theme: .appDark) { _ in }
        vc.additionalSafeAreaInsets = UIEdgeInsets(top: 0, left: 0, bottom: 0, right: 68)
        HostRender.host(vc, size: CGSize(width: 466, height: 678), theme: .dark)
        await model.load("/home/me/fieldnotes")
        vc.view.setNeedsLayout()
        vc.view.layoutIfNeeded()

        let table = try XCTUnwrap(find("dirpicker.table", in: vc.view) as? UITableView)
        XCTAssertEqual(
            table.frame.width,
            466,
            accuracy: 0.5,
            "DirectoryPicker UITableView(.insetGrouped) must pin horizontally to view edges (not safeArea/layoutMargins) so UIKit preserves 16pt rounded corners on Duo"
        )
        let safe = vc.view.safeAreaLayoutGuide.layoutFrame
        let filter = try XCTUnwrap(find("dirpicker.filter", in: vc.view))
        XCTAssertLessThanOrEqual(
            filter.convert(filter.bounds, to: vc.view).maxX,
            safe.maxX + 0.5,
            "filterField must still clear Duo right rail"
        )
    }

    // MARK: - P1-6: FilePreview metadata middle-truncates path & FileBrowser pathScroll fades overflow

    func testFilePreviewPathMetadataMiddleTruncatesWithoutHardClipping() async throws {
        let backend = R4aPreviewBackend()
        let path = "/home/me/fieldnotes/src/Card.tsx"
        backend.seed(path, text: "export function Card() { return null; }\n")
        let model = FilePreviewModel(backend: backend, directory: "/home/me/fieldnotes/src")
        let entry = RemoteEntry(
            name: "Card.tsx",
            path: path,
            kind: .file,
            size: 420,
            modified: Date(timeIntervalSince1970: 1_763_492_760)
        )
        await model.open(entry)

        let vc = FilePreviewViewController(model: model, theme: .appDark)
        HostRender.host(vc, size: CGSize(width: 393, height: 852), theme: .dark)
        vc.view.layoutIfNeeded()

        let pathLabel = try XCTUnwrap(
            allLabels(in: vc.view).first { $0.text == path },
            "expected metadata label displaying the file path"
        )
        XCTAssertEqual(
            pathLabel.lineBreakMode,
            .byTruncatingMiddle,
            "path metadata must middle-truncate instead of hard .byClipping mid-glyph"
        )
        let margins = vc.view.layoutMarginsGuide.layoutFrame
        let labelFrame = pathLabel.convert(pathLabel.bounds, to: vc.view)
        XCTAssertLessThanOrEqual(
            labelFrame.maxX,
            margins.maxX + 0.5,
            "path metadata label must fit inside header width without clipping off-screen (maxX=\(labelFrame.maxX), marginsMaxX=\(margins.maxX))"
        )
    }

    func testFileBrowserBreadcrumbPathScrollAppliesFadeMaskWhenOverflowing() async throws {
        let model = FileBrowserModel(backend: browserBackend(), startPath: "/home/me/projects/shinphony/fieldnotes")
        await model.load()
        let vc = FileBrowserViewController(model: model, theme: .appDark)
        HostRender.host(vc, size: CGSize(width: 393, height: 852), theme: .dark)
        vc.view.setNeedsLayout()
        vc.view.layoutIfNeeded()

        XCTAssertEqual(vc.pathScroll.contentInsetAdjustmentBehavior, .never, "pathScroll must disable automatic inset adjustment so Duo nav bar never pushes breadcrumbs out of view")
        XCTAssertGreaterThan(vc.pathScroll.contentSize.width, vc.pathScroll.bounds.width, "deep path must overflow pathScroll on iPhone")
        XCTAssertGreaterThan(vc.pathScroll.contentOffset.x, 1, "scrolled right to keep current folder pill visible")
        let mask = try XCTUnwrap(
            vc.pathContainer.layer.mask as? CAGradientLayer,
            "overflowing pathContainer must apply a gradient fade mask so the leading '/' pill is never hard-sliced"
        )
        XCTAssertGreaterThan(mask.frame.size.height, 0, "fade mask height must stay positive so breadcrumbs never disappear")
        XCTAssertEqual(mask.frame.size.width, vc.pathContainer.bounds.width, accuracy: 0.5)
    }
}
#endif
