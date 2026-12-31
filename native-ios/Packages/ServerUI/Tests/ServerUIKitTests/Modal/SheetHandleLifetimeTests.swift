#if canImport(UIKit)
import ServerUI
import ShinDesign
import ShinKit
import ShinModels
import UIKit
import XCTest

/// MO-1: each flow's page answers through a `SheetHandle`, which keeps the sheet weakly. A page whose action closures
/// captured the sheet itself would keep its whole tree (including editor and password text) alive after the sheet is
/// dismissed, so every site is presented here the way the app presents it and then dropped.
@MainActor
final class SheetHandleLifetimeTests: XCTestCase {
    private let server = ServerProfile(
        id: "host", name: "Computer", host: "computer.local", port: 22, username: "user")

    private func assertReleased(
        _ make: (SheetHandle) -> UIViewController, file: StaticString = #filePath, line: UInt = #line
    ) {
        weak var weakPage: UIViewController?
        weak var weakSheet: UIViewController?
        autoreleasepool {
            let handle = SheetHandle()
            let page = make(handle)
            weakPage = page
            let sheet = UINavigationController(rootViewController: page)
            sheet.modalPresentationStyle = .formSheet
            weakSheet = sheet
            handle.attach(sheet)
        }
        RunLoop.current.run(until: Date().addingTimeInterval(0.05))
        XCTAssertNil(weakPage, "the page outlived its sheet", file: file, line: line)
        XCTAssertNil(weakSheet, "the sheet outlived its page", file: file, line: line)
    }

    private var failure: ConnectionFailureModel {
        ConnectionFailureModel(
            title: "Can't reach Computer", explanation: "", nextStep: "", hopLabel: "Computer:22",
            failureClass: .network, code: "network_unreachable", isLocal: false, offersRetry: true)
    }

    func testDeleteComputerPageIsReleasedAfterCancel() {
        assertReleased { sheet in
            DeleteComputerViewController(
                theme: .shinphonyDark,
                confirmation: DeleteComputerConfirmation(
                    server: self.server, hasDeviceKey: .no, notificationsConfigured: false),
                serverID: self.server.id, revocation: nil,
                onDelete: { sheet.dismiss() }, onCancel: { sheet.dismiss() })
        }
    }

    func testConnectionFailurePageIsReleasedAfterClose() {
        assertReleased { sheet in
            ConnectionFailureViewController(
                theme: .shinphonyDark, model: self.failure,
                onRetry: { sheet.dismiss(); return nil },
                onSetJumpPassword: { sheet.dismiss() },
                onReviewHostKey: { sheet.dismiss() },
                onEditSignIn: { sheet.dismiss() },
                onClose: { sheet.dismiss() })
        }
    }

    func testServerEditorPageIsReleasedAfterSaveAndCancel() {
        assertReleased { sheet in
            ServerEditorViewController(
                theme: .shinphonyDark, original: self.server, storedKeys: [], defaultUsername: "",
                savedPassword: "secret",
                onSave: { _ in sheet.dismiss() }, onCancel: { sheet.dismiss() })
        }
    }

    func testKeyImportPageIsReleasedAfterImport() {
        assertReleased { sheet in
            KeyImportViewController(
                theme: .shinphonyDark,
                model: KeyImportModel(inspector: { _, _ in throw PrivateKeyInspectionError.notAKey }),
                onImported: { _ in sheet.dismiss() }, onCancel: { sheet.dismiss() })
        }
    }

    func testLocalNetworkDeniedPageIsReleasedAfterRetry() {
        assertReleased { sheet in
            ConnectionFailureViewController(
                theme: .shinphonyDark, model: self.failure,
                onRetry: { sheet.dismiss(); return nil },
                onClose: { sheet.dismiss() })
        }
    }

    func testHostKeySetupPageIsReleasedAfterConnectionSettings() {
        assertReleased { sheet in
            let snapshot = HostKeySetupSnapshot(
                id: self.server.id, name: self.server.name, loginMethod: .password, usesDeviceKey: false,
                supported: true, biometricName: "Face ID", deviceKeyName: nil)
            return HostKeySetupViewController(
                theme: .shinphonyDark, snapshot: { snapshot },
                enroll: { sheet.dismiss() },
                onConnectionSettings: { sheet.dismiss() })
        }
    }

    func testHostKeyTrustPageIsReleasedAfterReject() {
        assertReleased { sheet in
            HostKeyConfirmationViewController(
                theme: .shinphonyDark,
                model: HostKeyConfirmationModel(
                    question: HostKeyQuestion(
                        host: self.server.host, port: self.server.port, hop: .target,
                        algorithm: "ssh-ed25519", fingerprint: "SHA256:abc", change: .firstSeen),
                    note: .none),
                onTrust: { sheet.dismiss() }, onReject: { sheet.dismiss() })
        }
    }

    func testPasswordPageIsReleasedAfterCancel() {
        assertReleased { sheet in
            PasswordEntryViewController(
                theme: .shinphonyDark, model: PasswordEntryModel(protectOnly: false),
                targetLabel: "user@example.invalid",
                onSubmit: { _, _ in sheet.dismiss() }, onCancel: { sheet.dismiss() })
        }
    }
}
#endif
