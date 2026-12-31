#if canImport(UIKit)
import Foundation
import HostRender
import ServerUI
import ShinConnect
import ShinDesign
import ShinKit
import ShinModels
import ShinStore
import UIKit
import XCTest

@MainActor
final class AccessibilityAuditTests: XCTestCase {
    private func assertClean(_ reports: [AccessibilityAuditReport], file: StaticString = #filePath, line: UInt = #line) {
        for report in reports where !report.isClean {
            XCTFail(report.detail(), file: file, line: line)
        }
    }

    private func profile() -> ServerProfile {
        ServerProfile(
            id: "srv-example", name: "Example production host with a longer name",
            host: "192.0.2.10", port: 22, username: "alex", authMethod: .password, colorTag: .blue)
    }

    private func failureModel(_ cause: ConnectCause = .hostKeyChanged) -> ConnectionFailureModel {
        ConnectionFailureModel(failure: ConnectFailure(hop: .target, stage: .session, cause: cause))
    }

    private func importedKey() -> ImportedKey {
        ImportedKey(
            text: KeyImportFixtures.ed25519OpenSSH, passphrase: nil, algorithm: "ssh-ed25519",
            fingerprint: "SHA256:AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA",
            publicKeyLine: "ssh-ed25519 AAAAAC3NzaC1lZDI1NTE5AAAAIKdummyPublicKeyMaterialForAuditOnly")
    }

    private func deviceKey() -> DeviceKeyDetail {
        DeviceKeyDetail(
            id: "device-key-1", name: "iPhone key", typeLabel: "Device key",
            fingerprint: "SHA256:AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA",
            publicKeyLine: "ssh-ed25519 AAAAAC3NzaC1lZDI1NTE5AAAAIKdummyPublicKeyMaterialForAuditOnly",
            installedOn: ["Studio"], isFaceIdProtected: true, alwaysAsk: true,
            privateKeyAvailable: true, comment: "daily use", importedDateText: "2024-01-02")
    }

    private func healthQuestion() -> HostKeyQuestion {
        HostKeyQuestion(
            host: "192.0.2.10", port: 2222, hop: .target, algorithm: "ssh-ed25519",
            fingerprint: "SHA256:AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA",
            change: .firstSeen)
    }

    func testServerScreensHaveNoAX3OrAX5Violations() {
        assertClean(AccessibilityAudit.matrix("server-editor") {
            ServerEditorViewController(
                theme: .shinphonyDark, original: self.profile(),
                storedKeys: [StoredSshKey(id: "key-1", name: "laptop")],
                defaultUsername: "alex", savedPassword: "", onSave: { _ in }, onCancel: {})
        })
        assertClean(AccessibilityAudit.matrix("server-jump-editor") {
            JumpHostEditorViewController(
                theme: .shinphonyDark,
                draft: JumpHostDraft(jump: SshJumpHost(
                    name: "Bastion gate", host: "192.0.2.1", username: "alex")),
                onSave: { _ in })
        })
        assertClean(AccessibilityAudit.matrix("server-delete") {
            DeleteComputerViewController(
                theme: .shinphonyDark,
                confirmation: DeleteComputerConfirmation(
                    server: self.profile(), hasDeviceKey: .yes, notificationsConfigured: true),
                serverID: "srv-example", revocation: nil, onDelete: {}, onCancel: {})
        })
        assertClean(AccessibilityAudit.matrix("server-failure") {
            ConnectionFailureViewController(theme: .shinphonyDark, model: self.failureModel())
        })
        assertClean(AccessibilityAudit.matrix("server-failure-jump-password") {
            ConnectionFailureViewController(
                theme: .shinphonyDark,
                model: ConnectionFailureModel(failure: ConnectFailure(
                    hop: .jump(index: 0), stage: .session, cause: .passwordUnavailable)))
        })
        assertClean(AccessibilityAudit.matrix("server-diagnostics-summary") {
            DiagnosticsSummaryViewController(
                theme: .shinphonyDark, summaryText: "shinphony-connect-v1\nstage=session\ncause=timeout\n",
                onCopy: { _ in }, onClose: {})
        })
        assertClean(AccessibilityAudit.matrix("server-browser-fallback") {
            BrowserFallbackViewController(
                theme: .shinphonyDark, address: "https://example.invalid/support/a/long/path", onClose: {})
        })
        assertClean(AccessibilityAudit.matrix("server-key-import") {
            KeyImportViewController(
                theme: .shinphonyDark,
                model: KeyImportModel(inspector: { _, _ in throw PrivateKeyInspectionError.notAKey }),
                onImported: { _ in }, onCancel: {})
        })
        assertClean(AccessibilityAudit.matrix("server-public-key") {
            PublicKeyViewController(theme: .shinphonyDark, details: PublicKeyDetails(imported: self.importedKey()), onDone: {})
        })
        assertClean(AccessibilityAudit.matrix("server-device-key-list") {
            DeviceKeyListViewController(
                theme: .shinphonyDark, keys: [self.deviceKey()],
                onSelect: { _ in }, onAdd: {}, onDelete: { _ in })
        })
        assertClean(AccessibilityAudit.matrix("server-device-key-detail") {
            DeviceKeyDetailViewController(
                theme: .shinphonyDark, detail: self.deviceKey(),
                gate: CountingDeviceKeyGate(), onImportAgain: {})
        })
        assertClean(AccessibilityAudit.matrix("server-host-key-setup") {
            HostKeySetupViewController(
                theme: .shinphonyDark,
                snapshot: {
                    HostKeySetupSnapshot(
                        id: "studio", name: "Studio Mac mini", loginMethod: .password,
                        usesDeviceKey: false, supported: true, biometricName: "Face ID",
                        deviceKeyName: "iPhone key", routes: [])
                },
                onEnroll: {}, onConnectionSettings: {})
        })
        assertClean(AccessibilityAudit.matrix("server-host-key-confirmation") {
            HostKeyConfirmationViewController(
                theme: .shinphonyDark,
                model: HostKeyConfirmationModel(question: self.healthQuestion(), note: .recordsUnreadable),
                onTrust: {}, onReject: {})
        })
        assertClean(AccessibilityAudit.matrix("server-password") {
            PasswordEntryViewController(
                theme: .shinphonyDark, model: PasswordEntryModel(protectOnly: false),
                targetLabel: "192.0.2.10:22", onSubmit: { _, _ in }, onCancel: {})
        })
        assertClean(AccessibilityAudit.matrix("server-keyboard-interactive") {
            KeyboardInteractiveViewController(
                theme: .shinphonyDark, targetLabel: "192.0.2.10:22",
                drafts: KeyboardInteractiveDrafts.make([
                    (text: "Password: ", echo: false),
                    (text: "Verification code:", echo: true),
                ]),
                onSubmit: { _ in }, onCancel: {})
        })
        assertClean(AccessibilityAudit.matrix("server-known-hosts") {
            KnownHostsViewController(
                theme: .shinphonyDark,
                model: KnownHostsListModel(entries: [
                    KnownHostEntry(
                        host: "b.example", port: 22, keyType: "ssh-ed25519",
                        fingerprint: "SHA256:bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb",
                        trustedAt: "2026-12-10"),
                    KnownHostEntry(
                        host: "a.example", port: 22, keyType: "ssh-ed25519",
                        fingerprint: "SHA256:aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa",
                        trustedAt: "2026-12-11"),
                ]))
        })
    }
}
#endif
