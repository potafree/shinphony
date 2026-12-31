#if canImport(UIKit)
import Foundation
import HostRender
import ShinAuth
import ShinDesign
import ShinModels
import ShinPairing
import ShinStore
import ShinTrace
import UIKit
import XCTest
@testable import SettingsUI

@MainActor
final class AccessibilityAuditTests: XCTestCase {
    private let now = Date(timeIntervalSince1970: 1_800_000_000)

    private func assertClean(_ reports: [AccessibilityAuditReport], file: StaticString = #filePath, line: UInt = #line) {
        for report in reports where !report.isClean {
            XCTFail(report.detail(), file: file, line: line)
        }
    }

    private func appearanceModel() -> AppearanceSettingsModel {
        AppearanceSettingsModel(
            store: DefaultsAppearanceStore(store: DefaultsStore(backend: InMemoryDefaultsBackend())))
    }

    private func terminalModel() -> TerminalAppearanceSettingsModel {
        TerminalAppearanceSettingsModel(
            store: DefaultsTerminalAppearanceStore(store: DefaultsStore(backend: InMemoryDefaultsBackend())))
    }

    private func notificationModel(failed: Bool = false) -> NotificationSettingsModel {
        let hosts = [
            NotificationHostInput(id: "ready-host", name: "Ready host with a longer name"),
            NotificationHostInput(id: "failed-host", name: "Failed host"),
        ]
        let statuses: [String: NotificationHostStatus] = failed
            ? ["failed-host": .failed(detail: notificationInstallErrorMessage(code: "codex_config_changed"))]
            : ["ready-host": .ready, "failed-host": .ready]
        return NotificationSettingsModel(
            hosts: hosts, freeTier: false, hasPro: true, requiresInvitation: false,
            configured: true, hasCredentials: true, initialStatuses: statuses,
            actions: NotificationSettingsActions())
    }

    private func securityModel() -> SecuritySettingsModel {
        let store = SecurityMemoryStore(.ok(StoredBiometricValues(enabled: true, policy: .oncePerUnlock)))
        return SecuritySettingsModel(
            store: store, confirm: { true },
            initial: BiometricSettings(enabled: true, policy: .oncePerUnlock))
    }

    private func snapshot() -> HardwareStatusSnapshot {
        HardwareStatusSnapshot(
            hostname: "Mac mini", osInfo: "Darwin 25.0", uptime: "up 2 days, 3:00",
            workingDirectory: "/Users/tester/project", loadAverage: "0.42 0.38 0.30",
            memoryUsage: "4.2 / 8.0 GB", diskUsage: "38 / 120 GB (32%)", checkedAt: now)
    }

    private func serverInfoVC(withLive: Bool = false) -> ServerInfoViewController {
        let serverModel = ServerInfoModel(
            target: ServerInfoTarget(id: "host", name: "Mac mini", address: "mini.local", keyKind: .none),
            collector: UIKitStatusCollector(), gate: UIKitStatusGate(),
            initialStatus: .online(snapshot()))
        var live: LiveTaskStatusModel?
        if withLive {
            live = LiveTaskStatusModel(
                hostId: "host", hostName: "Mac mini", canStart: true,
                bridge: UIKitLiveBridge(LiveTaskActivityState(
                    supported: true, enabled: true, activityId: "id",
                    hostId: "host", hostName: "Mac mini", phase: "ready",
                    pushToStart: true, startToken: String(repeating: "c", count: 64))),
                relay: UIKitLiveRelay(), store: MemoryLiveTaskStatusStore())
        }
        return ServerInfoViewController(
            theme: .shinphonyDark, model: serverModel, liveModel: live)
    }

    func testSettingsScreensHaveNoAX3OrAX5Violations() {
        assertClean(AccessibilityAudit.matrix("settings-root") {
            SettingsRootViewController(
                theme: .shinphonyDark, model: self.appearanceModel(),
                appVersion: "1.2.3", appBuild: "42", terminal: self.terminalModel(),
                terminalFonts: TerminalFontProvider(fontDirectory: nil))
        })
        assertClean(AccessibilityAudit.matrix("settings-placeholder") {
            SettingsPlaceholderViewController(
                theme: .shinphonyDark, title: "Notifications",
                message: "Notification settings arrive with the notifications settings page.")
        })
        assertClean(AccessibilityAudit.matrix("settings-appearance") {
            AppearanceViewController(theme: .shinphonyDark, model: self.appearanceModel())
        })
        assertClean(AccessibilityAudit.matrix("settings-licences") {
            LicencesViewController(theme: .shinphonyDark, licences: LicenceCatalog.load())
        })
        assertClean(AccessibilityAudit.matrix("settings-licence") {
            LicenceDetailViewController(
                theme: .shinphonyDark,
                entry: LicenceEntry(name: "libssh2", version: "1.11", text: String(repeating: "BSD-3-Clause license text. ", count: 40)))
        })
        assertClean(AccessibilityAudit.matrix("settings-terminal") {
            TerminalSettingsViewController(
                theme: .shinphonyDark, model: self.terminalModel(),
                fonts: TerminalFontProvider(fontDirectory: nil))
        })
        assertClean(AccessibilityAudit.matrix("settings-terminal-font-picker") {
            TerminalFontPickerViewController(
                theme: .shinphonyDark, model: self.terminalModel(),
                fonts: TerminalFontProvider(fontDirectory: nil))
        })
        assertClean(AccessibilityAudit.matrix("settings-terminal-colors") {
            TerminalPalettePickerViewController(theme: .shinphonyDark, model: self.terminalModel())
        })
        assertClean(AccessibilityAudit.matrix("settings-notifications") {
            NotificationsViewController(theme: .shinphonyDark, model: self.notificationModel())
        })
        assertClean(AccessibilityAudit.matrix("settings-notification-host-failed") {
            NotificationHostViewController(
                theme: .shinphonyDark, model: self.notificationModel(failed: true), hostId: "failed-host")
        })
        assertClean(AccessibilityAudit.matrix("settings-security") {
            SecurityViewController(
                theme: .shinphonyDark, model: self.securityModel(),
                previewModel: PreviewPreferenceModel(savedHidden: false, persist: { _ in }))
        })
        assertClean(AccessibilityAudit.matrix("settings-biometric-policy") {
            BiometricPolicyViewController(theme: .shinphonyDark, model: self.securityModel())
        })
        assertClean(AccessibilityAudit.matrix("settings-security-choice") {
            SecurityChoiceViewController(
                theme: .shinphonyDark, title: "Stay unlocked in the background",
                identifierPrefix: "security.window",
                options: [(5, "For 5 minutes"), (15, "For 15 minutes"), (60, "For 1 hour")],
                selected: 15, onSelect: { _ in })
        })
        assertClean(AccessibilityAudit.matrix("settings-preview-preference") {
            PreviewPreferenceViewController(
                theme: .shinphonyDark,
                model: PreviewPreferenceModel(savedHidden: false, persist: { _ in }))
        })
        assertClean(AccessibilityAudit.matrix("settings-hook-host") {
            let bound = TargetBoundSecuritySummary()
            bound.retarget("host-1")
            let gen = bound.beginLoad(for: "host-1")
            bound.completeLoad(generation: gen, for: "host-1",
                               summary: HostSecuritySummary(title: "SSH login", status: "Cleanup pending"))
            let model = HookSetupModel(
                initialStatus: HookStatus(.ready), check: { HookStatus(.ready) },
                install: { _ in HookStatus(.ready) })
            return HookHostViewController(
                theme: .shinphonyDark, model: model, summary: bound,
                onNotifications: {}, onSecureLogin: {})
        })
        assertClean(AccessibilityAudit.matrix("settings-paired-devices") {
            PairedDevicesViewController(theme: .shinphonyDark, model: nil, onClose: {})
        })
        assertClean(AccessibilityAudit.matrix("settings-phone") {
            PhoneSettingsViewController(
                theme: .shinphonyDark,
                model: PhoneSettingsModel(
                    hosts: [PhoneHostRef(id: "h1", name: "Mac mini"), PhoneHostRef(id: "h2", name: "devbox")],
                    permissionText: "Allowed", onSystemSettings: {}, onHost: { _ in }))
        })
        assertClean(AccessibilityAudit.matrix("settings-voice") {
            VoiceSettingsViewController(
                theme: .shinphonyDark,
                model: VoiceSettingsModel(
                    settingsStore: UIKitVoiceSettingsStore(),
                    secretStore: UIKitVoiceSecretStore(), allowAdvanced: { true }))
        })
        assertClean(AccessibilityAudit.matrix("settings-support-diagnostics") {
            SupportDiagnosticsViewController(
                theme: .shinphonyDark, diagnostics: SupportDiagnostics(),
                trace: TapTrace(), now: { self.now }, copyText: { _ in })
        })
        assertClean(AccessibilityAudit.matrix("settings-help-privacy") {
            HelpAndPrivacyViewController(theme: .shinphonyDark)
        })
        assertClean(AccessibilityAudit.matrix("settings-server-info") {
            self.serverInfoVC()
        })
        assertClean(AccessibilityAudit.matrix("settings-server-info-live") {
            self.serverInfoVC(withLive: true)
        })
    }

    func testHostRendersNR78AX3VoiceSettingsScenes() async throws {
        var written = 0
        for (name, theme, hostTheme) in [
            ("dark", ShinTheme.shinphonyDark, HostRender.Theme.dark),
            ("light", ShinTheme.solarizedLight, HostRender.Theme.light),
        ] {
            let settings = VoiceSettings(
                engine: .openAiCompatible, openAiKey: "k",
                postEnabled: true, postBaseUrl: "https://api.openai.com/v1",
                postModel: "gpt-4.1-mini", postKey: "k")
            let store = UIKitVoiceSettingsStore(stored: settings)
            let model = VoiceSettingsModel(
                settingsStore: store, secretStore: UIKitVoiceSecretStore(keys: [
                    "openAi": "k", "post": "k",
                ]), allowAdvanced: { false })
            await model.load()
            let vc = VoiceSettingsViewController(theme: theme, model: model)
            let nav = VoiceSettingsFixtures.nav(vc)
            let png = try HostRender.png(
                of: nav, size: HostRender.Device.iPhone.size, theme: hostTheme,
                contentSizeCategory: .accessibilityExtraLarge)
            XCTAssertGreaterThan(png.count, 3000)
            if let directory = HostRender.outputDirectory {
                try HostRender.write(png, name: "nr78-settings-voice-\(name)", to: directory)
                written += 1
            }
        }
        if HostRender.outputDirectory != nil { XCTAssertEqual(written, 2) }
    }
}
#endif
