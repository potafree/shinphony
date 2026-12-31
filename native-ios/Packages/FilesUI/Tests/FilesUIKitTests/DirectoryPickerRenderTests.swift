import Foundation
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
final class DirectoryPickerRenderTests: XCTestCase {
    private func backend() -> UIKitFakeBackend {
        let backend = UIKitFakeBackend()
        backend.dirs["/home/user"] = [
            RawDirectoryEntry(name: "docs", kind: .directory),
            RawDirectoryEntry(name: "projects", kind: .directory),
            RawDirectoryEntry(name: "notes.txt", kind: .file),
        ]
        backend.deniedPaths = ["/home/user/secret"]
        backend.dirs["/home/user/secret"] = []
        return backend
    }

    private func server(_ backend: UIKitFakeBackend) -> DirectoryPickerServer {
        let lister = DirectoryLister(backend: backend)
        return DirectoryPickerServer(
            id: "s1",
            list: { path, includeHidden in try await lister.load(path, includeHidden: includeHidden) },
            realPath: { path in try await backend.realPath(path) }
        )
    }

    private func startVC(theme: ShinTheme) async -> DirectoryPickerViewController {
        let store = UIKitFakeRecentsStore(history: FilesRootHistory(rootsByServer: [
            "s1": ["/home/user/projects", "/srv/work"],
        ]))
        let model = DirectoryPickerModel(
            server: server(backend()),
            options: DirectoryPickerOptions(recentsStore: store)
        )
        let vc = DirectoryPickerViewController(model: model, theme: theme) { _ in }
        await model.loadRecents()
        await model.load("/home/user")
        return vc
    }

    private func wrap(_ vc: DirectoryPickerViewController) -> UIViewController {
        let theme = vc.theme
        let container = UIViewController()
        container.view.backgroundColor = theme.canvas.uiColor
        let header = UIView()
        header.backgroundColor = theme.canvas.uiColor
        header.translatesAutoresizingMaskIntoConstraints = false
        header.accessibilityIdentifier = "render.navbar"
        container.view.addSubview(header)
        let cancel = UIButton(type: .system)
        cancel.setTitle("Cancel", for: .normal)
        cancel.setTitleColor(theme.accent.uiColor, for: .normal)
        cancel.titleLabel?.font = ShinTypography.font(for: .body)
        cancel.translatesAutoresizingMaskIntoConstraints = false
        header.addSubview(cancel)
        let title = UILabel()
        let path = vc.model.currentPath
        title.text = path == "/" ? "/" : (path.split(separator: "/").last.map(String.init) ?? path)
        title.font = ShinTypography.font(for: .headline)
        title.textColor = theme.text.uiColor
        title.textAlignment = .center
        title.translatesAutoresizingMaskIntoConstraints = false
        header.addSubview(title)
        var config = UIButton.Configuration.plain()
        config.title = "Choose"
        config.baseForegroundColor = theme.accent.uiColor
        let choose = UIButton(configuration: config)
        choose.titleLabel?.font = ShinTypography.font(for: .title)
        choose.translatesAutoresizingMaskIntoConstraints = false
        header.addSubview(choose)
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
            cancel.leadingAnchor.constraint(equalTo: header.leadingAnchor, constant: 16),
            cancel.centerYAnchor.constraint(equalTo: header.centerYAnchor),
            choose.trailingAnchor.constraint(equalTo: header.trailingAnchor, constant: -16),
            choose.centerYAnchor.constraint(equalTo: header.centerYAnchor),
            title.centerXAnchor.constraint(equalTo: header.centerXAnchor),
            title.centerYAnchor.constraint(equalTo: header.centerYAnchor),
            title.leadingAnchor.constraint(greaterThanOrEqualTo: cancel.trailingAnchor, constant: 8),
            title.trailingAnchor.constraint(lessThanOrEqualTo: choose.leadingAnchor, constant: -8),
            hairline.leadingAnchor.constraint(equalTo: header.leadingAnchor),
            hairline.trailingAnchor.constraint(equalTo: header.trailingAnchor),
            hairline.bottomAnchor.constraint(equalTo: header.bottomAnchor),
            hairline.heightAnchor.constraint(equalToConstant: 1),
            vc.view.topAnchor.constraint(equalTo: header.bottomAnchor),
            vc.view.leadingAnchor.constraint(equalTo: container.view.leadingAnchor),
            vc.view.trailingAnchor.constraint(equalTo: container.view.trailingAnchor),
            vc.view.bottomAnchor.constraint(equalTo: container.view.bottomAnchor),
        ])
        return container
    }

    private func deniedVC(theme: ShinTheme) async -> DirectoryPickerViewController {
        let vc = DirectoryPickerViewController(
            model: DirectoryPickerModel(server: server(backend()), options: DirectoryPickerOptions()),
            theme: theme
        ) { _ in }
        await vc.model.load("/home/user")
        await vc.model.load("/home/user/secret")
        return vc
    }

    func testPixelsOutsideContentEqualCanvasDarkAndLight() async throws {
        for (theme, hostTheme) in [(ShinTheme.appDark, HostRender.Theme.dark), (ShinTheme.appLight, HostRender.Theme.light)] {
            let size = HostRender.Device.iPhone.size
            let controller = wrap(await startVC(theme: theme))
            let data = try HostRender.png(of: controller, size: size, theme: hostTheme, contentSizeCategory: .large)
            guard let image = UIImage(data: data), let cgImage = image.cgImage else {
                XCTFail("render did not decode")
                return
            }
            let scale = Double(cgImage.width) / Double(size.width)
            let points: [CGPoint] = [
                CGPoint(x: 8, y: 8),
                CGPoint(x: size.width - 8, y: size.height - 8),
                CGPoint(x: 8, y: size.height - 8),
                CGPoint(x: size.width - 8, y: 8),
            ]
            for point in points {
                let pixel = try XCTUnwrap(Self.pixel(in: cgImage, at: point, scale: scale))
                // F4 (B9): the picker is a grouped page, so its edges are the grouped background.
                // The top strip belongs to the navigation controller, which the host draws without a bar.
                let page = point.y < 100 ? theme.canvas : theme.groupedListBackground
                XCTAssertTrue(Self.close(pixel, page), "at \(point): got \(pixel), page \(page)")
            }
        }
    }

    func testHostRendersStartAndDeniedSixPNGs() async throws {
        let themes: [(String, ShinTheme, HostRender.Theme)] = [
            ("dark", .appDark, .dark),
            ("light", .appLight, .light),
        ]
        var written = 0
        for (themeName, theme, hostTheme) in themes {
            for device in [HostRender.Device.iPhone, HostRender.Device.iPad] {
                let vc = wrap(await startVC(theme: theme))
                let data = try HostRender.png(of: vc, size: device.size, theme: hostTheme, contentSizeCategory: .large)
                XCTAssertGreaterThan(data.count, 3000, "nr101-picker-start-\(device.name)-\(themeName)")
                if let directory = HostRender.outputDirectory {
                    try HostRender.write(data, name: "nr101-picker-start-\(device.name)-\(themeName)", to: directory)
                    written += 1
                }
            }
            let denied = wrap(await deniedVC(theme: theme))
            let deniedData = try HostRender.png(of: denied, size: HostRender.Device.iPhone.size, theme: hostTheme, contentSizeCategory: .large)
            XCTAssertGreaterThan(deniedData.count, 3000, "nr101-picker-denied-iphone-\(themeName)")
            if let directory = HostRender.outputDirectory {
                try HostRender.write(deniedData, name: "nr101-picker-denied-iphone-\(themeName)", to: directory)
                written += 1
            }
        }
        if HostRender.outputDirectory != nil { XCTAssertEqual(written, 6) }
    }

    private static func pixel(in cgImage: CGImage, at point: CGPoint, scale: Double) -> (Double, Double, Double)? {
        let width = cgImage.width
        let height = cgImage.height
        var pixels = [UInt8](repeating: 0, count: width * height * 4)
        return pixels.withUnsafeMutableBufferPointer { buffer -> (Double, Double, Double)? in
            guard let context = CGContext(data: buffer.baseAddress, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
            context.draw(cgImage, in: CGRect(x: 0, y: 0, width: width, height: height))
            let xPx = Int(Double(point.x) * scale)
            let yPx = Int(Double(point.y) * scale)
            guard xPx >= 0, xPx < width, yPx >= 0, yPx < height else { return nil }
            let index = yPx * width * 4 + xPx * 4
            return (Double(buffer[index]) / 255, Double(buffer[index + 1]) / 255, Double(buffer[index + 2]) / 255)
        }
    }

    private static func close(_ pixel: (Double, Double, Double), _ color: ShinColor) -> Bool {
        abs(pixel.0 - color.red) <= 0.02 && abs(pixel.1 - color.green) <= 0.02 && abs(pixel.2 - color.blue) <= 0.02
    }
}
#endif


