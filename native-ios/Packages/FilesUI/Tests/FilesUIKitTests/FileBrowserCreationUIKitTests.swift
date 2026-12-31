import Foundation
#if canImport(UIKit)
import FilesUI
import HostRender
import ShinDesign
import ShinFiles
import UIKit
import XCTest
@testable import FilesUI

/// Wave W1-f (#789): the Add menu exposes New File / New Folder, the UIKit
/// prompt surfaces validation errors, and the prompt renders in Dark/Light/AX3.
@MainActor
final class FileBrowserCreationUIKitTests: XCTestCase {
    private func find(_ identifier: String, in root: UIView) -> UIView? {
        if root.accessibilityIdentifier == identifier { return root }
        for subview in root.subviews { if let found = find(identifier, in: subview) { return found } }
        return nil
    }

    private func backend() -> FakeBrowserBackendUI {
        let b = FakeBrowserBackendUI()
        let date = Date(timeIntervalSince1970: 1_700_000_000)
        b.dirs["/home/user"] = [
            RemoteEntry(name: "docs", path: "/home/user/docs", kind: .directory),
            RemoteEntry(name: "notes.txt", path: "/home/user/notes.txt", kind: .file, size: 512, modified: date),
        ]
        return b
    }

    private func browser(theme: ShinTheme) async -> FileBrowserViewController {
        let model = FileBrowserModel(backend: backend(), startPath: "/home/user")
        await model.load()
        let vc = FileBrowserViewController(model: model, theme: theme)
        HostRender.host(vc, size: HostRender.Device.iPhone.size, theme: theme.isDark ? .dark : .light, contentSizeCategory: .large)
        vc.view.layoutIfNeeded()
        return vc
    }

    private func wrap(_ vc: UIViewController, theme: ShinTheme, titleText: String) -> UIViewController {
        let container = UIViewController()
        container.view.backgroundColor = theme.canvas.uiColor
        let header = UIView()
        header.backgroundColor = theme.canvas.uiColor
        header.translatesAutoresizingMaskIntoConstraints = false
        container.view.addSubview(header)
        let title = UILabel()
        title.text = titleText
        title.font = ShinTypography.font(for: .headline)
        title.textColor = theme.text.uiColor
        title.textAlignment = .center
        title.translatesAutoresizingMaskIntoConstraints = false
        header.addSubview(title)
        let hairline = UIView()
        hairline.backgroundColor = theme.hairline.uiColor
        hairline.translatesAutoresizingMaskIntoConstraints = false
        header.addSubview(hairline)
        container.addChild(vc)
        vc.view.translatesAutoresizingMaskIntoConstraints = false
        container.view.addSubview(vc.view)
        vc.didMove(toParent: container)
        NSLayoutConstraint.activate([
            header.topAnchor.constraint(equalTo: container.view.topAnchor),
            header.leadingAnchor.constraint(equalTo: container.view.leadingAnchor),
            header.trailingAnchor.constraint(equalTo: container.view.trailingAnchor),
            header.heightAnchor.constraint(equalToConstant: 60),
            title.centerXAnchor.constraint(equalTo: header.centerXAnchor),
            title.centerYAnchor.constraint(equalTo: header.centerYAnchor),
            hairline.leadingAnchor.constraint(equalTo: header.leadingAnchor),
            hairline.trailingAnchor.constraint(equalTo: header.trailingAnchor),
            hairline.bottomAnchor.constraint(equalTo: header.bottomAnchor),
            hairline.heightAnchor.constraint(equalToConstant: 1),
            vc.view.topAnchor.constraint(equalTo: header.bottomAnchor),
            vc.view.leadingAnchor.constraint(equalTo: container.view.leadingAnchor),
            vc.view.trailingAnchor.constraint(equalTo: container.view.trailingAnchor),
            vc.view.bottomAnchor.constraint(equalTo: container.view.bottomAnchor),
        ])
        container.view.layoutIfNeeded()
        return container
    }

    func testAddMenuExposesNewFileAndNewFolder() async throws {
        let vc = await browser(theme: .appDark)
        let add = try XCTUnwrap(find("files.upload", in: vc.view) as? UIButton)
        let titles = (add.menu?.children ?? []).map(\.title)
        XCTAssertEqual(titles, ["New Folder", "New File", "Upload from Files", "Upload from Photos"])
    }

    func testUIKitPromptSurfacesValidationErrorAndStaysOpen() async throws {
        let model = FileBrowserModel(backend: backend(), startPath: "/home/user")
        await model.load()
        let vc = FileBrowserCreateViewController(model: model, theme: .appDark, kind: .file)
        vc.loadViewIfNeeded()
        model.requestCreation(of: .file)
        XCTAssertEqual(vc.title, "New File")
        vc.textField.text = "a/b"
        vc.createTapped()
        // createTapped runs the validation on a Task; wait for the error to surface.
        for _ in 0..<200 where model.pendingCreationError == nil {
            try? await Task.sleep(nanoseconds: 10_000_000)
        }
        XCTAssertNotNil(model.pendingCreationError)
        let error = try XCTUnwrap(find("files.createError", in: vc.view) as? UILabel)
        XCTAssertFalse(error.isHidden)
        XCTAssertFalse((error.text ?? "").isEmpty)
    }

    func testPromptRendersDarkLightAndAX3() async throws {
        let themes: [(String, ShinTheme, HostRender.Theme)] = [
            ("dark", .appDark, .dark),
            ("light", .appLight, .light),
        ]
        var written = 0
        func scene(_ name: String, _ vc: UIViewController, _ theme: ShinTheme, _ hostTheme: HostRender.Theme,
                   _ category: UIContentSizeCategory) throws {
            let png = try HostRender.png(of: vc, size: HostRender.Device.iPhone.size, theme: hostTheme,
                                         contentSizeCategory: category)
            XCTAssertGreaterThan(png.count, 3000, name)
            if let directory = HostRender.outputDirectory {
                try HostRender.write(png, name: "w1-files-\(name)", to: directory)
                written += 1
            }
        }
        for (themeName, theme, hostTheme) in themes {
            for kind in [EntryCreationKind.file, .directory] {
                let model = FileBrowserModel(backend: backend(), startPath: "/home/user")
                await model.load()
                let vc = FileBrowserCreateViewController(model: model, theme: theme, kind: kind)
                let name = kind == .file ? "file" : "folder"
                try scene("create-\(name)-\(themeName)", wrap(vc, theme: theme, titleText: kind.title),
                          theme, hostTheme, .large)
            }
            // Validation error state.
            let errModel = FileBrowserModel(backend: backend(), startPath: "/home/user")
            await errModel.load()
            errModel.requestCreation(of: .file)
            await errModel.confirmCreation(named: "a/b")
            let errVC = FileBrowserCreateViewController(model: errModel, theme: theme, kind: .file)
            try scene("create-error-\(themeName)", wrap(errVC, theme: theme, titleText: "New File"),
                      theme, hostTheme, .large)

            // AX3 on the controller itself, so the trait override reaches this sheet.
            let axModel = FileBrowserModel(backend: backend(), startPath: "/home/user")
            await axModel.load()
            axModel.requestCreation(of: .file)
            await axModel.confirmCreation(named: "a/b")
            let axVC = FileBrowserCreateViewController(model: axModel, theme: theme, kind: .file)
            try scene("create-error-ax3-\(themeName)", axVC, theme, hostTheme, .accessibilityExtraLarge)
        }
        if HostRender.outputDirectory != nil { XCTAssertEqual(written, 8) }
    }
}
#endif
