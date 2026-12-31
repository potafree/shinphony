#if canImport(UIKit)
import AppShell
import HostRender
import ShinDesign
import UIKit
import XCTest

@MainActor
final class AccessibilityAuditTests: XCTestCase {
    private func assertClean(_ reports: [AccessibilityAuditReport], file: StaticString = #filePath, line: UInt = #line) {
        for report in reports where !report.isClean {
            XCTFail(report.detail(), file: file, line: line)
        }
    }

    func testLightThemeUsesDarkStatusBarContent() {
        let light = ShellFixtures.root(.navigationStack, theme: .appLight)
        HostRender.host(light, size: HostRender.Device.iPhone.size, theme: .light)
        XCTAssertEqual(light.preferredStatusBarStyle, .darkContent)
        XCTAssertEqual(light.overrideUserInterfaceStyle, .light)

        let dark = ShellFixtures.root(.navigationStack, theme: .appDark)
        HostRender.host(dark, size: HostRender.Device.iPhone.size, theme: .dark)
        XCTAssertEqual(dark.preferredStatusBarStyle, .lightContent)
        XCTAssertEqual(dark.overrideUserInterfaceStyle, .dark)

        dark.apply(theme: .appLight)
        XCTAssertEqual(dark.preferredStatusBarStyle, .darkContent)
        dark.apply(theme: .appDark)
        XCTAssertEqual(dark.preferredStatusBarStyle, .lightContent)
    }

    func testShellScreensHaveNoAX3OrAX5Violations() {
        for theme in [ShinTheme.appLight, .appDark] {
            let listReports = AccessibilityAudit.matrix(
                "shell-list-\(theme.isDark ? "dark" : "light")", theme: theme.isDark ? .dark : .light
            ) {
                ShellFixtures.root(.navigationStack, theme: theme)
            }
            assertClean(listReports)
        }

        let terminalReports = AccessibilityAudit.matrix("shell-terminal") {
            let root = ShellFixtures.root(.navigationStack)
            root.loadViewIfNeeded()
            HostRender.host(root, size: HostRender.Device.iPhone.size)
            _ = root.showTerminal(UIViewController(), title: "api — hc", animated: false)
            return root
        }
        assertClean(terminalReports)

        let pageReports = AccessibilityAudit.matrix("shell-page") {
            let root = ShellFixtures.root(.navigationStack)
            root.loadViewIfNeeded()
            HostRender.host(root, size: HostRender.Device.iPhone.size)
            let page = UIViewController()
            page.title = "Session details"
            root.showPage(page, drawsOwnTopBar: false, animated: false)
            return root
        }
        assertClean(pageReports)

        let emptyReports = AccessibilityAudit.matrix("shell-empty") {
            let root = ShellFixtures.root(.splitView)
            root.loadViewIfNeeded()
            HostRender.host(root, size: HostRender.Device.iPhone.size)
            root.showEmptyContent(animated: false)
            return root
        }
        assertClean(emptyReports)
    }
}
#endif
