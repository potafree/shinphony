#if canImport(UIKit)
import AppCore
import AppCoreTesting
import HostRender
import UIKit
import XCTest
@testable import TerminalScreen

@MainActor
final class TerminalPageRenderTests: XCTestCase {
    private func render(_ session: OpenSession, device: HostRender.Device, themeIndex: Int) throws -> Data {
        let (_, theme, terminalTheme, host) = PageFixtures.themes[themeIndex]
        let page = PageFixtures.host(
            try PageFixtures.page(theme: theme, terminalTheme: terminalTheme, session: session, device: device),
            device: device, theme: host)
        page.terminalView.feed(Data(PageFixtures.sampleOutput.utf8))
        PageFixtures.settle(page.view)
        let overlay = try PageFixtures.overlayTerminal(page)
        defer { overlay.removeFromSuperview() }
        let frozen = PageFixtures.freeze(page)
        defer { frozen.removeFromSuperview() }
        return try HostRender.png(of: page, size: device.size, theme: host)
    }

    func testHostRendersTenPages() throws {
        var written: [String] = []
        let states: [(String, OpenSession)] = [
            ("connecting", PageFixtures.session(.connecting)),
            ("disconnected", PageFixtures.session(.disconnected)),
            ("failed", PageFixtures.session(.failed, failure: nil))
        ]
        for index in PageFixtures.themes.indices {
            let themeName = PageFixtures.themes[index].name
            for device in [HostRender.Device.iPhone, HostRender.Device.iPad] {
                let data = try render(PageFixtures.session(), device: device, themeIndex: index)
                written.append(try write(data, name: "nr49-page-\(device.name)-\(themeName)"))
            }
            for (state, session) in states {
                let data = try render(session, device: .iPhone, themeIndex: index)
                written.append(try write(data, name: "nr49-status-\(state)-\(themeName)"))
            }
        }
        XCTAssertEqual(written.count, 10)
        XCTAssertEqual(Set(written).count, 10)
    }

    /// #740 point 1: the status line names the computer and the cause while the connect retries and when it has
    /// failed. The longest host name wraps; nothing is cut.
    func testConnectCauseBannerRenders() throws {
        let dns = testSessionConnectFailure("dns")
        let long = "build-agent-07.internal.engineering.corp.example-company.co.uk"
        var retrying = PageFixtures.session(.connecting)
        retrying.retrying = dns
        let scenes: [(String, OpenSession, String)] = [
            ("retrying-dns", retrying, "mini.local"),
            ("failed-dns", PageFixtures.session(.failed, failure: .connect(dns)), "mini.local"),
            ("failed-dns-long-host", PageFixtures.session(.failed, failure: .connect(dns)), long),
        ]
        for index in PageFixtures.themes.indices {
            let (themeName, theme, terminalTheme, host) = PageFixtures.themes[index]
            for (name, session, hostName) in scenes {
                let page = PageFixtures.host(
                    try PageFixtures.page(theme: theme, terminalTheme: terminalTheme, session: session, device: .iPhone),
                    device: .iPhone, theme: host)
                page.apply(peer: SessionPeer(host: hostName, port: 22, isLocal: true, device: "iPhone"))
                page.terminalView.feed(Data(PageFixtures.sampleOutput.utf8))
                PageFixtures.settle(page.view)
                let label = page.statusBar.messageLabel
                XCTAssertTrue(label.text?.contains(hostName) ?? false, label.text ?? "")
                let needed = label.sizeThatFits(CGSize(width: label.bounds.width, height: .greatestFiniteMagnitude)).height
                XCTAssertGreaterThanOrEqual(label.bounds.height + 0.5, needed, "\(name): the status line is cut")
                let overlay = try PageFixtures.overlayTerminal(page)
                let frozen = PageFixtures.freeze(page)
                let data = try HostRender.png(of: page, size: HostRender.Device.iPhone.size, theme: host)
                overlay.removeFromSuperview()
                frozen.removeFromSuperview()
                _ = try write(data, name: "fb740-banner-\(name)-\(themeName)")
            }
        }
    }

    private func write(_ data: Data, name: String) throws -> String {
        XCTAssertGreaterThan(data.count, 5000, name)
        if let directory = HostRender.outputDirectory {
            try HostRender.write(data, name: name, to: directory)
        }
        return name
    }
}
#endif
