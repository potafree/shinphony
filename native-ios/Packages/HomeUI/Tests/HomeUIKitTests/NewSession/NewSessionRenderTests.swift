import Foundation
#if canImport(UIKit)
import HostRender
import Sessions
import ShinDesign
import ShinModels
import UIKit
import XCTest
@testable import HomeUI

@MainActor
final class NewSessionRenderTests: XCTestCase {
    private func probe() -> NewSessionProbe {
        NewSessionProbe(
            supportedKinds: [.herdr, .rex, .tmux],
            herdrSpaces: [HerdrSpace(id: "sp1", name: "proj", live: 2), HerdrSpace(id: "sp2", name: "notes", live: 1)],
            tmuxSessions: ["main", "work"]
        )
    }

    private func panel(
        theme: ShinTheme,
        kind: NewSessionKind,
        creator: FakeNewSessionCreator = FakeNewSessionCreator(),
        tmuxMode: TmuxTargetMode? = nil
    ) -> NewSessionViewController {
        let model = NewSessionModel(probe: probe(), operationId: "0123456789abcdef0123456789abcdef", nowMillis: { 1_763_250_000_000 })
        model.folder = "/home/user/proj"
        let vc = NewSessionViewController(theme: theme, model: model, creator: creator)
        vc.selectKindForTesting(kind)
        if let tmuxMode { vc.selectTmuxModeForTesting(tmuxMode) }
        vc.nameField.textField.text = "shell-1"
        return vc
    }

    private func wrap(_ panel: NewSessionViewController, theme: ShinTheme, keyboardUp: Bool = false) -> UIViewController {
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
        title.text = "New session"
        title.font = ShinTypography.font(for: .pageTitle)
        title.textColor = theme.text.uiColor
        title.textAlignment = .center
        title.translatesAutoresizingMaskIntoConstraints = false
        header.addSubview(title)
        let create = UIButton(type: .system)
        create.setTitle("Create", for: .normal)
        create.setTitleColor(theme.accent.uiColor, for: .normal)
        create.titleLabel?.font = ShinTypography.font(for: .title)
        create.translatesAutoresizingMaskIntoConstraints = false
        header.addSubview(create)
        let hairline = UIView()
        hairline.backgroundColor = theme.hairline.uiColor
        hairline.translatesAutoresizingMaskIntoConstraints = false
        header.addSubview(hairline)
        container.addChild(panel)
        panel.view.translatesAutoresizingMaskIntoConstraints = false
        container.view.addSubview(panel.view)
        panel.didMove(toParent: container)

        var constraints: [NSLayoutConstraint] = [
            header.topAnchor.constraint(equalTo: container.view.topAnchor),
            header.leadingAnchor.constraint(equalTo: container.view.leadingAnchor),
            header.trailingAnchor.constraint(equalTo: container.view.trailingAnchor),
            header.heightAnchor.constraint(equalToConstant: 60),
            cancel.leadingAnchor.constraint(equalTo: header.leadingAnchor, constant: 16),
            cancel.centerYAnchor.constraint(equalTo: header.centerYAnchor),
            create.trailingAnchor.constraint(equalTo: header.trailingAnchor, constant: -16),
            create.centerYAnchor.constraint(equalTo: header.centerYAnchor),
            title.centerXAnchor.constraint(equalTo: header.centerXAnchor),
            title.centerYAnchor.constraint(equalTo: header.centerYAnchor),
            title.leadingAnchor.constraint(greaterThanOrEqualTo: cancel.trailingAnchor, constant: 8),
            title.trailingAnchor.constraint(lessThanOrEqualTo: create.leadingAnchor, constant: -8),
            hairline.leadingAnchor.constraint(equalTo: header.leadingAnchor),
            hairline.trailingAnchor.constraint(equalTo: header.trailingAnchor),
            hairline.bottomAnchor.constraint(equalTo: header.bottomAnchor),
            hairline.heightAnchor.constraint(equalToConstant: 1),
            panel.view.topAnchor.constraint(equalTo: header.bottomAnchor),
            panel.view.leadingAnchor.constraint(equalTo: container.view.leadingAnchor),
            panel.view.trailingAnchor.constraint(equalTo: container.view.trailingAnchor),
        ]
        if keyboardUp {
            let keyboard = UIView()
            keyboard.backgroundColor = theme.raised.uiColor
            keyboard.accessibilityIdentifier = "render.keyboard"
            keyboard.translatesAutoresizingMaskIntoConstraints = false
            container.view.addSubview(keyboard)
            let toolbarRow = UIView()
            toolbarRow.backgroundColor = theme.raised.uiColor
            toolbarRow.translatesAutoresizingMaskIntoConstraints = false
            keyboard.addSubview(toolbarRow)
            let done = UIButton(type: .system)
            done.setTitle("Done", for: .normal)
            done.setTitleColor(theme.accent.uiColor, for: .normal)
            done.titleLabel?.font = ShinTypography.font(for: .body)
            done.translatesAutoresizingMaskIntoConstraints = false
            toolbarRow.addSubview(done)
            let keys = UIStackView()
            keys.axis = .vertical
            keys.spacing = 10
            keys.translatesAutoresizingMaskIntoConstraints = false
            keyboard.addSubview(keys)
            for rowText in ["q w e r t y u i o p", "a s d f g h j k l", "z x c v b n m"] {
                let row = UILabel()
                row.text = rowText
                row.textAlignment = .center
                row.font = ShinTypography.font(for: .body)
                row.textColor = theme.textSecondary.uiColor
                keys.addArrangedSubview(row)
            }
            NSLayoutConstraint.activate([
                toolbarRow.topAnchor.constraint(equalTo: keyboard.topAnchor),
                toolbarRow.leadingAnchor.constraint(equalTo: keyboard.leadingAnchor),
                toolbarRow.trailingAnchor.constraint(equalTo: keyboard.trailingAnchor),
                toolbarRow.heightAnchor.constraint(equalToConstant: 44),
                done.trailingAnchor.constraint(equalTo: toolbarRow.trailingAnchor, constant: -16),
                done.centerYAnchor.constraint(equalTo: toolbarRow.centerYAnchor),
                keys.topAnchor.constraint(equalTo: toolbarRow.bottomAnchor, constant: 16),
                keys.centerXAnchor.constraint(equalTo: keyboard.centerXAnchor),
                keys.centerYAnchor.constraint(equalTo: keyboard.centerYAnchor),
                keys.leadingAnchor.constraint(greaterThanOrEqualTo: keyboard.leadingAnchor, constant: 16),
                keys.trailingAnchor.constraint(lessThanOrEqualTo: keyboard.trailingAnchor, constant: -16),
            ])
            constraints += [
                panel.view.bottomAnchor.constraint(equalTo: keyboard.topAnchor),
                keyboard.leadingAnchor.constraint(equalTo: container.view.leadingAnchor),
                keyboard.trailingAnchor.constraint(equalTo: container.view.trailingAnchor),
                keyboard.bottomAnchor.constraint(equalTo: container.view.bottomAnchor),
                keyboard.heightAnchor.constraint(equalToConstant: 260),
            ]
        } else {
            constraints.append(panel.view.bottomAnchor.constraint(equalTo: container.view.bottomAnchor))
        }
        NSLayoutConstraint.activate(constraints)
        return container
    }

    func testPixelsOutsidePanelEqualCanvasDarkAndLight() throws {
        for (theme, hostTheme) in [(ShinTheme.shinphonyDark, HostRender.Theme.dark), (ShinTheme.solarizedLight, HostRender.Theme.light)] {
            let size = HostRender.Device.iPhone.size
            let scene = wrap(panel(theme: theme, kind: .herdr), theme: theme)
            let data = try HostRender.png(of: scene, size: size, theme: hostTheme, contentSizeCategory: .large)
            guard let image = UIImage(data: data), let cgImage = image.cgImage else {
                XCTFail("render did not decode")
                return
            }
            let scale = Double(cgImage.width) / Double(size.width)
            let panelFrame = try XCTUnwrap(HostRender.geometry(of: scene.view)["newSession.panel"]?.frame)
            let points = [
                CGPoint(x: 8, y: panelFrame.minY + 4),
                CGPoint(x: 4, y: panelFrame.minY + 120),
                CGPoint(x: size.width - 4, y: panelFrame.minY + 120),
                CGPoint(x: 8, y: size.height - 8),
                CGPoint(x: size.width - 8, y: size.height - 8),
            ]
            for point in points {
                let pixel = try XCTUnwrap(Self.pixel(in: cgImage, at: point, scale: scale))
                XCTAssertTrue(Self.close(pixel, theme.canvas), "at \(point): got \(pixel), canvas \(theme.canvas)")
            }
        }
    }

    func testHostRendersNewSession12PNGs() async throws {
        let themes: [(String, ShinTheme, HostRender.Theme)] = [
            ("dark", .shinphonyDark, .dark),
            ("light", .solarizedLight, .light),
        ]
        var written = 0
        func render(_ name: String, _ vc: UIViewController, _ size: CGSize, _ hostTheme: HostRender.Theme) throws {
            let data = try HostRender.png(of: vc, size: size, theme: hostTheme, contentSizeCategory: .large)
            XCTAssertGreaterThan(data.count, 3000, name)
            if let directory = HostRender.outputDirectory { try HostRender.write(data, name: name, to: directory); written += 1 }
        }
        for (themeName, theme, hostTheme) in themes {
            try render("nr48-newsession-herdr-iphone-\(themeName)", wrap(panel(theme: theme, kind: .herdr), theme: theme), HostRender.Device.iPhone.size, hostTheme)
            try render("nr48-newsession-rex-iphone-\(themeName)", wrap(panel(theme: theme, kind: .rex), theme: theme), HostRender.Device.iPhone.size, hostTheme)
            try render("nr48-newsession-tmux-iphone-\(themeName)", wrap(panel(theme: theme, kind: .tmux, tmuxMode: .newWindow), theme: theme), HostRender.Device.iPhone.size, hostTheme)
            let failing = FakeNewSessionCreator()
            failing.errorToThrow = RemoteProviderException(failure: RemoteProviderFailure(.unavailable, "herdr-core reported \"registry writer stopped\". If it persists, run `hc server restart` on the host."))
            let failurePanel = panel(theme: theme, kind: .herdr, creator: failing)
            await failurePanel.createFromUI()
            try render("nr48-newsession-failure-iphone-\(themeName)", wrap(failurePanel, theme: theme), HostRender.Device.iPhone.size, hostTheme)
            let keyboardPanel = panel(theme: theme, kind: .herdr)
            keyboardPanel.applyKeyboardVisible(true)
            try render("nr48-newsession-keyboard-iphone-\(themeName)", wrap(keyboardPanel, theme: theme, keyboardUp: true), HostRender.Device.iPhone.size, hostTheme)
            try render("nr48-newsession-herdr-ipad-\(themeName)", wrap(panel(theme: theme, kind: .herdr), theme: theme), HostRender.Device.iPad.size, hostTheme)
        }
        if HostRender.outputDirectory != nil { XCTAssertEqual(written, 12) }
    }

    /// #856 Tier A evidence: after typing a name, picking a folder and hiding the keyboard, every row
    /// (Computer, Name, Folder, Space, Run with) is still drawn. Writes two PNGs when `HOSTRENDER_OUT` is set.
    func testAfterFolderPickRenderShowsEveryRowDarkAndLight() throws {
        guard let directory = HostRender.outputDirectory else {
            throw XCTSkip("HOSTRENDER_OUT not set; skipping tier A render export")
        }
        let scenes: [(String, ShinTheme, HostRender.Theme)] = [
            ("dark", .shinphonyDark, .dark),
            ("light", .solarizedLight, .light),
        ]
        for (name, theme, hostTheme) in scenes {
            var completion: ((String?) -> Void)?
            let model = NewSessionModel(probe: probe(), operationId: "0123456789abcdef0123456789abcdef",
                                        nowMillis: { 1_763_250_000_000 })
            let panel = NewSessionViewController(
                theme: theme, model: model, creator: FakeNewSessionCreator(),
                presentFolderPicker: { _, _, done in completion = done }, computerName: "Mac mini")
            panel.nameField.textField.text = "Quotr reviewer"
            let scene = wrap(panel, theme: theme)
            HostRender.host(scene, size: HostRender.Device.iPhone.size, theme: hostTheme)
            panel.configureSheetPresentation()
            panel.openFolderPicker()
            completion?("/home/user/quotr")
            scene.view.layoutIfNeeded()
            // Keyboard up then hidden (the Folder pick / Done): the sheet must stay large with Run with visible.
            NotificationCenter.default.post(
                name: UIResponder.keyboardWillShowNotification, object: nil,
                userInfo: [
                    UIResponder.keyboardFrameEndUserInfoKey: NSValue(
                        cgRect: CGRect(x: 0, y: HostRender.Device.iPhone.size.height - 336,
                                       width: HostRender.Device.iPhone.size.width, height: 336)),
                    UIResponder.keyboardAnimationDurationUserInfoKey: NSNumber(value: 0),
                    UIResponder.keyboardAnimationCurveUserInfoKey: NSNumber(value: UIView.AnimationCurve.easeInOut.rawValue),
                ])
            NotificationCenter.default.post(
                name: UIResponder.keyboardWillHideNotification, object: nil,
                userInfo: [
                    UIResponder.keyboardAnimationDurationUserInfoKey: NSNumber(value: 0),
                    UIResponder.keyboardAnimationCurveUserInfoKey: NSNumber(value: UIView.AnimationCurve.easeInOut.rawValue),
                ])
            scene.view.layoutIfNeeded()
            let data = try HostRender.png(of: scene, size: HostRender.Device.iPhone.size, theme: hostTheme)
            XCTAssertGreaterThan(data.count, 3000, name)
            try HostRender.write(data, name: "new-session-after-folder-iphone-\(name)", to: directory)
        }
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
