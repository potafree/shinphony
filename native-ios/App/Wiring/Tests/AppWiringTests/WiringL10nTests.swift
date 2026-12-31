import Foundation
import ServerUI
import ShinL10n
import ShinModels
import XCTest
@testable import AppWiring

/// #952 PR 1 (criterion 1d): the texts AppWiring puts on screens come from ShinL10n: English by default (what the
/// rest of the suite asserts) and Simplified Chinese when that is the UI language.
final class WiringL10nTests: XCTestCase {
    override func tearDown() {
        ShinL10n.setLanguage(.english, notify: false)
        super.tearDown()
    }

    func testWiringTextsAreEnglishByDefaultAndSimplifiedChineseWhenSelected() {
        XCTAssertEqual(ShinL10n.currentLanguage, .english)
        XCTAssertEqual(HomeDiscoveryRead.unreachable, "Can't reach this computer. Open it to retry.")
        XCTAssertEqual(HomeDiscoveryRead.unreadable, "Can't read the sessions on this computer.")
        let page = LocalNetworkConnectGate.deniedPage("x")
        XCTAssertEqual(page.title, "Local Network access is off")
        XCTAssertEqual(page.nextStep, "Allow Shinphony under Settings > Privacy & Security > Local Network.")
        XCTAssertEqual(page.hopLabel, "This device")
        XCTAssertEqual(HerdrPutAttachmentError.tooLargeOnFederated(machine: "devbox").description,
                       "Files over 8 MB cannot be sent to a terminal on devbox.")
        XCTAssertEqual(HerdrPutAttachmentError.unavailableOnFederated(machine: "devbox").description,
                       "devbox does not support sending files to its terminals yet. Update herdr on devbox.")
        XCTAssertEqual(HostKeySetupWiring.deviceKeyFailure("create"),
                       "Couldn't create a device key on this device. Password login still works.")
        XCTAssertEqual(HostKeySetupWiring.status(.password, key: nil), "Password")
        let key = StoredSshKey(id: "imported-1", name: "laptop", createdAt: Date(timeIntervalSince1970: 0))
        XCTAssertEqual(DeviceKeyRows.details(keys: [key], servers: [], publicKeys: [:]).first?.typeLabel, "Imported key")

        ShinL10n.withLanguage(.simplifiedChinese) {
            XCTAssertEqual(HomeDiscoveryRead.unreachable, "无法连接这台电脑。打开它以重试。")
            XCTAssertEqual(HomeDiscoveryRead.unreadable, "无法读取这台电脑上的会话。")
            let zh = LocalNetworkConnectGate.deniedPage("x")
            XCTAssertEqual(zh.title, "本地网络访问已关闭")
            XCTAssertEqual(zh.nextStep, "请在“设置”>“隐私与安全性”>“本地网络”中允许 Shinphony。")
            XCTAssertEqual(zh.hopLabel, "本设备")
            XCTAssertEqual(HerdrPutAttachmentError.tooLargeOnFederated(machine: "devbox").description,
                           "超过 8 MB 的文件无法发送到 devbox 上的终端。")
            XCTAssertEqual(HerdrPutAttachmentError.unavailableOnFederated(machine: "devbox").description,
                           "devbox 暂不支持向其终端发送文件。请在 devbox 上更新 herdr。")
            XCTAssertEqual(HostKeySetupWiring.deviceKeyFailure("create"),
                           "无法在此设备上创建设备密钥。密码登录仍可使用。")
            XCTAssertEqual(HostKeySetupWiring.status(.password, key: nil), "密码")
            XCTAssertEqual(HostKeySetupWiring.status(.sshKey, key: "imported-1"), "SSH 密钥")
            XCTAssertEqual(DeviceKeyRows.details(keys: [key], servers: [], publicKeys: [:]).first?.typeLabel, "导入的密钥")
        }
        XCTAssertEqual(HomeDiscoveryRead.unreachable, "Can't reach this computer. Open it to retry.")
    }
}
