#if canImport(UIKit)
import HostRender
import ShinDesign
import UIKit
import XCTest

@MainActor
final class G3RenderTests: XCTestCase {
    func testNativeMockupsRenderTenPNGs() throws {
        var written = 0
        for mockup in G3Catalog.nativeMockups {
            let theme: ShinTheme = mockup.themeName == "shinphony-dark" ? .shinphonyDark : .solarizedLight
            let device = HostRender.Device(
                name: mockup.deviceName, size: CGSize(width: mockup.width, height: mockup.height))
            let layout: G3Layout = mockup.deviceName == "iphone" ? .phone : .pad
            let controller: UIViewController
            switch mockup.scene {
            case "one-list-a":
                controller = OneListHomeViewController(theme: theme, layout: layout, material: .selfDrawn)
            case "one-list-b":
                controller = OneListHomeViewController(theme: theme, layout: layout, material: .system)
            case "terminal-page":
                controller = TerminalPageViewController(theme: theme, layout: layout)
            default:
                XCTFail("unknown scene \(mockup.scene)")
                continue
            }
            let name = String(mockup.fileName.dropLast(4))
            let data = try HostRender.png(
                of: controller, size: device.size,
                theme: theme.isDark ? .dark : .light)
            XCTAssertGreaterThan(data.count, 5000, name)
            if let directory = HostRender.outputDirectory {
                try HostRender.write(data, name: name, to: directory)
                written += 1
            }
        }
        if HostRender.outputDirectory != nil {
            XCTAssertEqual(written, 10)
        }
    }

    func testOneListOptionBShowsSystemNavigationBarAndOptionAShowsSelfDrawnBar() throws {
        let size = CGSize(width: 390, height: 844)
        let system = OneListHomeViewController(theme: .shinphonyDark, layout: .phone, material: .system)
        HostRender.host(system, size: size, theme: .dark)
        let systemGeometry = HostRender.geometry(of: system.view)
        XCTAssertNotNil(systemGeometry["one-list.navbar"], "system navigation bar present in option B")
        XCTAssertNil(systemGeometry["one-list.selfdrawnbar"])

        let drawn = OneListHomeViewController(theme: .shinphonyDark, layout: .phone, material: .selfDrawn)
        HostRender.host(drawn, size: size, theme: .dark)
        let drawnGeometry = HostRender.geometry(of: drawn.view)
        XCTAssertNotNil(drawnGeometry["one-list.selfdrawnbar"], "self-drawn bar present in option A")
        XCTAssertNil(drawnGeometry["one-list.navbar"])
    }

    func testTerminalShowsCustomTopBarAndKeyBarAtLeast44pt() throws {
        let phone = TerminalPageViewController(theme: .shinphonyDark, layout: .phone)
        HostRender.host(phone, size: CGSize(width: 390, height: 844), theme: .dark)
        let geometry = HostRender.geometry(of: phone.view)
        XCTAssertNotNil(geometry["terminal-page.topbar"])
        XCTAssertNotNil(geometry["terminal-page.canvas"])
        XCTAssertNotNil(geometry["terminal-page.keybar"])
        XCTAssertNotNil(geometry["terminal-page.tools"])
        if let tools = geometry["terminal-page.tools"], let topBar = geometry["terminal-page.topbar"] {
            XCTAssertGreaterThan(tools.frame.minX, topBar.frame.width / 2)
        }
        if let keyBar = geometry["terminal-page.keybar"] {
            XCTAssertGreaterThanOrEqual(keyBar.frame.height, 44)
            XCTAssertEqual(keyBar.frame.maxY, 844, accuracy: 1)
        }
    }

    func testStatusDotColoursAndDevboxVisibility() throws {
        let theme = ShinTheme.shinphonyDark
        let controller = OneListHomeViewController(theme: theme, layout: .pad, material: .selfDrawn)
        HostRender.host(controller, size: CGSize(width: 1180, height: 820), theme: .dark)
        var sessionRows: [ShinSessionRow] = []
        var computerRows: [ShinComputerRow] = []
        func walk(_ view: UIView) {
            if let row = view as? ShinSessionRow { sessionRows.append(row) }
            if let row = view as? ShinComputerRow { computerRows.append(row) }
            for sub in view.subviews { walk(sub) }
        }
        walk(controller.view)
        func dotColor(_ prefix: String) -> UIColor? {
            sessionRows.first { ($0.accessibilityLabel ?? "").hasPrefix(prefix) }?.statusDotView.backgroundColor
        }
        XCTAssertEqual(dotColor("Fix login redirect"), theme.warning.uiColor)
        XCTAssertEqual(dotColor("Update docs"), theme.success.uiColor)
        XCTAssertEqual(dotColor("Refactor relay tests"), theme.textSecondary.uiColor)
        XCTAssertEqual(dotColor("Shell"), theme.textSecondary.uiColor)
        let devbox = computerRows.first { ($0.accessibilityLabel ?? "").hasPrefix("devbox") }
        XCTAssertNotNil(devbox)
        if let devbox {
            let frame = devbox.convert(devbox.bounds, to: controller.view)
            XCTAssertGreaterThanOrEqual(frame.minY, 0)
            XCTAssertLessThanOrEqual(frame.maxY, 820)
        }
        let docs = sessionRows.first { ($0.accessibilityLabel ?? "").hasPrefix("Update docs") }
        XCTAssertTrue((docs?.accessibilityLabel ?? "").contains("docs · Mac mini · 26m"))
    }

    func testIPadTerminalShowsSidebarSelectedRowAndToolSegments() throws {
        let controller = TerminalPageViewController(theme: .shinphonyDark, layout: .pad)
        HostRender.host(controller, size: CGSize(width: 1180, height: 820), theme: .dark)
        let geometry = HostRender.geometry(of: controller.view)
        XCTAssertNotNil(geometry["terminal-page.sidebar"])
        XCTAssertNotNil(geometry["one-list.selectedRow"])
        XCTAssertNotNil(geometry["terminal-page.toolSegmented"])
        if let sidebar = geometry["terminal-page.sidebar"], let detail = geometry["terminal-page.detail"] {
            XCTAssertEqual(sidebar.frame.width, 360, accuracy: 1)
            XCTAssertEqual(detail.frame.minX, 360, accuracy: 1)
        }
    }
}
#endif
