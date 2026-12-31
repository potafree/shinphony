#if DEBUG
import AppCore
import AppShell
import AppWiring
import FilesUI
import GitUI
import HomeUI
import Inventory
import MigrationUI
import NotifyUI
import OnboardingUI
import ServerUI
import SettingsUI
import ScreenUI
import Sessions
import ShinAuth
import ShinFiles
import ShinGit
import ShinKit
import ShinL10n
import ShinModels
import ShinPairing
import ShinphonyRemoteScreen
import ShinStore
import ShinTrace
import ShinVoice
import ShinDesign
import TerminalCore
import TerminalRenderer
import TerminalScreen
import TerminalUI
import UIKit

/// #891: Deterministic Page Map UI Visual Atlas scene router (`#if DEBUG` only).
///
/// `tool/ui_atlas.py` launches the app with `-ShinAtlasScene <id>`; this router mounts every user-visible
/// production view controller in `docs/ui-atlas/page-map.json` over 100% in-memory deterministic fixtures.
/// Reuses `DebugStoreDemoScenes` where already covered, with zero network, zero real hosts, and zero personal data.
/// Guarded by `native-ios/tool/checks.d/71-release-no-spike.sh` (0 `DebugAtlas` symbols or strings in Release).
@MainActor
enum DebugAtlasScenes {
    static let argument = "-ShinAtlasScene"
    static let themeArgument = "-ShinAtlasTheme"
    static let categoryArgument = "-ShinAtlasCategory"

    private static func value(for flag: String, in arguments: [String]) -> String? {
        guard let index = arguments.firstIndex(of: flag) else { return nil }
        let next = arguments.index(after: index)
        guard next < arguments.endIndex else { return nil }
        let value = arguments[next]
        return value.isEmpty || value.hasPrefix("-") ? nil : value
    }

    static func sceneID(from arguments: [String] = ProcessInfo.processInfo.arguments) -> String? {
        value(for: argument, in: arguments)
    }

    static func theme(from arguments: [String] = ProcessInfo.processInfo.arguments) -> ShinTheme {
        let raw = value(for: themeArgument, in: arguments)?.lowercased()
            ?? ProcessInfo.processInfo.environment["SHIN_ATLAS_THEME"]?.lowercased()
        return raw == "light" ? .appLight : .appDark
    }

    static func contentSizeCategory(from arguments: [String] = ProcessInfo.processInfo.arguments) -> UIContentSizeCategory? {
        let raw = value(for: categoryArgument, in: arguments)?.lowercased()
            ?? ProcessInfo.processInfo.environment["SHIN_ATLAS_CATEGORY"]?.lowercased()
        switch raw {
        case "ax3", "accessibilityextralarge": return .accessibilityExtraLarge
        case "ax5", "accessibilityextraextraextralarge": return .accessibilityExtraExtraExtraLarge
        case "default", "large": return .large
        default: return nil
        }
    }

    static func makeRoot(for id: String, windowScene: UIWindowScene?) -> UIViewController? {
        let theme = Self.theme()
        let category = Self.contentSizeCategory()
        let style: UIUserInterfaceStyle = theme.isDark ? .dark : .light
        let isWide = (windowScene?.screen.bounds.width ?? 393) >= 700
        let root: UIViewController?
        switch id {
        // MARK: - Home
        case "home-dashboard":
            root = DebugStoreDemoScenes.makeRoot(for: isWide ? "ipad-home" : "iphone-home", windowScene: windowScene)
        case "home-dashboard-hc-stale":
            root = wrapNav(homeDashboardHcStaleVC(theme: theme, compact: !isWide), theme: theme)
        case "home-empty":
            root = DebugStoreDemoScenes.makeRoot(for: "onboard-empty-home", windowScene: windowScene)
        case "home-new-session":
            root = presentSheetOverBackdrop(theme: theme) {
                let panel = newSessionVC(theme: theme)
                let nav = UINavigationController(rootViewController: panel)
                nav.overrideUserInterfaceStyle = style
                NewSessionViewController.configurePresentation(of: nav, regularWidth: isWide)
                return nav
            }
        case "home-session-switcher":
            root = DebugStoreDemoScenes.makeRoot(for: "iphone-sessions", windowScene: windowScene)
        case "home-session-switcher-nested":
            root = wrapNav(nestedSessionSwitcherVC(theme: theme), theme: theme)
        case "home-connection-details":
            root = presentSheetOverBackdrop(theme: theme) {
                let nav = UINavigationController(rootViewController: connectionDetailsVC(theme: theme))
                nav.overrideUserInterfaceStyle = style
                return nav
            }
        case "home-herdr-history":
            root = presentSheetOverBackdrop(theme: theme) {
                let nav = UINavigationController(rootViewController: herdrHistoryVC(theme: theme))
                nav.overrideUserInterfaceStyle = style
                return nav
            }

        // MARK: - Terminal
        case "terminal-active":
            root = DebugStoreDemoScenes.makeRoot(for: isWide ? "duo-open" : "iphone-terminal", windowScene: windowScene)
        case "terminal-capsule":
            root = DebugStoreDemoScenes.makeRoot(for: isWide ? "ipad-terminal" : "iphone-capsule", windowScene: windowScene)
        case "terminal-attach":
            root = DebugStoreDemoScenes.makeRoot(for: "iphone-attach", windowScene: windowScene)
        case "terminal-attach-states":
            root = terminalAttachStatesVC(theme: theme)
        case "terminal-voice-preview":
            root = DebugStoreDemoScenes.makeRoot(for: isWide ? "ipad-voice" : "iphone-voice", windowScene: windowScene)
        case "terminal-voice-preview-rewritten":
            root = presentSheetOverBackdrop(theme: theme) {
                let sheet = voicePreviewRewrittenVC(theme: theme).makePresentation()
                sheet.overrideUserInterfaceStyle = style
                return sheet
            }
        case "terminal-attach-picker":
            root = presentSheetOverBackdrop(theme: theme) {
                AttachmentPickerSheetViewController(theme: theme, hasClipboardImage: true).makePresentation()
            }
        case "terminal-attach-quality":
            root = presentSheetOverBackdrop(theme: theme) {
                AttachmentQualitySheetViewController(
                    theme: theme,
                    offer: AttachmentQualityOffer(
                        stored: .smaller,
                        videoSizeLine: "Original 18.4 MB · Smaller ~4.2 MB",
                        fileCount: 2)).makePresentation()
            }
        case "terminal-attach-preview":
            root = wrapNav(ComposerAttachmentPreviewViewController(
                theme: theme, image: samplePreviewImage(theme: theme), displayName: "card-padding.png"), theme: theme)
        case "terminal-image-editor":
            root = ImageEditorViewController(
                theme: theme, data: samplePreviewImage(theme: theme).pngData() ?? Data(),
                name: "card-padding.png", hostName: "Production").makePresentation()
        case "terminal-command-output-setup":
            root = wrapNav(CommandOutputSetupViewController(theme: theme, writeClipboard: { _ in }), theme: theme)
        case "terminal-keybar-settings":
            root = wrapNav(KeyBarSettingsViewController(theme: theme, model: demoKeyBarModel()), theme: theme)
        case "terminal-keybar-settings-pinned-full":
            root = wrapNav(KeyBarSettingsViewController(theme: theme, model: demoKeyBarPinnedFullModel()), theme: theme)
        case "terminal-custom-action-editor":
            root = wrapNav(CustomActionEditorViewController(
                theme: theme, model: demoKeyBarModel(), existing: sampleCustomAction()), theme: theme)
        case "terminal-herdr-helpers":
            let backdrop = DebugStoreDemoScenes.makeRoot(
                for: isWide ? "duo-open" : "iphone-terminal", windowScene: windowScene) ?? UIViewController()
            root = AtlasSheetHost(content: backdrop, makeSheet: { herdrHelpersVC(theme: theme) }, present: { host, sheet in
                guard let helpers = sheet as? HerdrHelpersViewController,
                      let page = firstTerminalPage(in: host) else {
                    host.present(sheet, animated: false)
                    return
                }
                page.presentHelpers(helpers, folds: [], animated: false)
            })
        case "terminal-herdr-helpers-hc-scrolled":
            let backdrop = atlasTerminalPage(theme: theme) ?? UIViewController()
            root = AtlasSheetHost(content: backdrop, makeSheet: { herdrHelpersHcScrolledVC(theme: theme) }, present: { host, sheet in
                if let helpers = sheet as? HerdrHelpersViewController,
                   let page = firstTerminalPage(in: host) {
                    page.presentHelpers(helpers, folds: [], animated: false)
                } else {
                    host.present(sheet, animated: false)
                }
            })
        case "terminal-hc-history":
            root = hcHistoryVC(theme: theme)
        case "terminal-cleanup-copy":
            root = wrapNav(CleanUpCopyPanelViewController(
                source: Self.richCleanupSource,
                reflowed: Self.richCleanupReflowed,
                theme: theme), theme: theme)
        case "terminal-switcher-card":
            root = switcherCardScene(theme: theme, singleSession: false, isWide: isWide)
        case "terminal-switcher-card-single":
            root = switcherCardScene(theme: theme, singleSession: true, isWide: isWide)
        case "terminal-hc-inspect-sheet":
            root = presentSheetOverBackdrop(theme: theme) {
                let sheet = hcInspectSheetVC(theme: theme)
                sheet.overrideUserInterfaceStyle = style
                return sheet
            }
        case "terminal-herdr-orientation":
            root = presentSheetOverBackdrop(theme: theme) {
                let sheet = herdrOrientationVC(theme: theme)
                sheet.overrideUserInterfaceStyle = style
                return sheet
            }
        case "terminal-tool-host-banner":
            root = wrapNav(toolHostBannerVC(theme: theme), theme: theme)
        case "terminal-leaf-lineage":
            root = terminalLeafLineageVC(theme: theme)

        // MARK: - Files
        case "files-browser":
            root = wrapNav(fileBrowserVC(theme: theme, rich: false), theme: theme)
        case "files-browser-rich":
            root = wrapNav(fileBrowserVC(theme: theme, rich: true), theme: theme)
        case "files-rename":
            root = presentSheetOverBackdrop(theme: theme) {
                let nav = fileBrowserRenameVC(theme: theme).makePresentation(compactWidth: !isWide)
                nav.overrideUserInterfaceStyle = style
                return nav
            }
        case "files-create":
            root = presentSheetOverBackdrop(theme: theme) {
                let nav = fileBrowserCreateVC(theme: theme).makePresentation(compactWidth: !isWide)
                nav.overrideUserInterfaceStyle = style
                return nav
            }
        case "files-directory-picker":
            root = wrapNav(directoryPickerVC(theme: theme), theme: theme)
        case "files-preview":
            root = wrapNav(filePreviewVC(theme: theme, editor: false), theme: theme)
        case "files-editor":
            root = wrapNav(filePreviewVC(theme: theme, editor: true), theme: theme)
        case "files-mermaid-fullscreen":
            root = mermaidFullscreenScene(theme: theme)
        case "files-preview-markdown-rich":
            root = wrapNav(filePreviewVariantVC(theme: theme, variant: .markdownRich), theme: theme)
        case "files-preview-markdown-mermaid-err":
            root = wrapNav(filePreviewVariantVC(theme: theme, variant: .mermaidError), theme: theme)
        case "files-preview-image":
            root = wrapNav(filePreviewVariantVC(theme: theme, variant: .image), theme: theme)
        case "files-preview-pdf-placeholder":
            root = wrapNav(filePreviewVariantVC(theme: theme, variant: .pdfPlaceholder), theme: theme)
        case "files-preview-error-notfound":
            root = wrapNav(filePreviewVariantVC(theme: theme, variant: .notFound), theme: theme)
        case "files-preview-code-line-highlight":
            root = wrapNav(filePreviewVariantVC(theme: theme, variant: .codeLineHighlight), theme: theme)

        // MARK: - Git
        case "git-workspace":
            root = DebugStoreDemoScenes.makeRoot(for: "ipad-git", windowScene: windowScene)
        case "git-workspace-diff-rich":
            root = wrapNav(gitWorkspaceVariantVC(theme: theme, variant: .diffRich), theme: theme)
        case "git-workspace-history":
            root = wrapNav(gitWorkspaceVariantVC(theme: theme, variant: .history), theme: theme)
        case "git-workspace-clean":
            root = wrapNav(gitWorkspaceVariantVC(theme: theme, variant: .clean), theme: theme)

        // MARK: - Settings
        case "settings-root":
            root = wrapNav(settingsRootVC(theme: theme))
        case "settings-appearance":
            root = wrapNav(AppearanceViewController(theme: theme, model: demoAppearanceModel()))
        case "settings-language":
            root = wrapNav(LanguageSettingsViewController(theme: theme, model: demoLanguageModel()))
        case "settings-home-layout":
            root = wrapNav(HomeLayoutViewController(theme: theme, model: demoHomeLayoutModel()))
        case "settings-terminal":
            root = wrapNav(TerminalSettingsViewController(
                theme: theme, model: demoTerminalAppearanceModel(),
                fonts: TerminalFontProvider(fontDirectory: nil),
                frameRateModel: demoFrameRateModel()))
        case "settings-terminal-font":
            root = wrapNav(TerminalFontPickerViewController(
                theme: theme, model: demoTerminalAppearanceModel(),
                fonts: TerminalFontProvider(fontDirectory: nil)))
        case "settings-terminal-palette":
            root = wrapNav(TerminalPalettePickerViewController(
                theme: theme, model: demoTerminalAppearanceModel()))
        case "settings-terminal-framerate":
            root = wrapNav(TerminalFrameRatePickerViewController(
                theme: theme, model: demoFrameRateModel()))
        case "settings-voice":
            root = wrapNav(VoiceSettingsViewController(theme: theme, model: demoVoiceSettingsModel()))
        case "settings-notifications":
            root = wrapNav(NotificationsViewController(
                theme: theme, model: demoNotificationSettingsModel(),
                previewModel: demoNotificationPreviewModel()))
        case "settings-notification-host":
            root = wrapNav(NotificationHostViewController(
                theme: theme, model: demoNotificationSettingsModel(), hostId: "prod"))
        case "settings-notification-preview":
            root = wrapNav(NotificationPreviewPickerViewController(
                theme: theme, model: demoNotificationPreviewModel()))
        case "settings-keepalive":
            root = wrapNav(BackgroundKeepAliveViewController(theme: theme, model: demoKeepAliveModel()))
        case "settings-security":
            root = wrapNav(SecurityViewController(
                theme: theme, model: demoSecurityModel(),
                previewModel: PreviewPreferenceModel(savedHidden: false, persist: { _ in }),
                kindName: "Face ID"))
        case "settings-biometric-policy":
            root = wrapNav(BiometricPolicyViewController(
                theme: theme, model: demoSecurityModel(), kindName: "Face ID"))
        case "settings-security-choice":
            root = wrapNav(SecurityChoiceViewController(
                theme: theme, title: "Auto-Lock Timeout", identifierPrefix: "atlas.security.timeout",
                options: [(0, "Immediately"), (5, "5 minutes"), (15, "15 minutes"), (60, "1 hour")],
                selected: 5, onSelect: { _ in }))
        case "settings-preview-preference":
            root = wrapNav(PreviewPreferenceViewController(
                theme: theme, model: PreviewPreferenceModel(savedHidden: false, persist: { _ in })))
        case "settings-host-monitor":
            root = wrapNav(hostMonitorVC(theme: theme))
        case "settings-hook-host":
            root = wrapNav(hookHostVC(theme: theme))
        case "settings-paired-devices":
            root = wrapNav(pairedDevicesVC(theme: theme))
        case "settings-phone-settings":
            root = wrapNav(PhoneSettingsViewController(
                theme: theme,
                model: PhoneSettingsModel(
                    hosts: [PhoneHostRef(id: "prod", name: "Production"), PhoneHostRef(id: "staging", name: "Staging")],
                    permissionText: "Allowed", onSystemSettings: {}, onHost: { _ in })))
        case "settings-server-info":
            root = wrapNav(serverInfoVC(theme: theme))
        case "settings-support-diagnostics":
            root = wrapNav(SupportDiagnosticsViewController(
                theme: theme, diagnostics: SupportDiagnostics(), trace: TapTrace(),
                now: { Self.fixedNow }, copyText: { _ in }))
        case "settings-help-privacy":
            root = wrapNav(HelpAndPrivacyViewController(
                theme: theme, appVersion: "1.3.0", appBuild: "243", copyText: { _ in }))
        case "settings-licences":
            root = wrapNav(LicencesViewController(theme: theme, licences: demoLicences()))
        case "settings-licence-detail":
            root = wrapNav(LicenceDetailViewController(theme: theme, entry: demoLicences()[0]))

        // MARK: - Server
        case "server-editor":
            root = wrapNav(ServerEditorViewController(
                theme: theme, original: demoServer, storedKeys: demoStoredKeys(),
                defaultUsername: "me", savedPassword: "",
                onSave: { _ in }, onCancel: {}, onDelete: {}))
        case "server-jump-host":
            root = wrapNav(JumpHostEditorViewController(
                theme: theme,
                draft: JumpHostDraft(jump: SshJumpHost(name: "Bastion", host: "bastion.example.internal",
                                                       port: 22, username: "me")),
                editing: true, onSave: { _ in }))
        case "server-delete":
            root = wrapNav(DeleteComputerViewController(
                theme: theme,
                confirmation: DeleteComputerConfirmation(
                    server: demoServer, hasDeviceKey: .yes, notificationsConfigured: true),
                serverID: demoServer.id, revocation: nil, onDelete: {}, onCancel: {}))
        case "server-connection-failure":
            root = wrapNav(ConnectionFailureViewController(
                theme: theme,
                model: ConnectionFailureModel(
                    title: "Could not reach Production",
                    explanation: "The connection to prod.example.invalid:22 timed out after 15 seconds.",
                    nextStep: "Check that your computer is awake and reachable on this network, then retry.",
                    hopLabel: "prod.example.invalid:22",
                    failureClass: .network,
                    code: "SSH_TIMEOUT",
                    isLocal: false,
                    offersRetry: true,
                    diagnosticsSummary: "Target: me@prod.example.invalid:22\nError: TCP connect timed out"),
                onShowDiagnostics: {}))
        case "server-diagnostics-summary":
            root = wrapNav(DiagnosticsSummaryViewController(
                theme: theme,
                summaryText: "Target: me@prod.example.invalid:22\nTransport: Direct SSH\nResult: Timeout after 15s\nLocal IP: 192.0.2.14"))
        case "server-browser-fallback":
            root = wrapNav(BrowserFallbackViewController(
                theme: theme, address: "https://docs.shinphony.example/troubleshoot"))
        case "server-device-keys":
            root = wrapNav(DeviceKeyListViewController(
                theme: theme, keys: [demoDeviceKey()], onSelect: { _ in }, onAdd: {}, onDelete: { _ in }))
        case "server-device-key-detail":
            root = wrapNav(DeviceKeyDetailViewController(
                theme: theme, detail: demoDeviceKey(), gate: AtlasDemoDeviceKeyGate(), onImportAgain: {}))
        case "server-host-key-setup":
            root = wrapNav(HostKeySetupViewController(
                theme: theme,
                snapshot: {
                    HostKeySetupSnapshot(
                        id: "prod", name: "Production", loginMethod: .deviceKey,
                        usesDeviceKey: true, supported: true, biometricName: "Face ID",
                        deviceKeyName: "iPhone Secure Enclave",
                        routes: [HostKeyRouteNode(id: "prod", name: "Production", statusText: "Device key active")],
                        requiresFaceID: true,
                        faceIDRiskText: "Anyone with an unlocked phone could open Production.")
                },
                onEnroll: {}))
        case "server-key-import":
            root = wrapNav(KeyImportViewController(
                theme: theme, model: KeyImportModel(inspector: { _, _ in throw PrivateKeyInspectionError.notAKey }),
                onImported: { _ in }, onCancel: {}))
        case "server-public-key":
            root = wrapNav(PublicKeyViewController(
                theme: theme,
                details: PublicKeyDetails(
                    algorithm: "ecdsa-sha2-nistp256",
                    fingerprint: "SHA256:q3Zk7mX0aT1nWc8pRvLd2eUo5HyJb9sNfGtAi4KxVQE",
                    publicKeyLine: "ecdsa-sha2-nistp256 AAAAE2VjZHNhLXNoYTItbmlzdHAyNTYAAAAIbmlzdHAyNTY= shinphony-iphone"),
                onDone: {}))
        case "server-host-key-confirm":
            root = wrapNav(HostKeyConfirmationViewController(
                theme: theme,
                model: HostKeyConfirmationModel(
                    question: HostKeyQuestion(
                        host: "prod.example.invalid", port: 22, hop: .target,
                        algorithm: "ssh-ed25519",
                        fingerprint: "SHA256:9xKm3pQ8rV2wY5zB7nC4dF1gH6jL0mN3pQ8rS2tU5vW",
                        change: .firstSeen),
                    note: .none),
                onTrust: {}, onReject: {}), theme: theme)
        case "server-host-key-changed":
            root = wrapNav(HostKeyConfirmationViewController(
                theme: theme,
                model: HostKeyConfirmationModel(
                    question: HostKeyQuestion(
                        host: "prod.example.invalid", port: 22, hop: .target,
                        algorithm: "ssh-ed25519",
                        fingerprint: "SHA256:Zz99UnexpectedHostKeyFingerprintPresentedNow42",
                        change: .replaces(previousFingerprint: "SHA256:9xKm3pQ8rV2wY5zB7nC4dF1gH6jL0mN3pQ8rS2tU5vW")),
                    note: .none),
                onTrust: {}, onReject: {}), theme: theme)
        case "server-known-hosts":
            root = wrapNav(KnownHostsViewController(
                theme: theme,
                model: KnownHostsListModel(entries: [
                    KnownHostEntry(
                        host: "prod.example.invalid", port: 22, keyType: "ssh-ed25519",
                        fingerprint: "SHA256:9xKm3pQ8rV2wY5zB7nC4dF1gH6jL0mN3pQ8rS2tU5vW",
                        trustedAt: "2026-12-18T10:15:00Z"),
                    KnownHostEntry(
                        host: "staging.example.invalid", port: 22, keyType: "ssh-ed25519",
                        fingerprint: "SHA256:2aBc4dEf6gHi8jKl0mNo2pQr4sTu6vWx8yZa0bCd2eF",
                        trustedAt: "2026-12-19T14:30:00Z"),
                ])))
        case "server-password-entry":
            root = wrapNav(PasswordEntryViewController(
                theme: theme, model: PasswordEntryModel(protectOnly: false),
                targetLabel: "me@prod.example.invalid",
                onSubmit: { _, _ in }, onCancel: {}))
        case "server-keyboard-interactive":
            root = wrapNav(KeyboardInteractiveViewController(
                theme: theme, targetLabel: "me@prod.example.invalid",
                drafts: KeyboardInteractiveDrafts.make([
                    (text: "Password:", echo: false),
                    (text: "Verification code:", echo: true),
                ]),
                onSubmit: { _ in }, onCancel: {}))

        // MARK: - Onboarding
        case "onboarding-start":
            root = wrapNav(OnboardingStartViewController(
                theme: theme,
                model: OnboardingStartModel(
                    prefs: MemoryOnboardingPrefs(), computers: 0,
                    clock: { Self.fixedNow }, commerce: { nil }),
                callbacks: OnboardingStartViewController.Callbacks(
                    onAddComputer: {}, onOpenDocs: { _ in }, onStep: { _ in },
                    onStartTrial: {}, onBuy: {}, onConnectSSH: {}, onScanCode: {}, onPasteLink: {})))
        case "onboarding-pairing-install":
            root = DebugStoreDemoScenes.makeRoot(for: "iphone-pairing", windowScene: windowScene)
        case "onboarding-pairing-paste":
            root = wrapNav(PairingPastePickViewController(
                theme: theme, model: PairingFlowModel(), onSubmit: { _ in }, onPickImage: {}))
        case "onboarding-pairing-confirm":
            root = DebugStoreDemoScenes.makeRoot(for: "onboard-confirm", windowScene: windowScene)
        case "onboarding-pairing-sas":
            root = DebugStoreDemoScenes.makeRoot(for: "onboard-pair-code", windowScene: windowScene)
        case "onboarding-pairing-connected":
            root = wrapNav(PairingConnectedViewController(
                theme: theme, model: PairingFlowModel(),
                connected: ConnectedComputer(
                    id: "prod", name: "Mac mini", username: "dev", address: "example-mac.local", port: 22),
                onDone: {}, onOpenTerminal: {}, onNotifications: {}))
        case "onboarding-pairing-notify-handoff":
            root = wrapNav(PairingNotificationHandoffViewController(
                theme: theme, model: PairingFlowModel(), onOpenSettings: {}))
        case "onboarding-connected-sheet":
            root = DebugStoreDemoScenes.makeRoot(for: "onboard-connected", windowScene: windowScene)
        case "onboarding-openssh-import":
            root = wrapNav(OpenSshImportViewController(
                theme: theme, existing: [demoServer],
                text: "Host staging\n  HostName staging.example.invalid\n  User me\n  Port 22\n",
                onImport: { _ in }, onCancel: {}))

        // MARK: - Notify
        case "notify-permission-prompt":
            root = wrapNav(NotificationPermissionPromptViewController(theme: theme))
        case "notify-question-panel":
            root = wrapNav(QuestionPanelViewController(
                theme: theme,
                question: TaskQuestion(
                    text: "Keep the old error codes as aliases?",
                    options: ["Yes, keep aliases for 1 release", "No, remove old codes now"]),
                contextText: "Production · fieldnotes",
                target: "prod/cl-tidy",
                eventId: "atlas-evt-001",
                availability: { .answerable },
                onSend: { _, _ in }), theme: theme)
        case "notify-question-panel-multiple-states":
            root = wrapNav(QuestionPanelViewController(
                theme: theme,
                question: TaskQuestion(
                    text: "2 questions",
                    options: [],
                    body: "1. Should release notes include breaking CLI flag removals?\n2. Migrate legacy ~/.shinphony/known_hosts automatically on launch?"),
                contextText: "Production · release-bot · Connecting",
                target: "prod/release-bot",
                eventId: "atlas-evt-002",
                availability: { .connecting },
                onSend: { _, _ in }), theme: theme)

        // MARK: - Migration
        case "migration-recovery-list":
            root = wrapNav(MigrationRecoveryListViewController(
                theme: theme,
                items: [
                    MigrationRecoveryItem(kind: .passwordNeedsReentry),
                    MigrationRecoveryItem(kind: .knownHostsUnreadable),
                    MigrationRecoveryItem(kind: .notificationsNeedSetup),
                ]))
        case "migration-unreadable":
            root = wrapNav(MigrationUnreadableViewController(
                theme: theme,
                diagnostic: MigrationDiagnosticRecord(statuses: [
                    .serverProfiles: .unreadable(reason: "Corrupt JSON payload"),
                    .knownHosts: .ok(count: 2),
                ])))

        // MARK: - Remote screen (GA)
        case "screen-live-toolbar", "screen-live-keystrip-keyboard", "screen-zoom-region-magnifier",
             "screen-connecting-reconnecting", "screen-error-disconnected",
             "screen-desktop-locked-and-input-blocked":
            root = screenScene(id: id, theme: theme)
        case "screen-host-status-ready":
            root = presentSheetOverBackdrop(theme: theme) {
                let sheet = ScreenHostStatusViewController(
                    hostName: "kubuntu", platform: .linux,
                    status: HookAppStatus(
                        state: .ready, version: "1.1.0+12",
                        screenStatus: HookScreenStatus(
                            installed: true, running: true, enabled: true, screenPermission: true,
                            inputPermission: true, desktop: "active", ports: [47310])),
                    theme: theme)
                let nav = UINavigationController(rootViewController: sheet)
                nav.overrideUserInterfaceStyle = style
                return nav
            }
        case "screen-host-status-setup-gap":
            root = presentSheetOverBackdrop(theme: theme) {
                let sheet = ScreenHostStatusViewController(
                    hostName: "review-server", platform: .linux,
                    status: HookAppStatus(
                        state: .notInstalled,
                        screenStatus: HookScreenStatus(
                            installed: false, running: false, enabled: false, screenPermission: false,
                            inputPermission: false, desktop: "none", ports: [])),
                    theme: theme)
                let nav = UINavigationController(rootViewController: sheet)
                nav.overrideUserInterfaceStyle = style
                return nav
            }

        default:
            root = nil
        }

        if let root {
            root.overrideUserInterfaceStyle = style
            if let category {
                root.traitOverrides.preferredContentSizeCategory = category
            }
            root.view.accessibilityIdentifier = "atlas-scene-\(id)"
        }
        return root
    }

    // MARK: - Remote screen fixtures

    /// Mounts `ScreenViewController` over a scripted in-memory host (no network): the controller dials a transport
    /// that answers `Welcome` and the scene's messages, then a synthetic desktop frame is presented.
    private static func screenScene(id: String, theme: ShinTheme) -> UIViewController {
        let platform = id == "screen-error-disconnected" ? "Linux" : "Darwin"
        let transport = AtlasScreenTransport(script: screenScript(for: id))
        let dialer: ScreenSessionController.Dialer
        if id == "screen-connecting-reconnecting" {
            dialer = {
                try await Task.sleep(nanoseconds: 3_600_000_000_000)
                throw CancellationError()
            }
        } else {
            dialer = { ScreenDialEndpoint(transport: transport, token: "atlas") }
        }
        let controller = ScreenSessionController(
            serverName: "Studio Mac", hostPlatform: platform, autoReconnect: .disabled,
            networkMonitor: ManualScreenNetworkMonitor(), dialer: dialer)
        let vc = ScreenViewController(controller: controller, theme: theme)
        vc.title = "Studio Mac · Screen"
        vc.navigationItem.largeTitleDisplayMode = .never
        vc.navigationItem.leftBarButtonItem = UIBarButtonItem(systemItem: .close, primaryAction: UIAction { _ in })
        controller.connect()
        transport.onScriptDone = { @MainActor in
            switch id {
            case "screen-zoom-region-magnifier":
                if let whole = ScreenPixelFrame.makeSyntheticDesktop(width: 1440, height: 900),
                   let region = ScreenPixelFrame.makeSyntheticDesktop(width: 720, height: 450) {
                    controller.presentSyntheticFrame(
                        region, backdrop: whole, region: CGRect(x: 360, y: 225, width: 720, height: 450))
                }
            case "screen-error-disconnected":
                break
            default:
                if let frame = ScreenPixelFrame.makeSyntheticDesktop(width: 1440, height: 900) {
                    controller.presentSyntheticFrame(frame, cursor: ScreenCursorState(x: 720, y: 450, isVisible: true))
                }
            }
            if id == "screen-live-keystrip-keyboard" {
                vc.controlsController.toggleKeyStrip()
                vc.controlsController.tapSpecialKey(.command)
            }
        }
        let nav = UINavigationController(rootViewController: vc)
        nav.overrideUserInterfaceStyle = theme.isDark ? .dark : .light
        return nav
    }

    private static func screenScript(for id: String) -> [ScreenHostMessage] {
        let welcome = ScreenHostMessage.welcome(version: 1, width: 1440, height: 900, codec: .hevc)
        switch id {
        case "screen-live-keystrip-keyboard": return [welcome, .caret(x: 400, y: 820, width: 2, height: 14, source: 1)]
        case "screen-zoom-region-magnifier": return [welcome, .region(x: 360, y: 225, width: 720, height: 450)]
        case "screen-error-disconnected": return [welcome, .bye(reason: .hostStopped, detail: "no-desktop")]
        case "screen-desktop-locked-and-input-blocked": return [welcome, .desktopState(.locked), .inputBlocked(true)]
        default: return [welcome]
        }
    }

    // MARK: - Shared deterministic fixtures

    private static let fixedNow = Date(timeIntervalSince1970: 1_795_000_000)

    private static let demoServer = ServerProfile(
        id: "prod", name: "Production", host: "prod.example.invalid", port: 22, username: "me")

    private static func wrapNav(_ vc: UIViewController, theme: ShinTheme = .appDark) -> UINavigationController {
        let nav = UINavigationController(rootViewController: vc)
        nav.navigationBar.prefersLargeTitles = true
        nav.overrideUserInterfaceStyle = theme.isDark ? .dark : .light
        return nav
    }

    private static func presentSheetOverBackdrop(
        theme: ShinTheme,
        makeSheet: @escaping () -> UIViewController
    ) -> UIViewController {
        let backdrop = UIViewController()
        backdrop.view.backgroundColor = theme.canvas.uiColor
        backdrop.overrideUserInterfaceStyle = theme.isDark ? .dark : .light
        return AtlasSheetHost(content: backdrop, makeSheet: makeSheet)
    }

    /// Crisp synthetic mobile UI mockup screenshot (720×450 @2×) for image preview, attachment preview, and editor.
    private static func samplePreviewImage(theme: ShinTheme = .appDark) -> UIImage {
        let size = CGSize(width: 720, height: 450)
        let format = UIGraphicsImageRendererFormat()
        format.opaque = true
        format.scale = 2
        return UIGraphicsImageRenderer(size: size, format: format).image { ctx in
            let cg = ctx.cgContext
            theme.canvas.uiColor.setFill()
            cg.fill(CGRect(origin: .zero, size: size))

            // Top chrome bar
            theme.raised.uiColor.setFill()
            cg.fill(CGRect(x: 0, y: 0, width: size.width, height: 52))
            theme.hairline.uiColor.setFill()
            cg.fill(CGRect(x: 0, y: 51, width: size.width, height: 1))

            // Sidebar pane
            theme.surfaceRaised.uiColor.setFill()
            cg.fill(CGRect(x: 0, y: 52, width: 184, height: size.height - 52))
            theme.hairline.uiColor.setFill()
            cg.fill(CGRect(x: 183, y: 52, width: 1, height: size.height - 52))

            // Traffic light dots + title
            let dotColors: [UIColor] = [theme.danger.uiColor, theme.warning.uiColor, theme.accent.uiColor]
            for (idx, color) in dotColors.enumerated() {
                color.setFill()
                cg.fillEllipse(in: CGRect(x: 18 + idx * 18, y: 20, width: 10, height: 10))
            }
            let titleAttrs: [NSAttributedString.Key: Any] = [
                .font: UIFont.systemFont(ofSize: 15, weight: .semibold),
                .foregroundColor: theme.text.uiColor,
            ]
            let subAttrs: [NSAttributedString.Key: Any] = [
                .font: UIFont.monospacedSystemFont(ofSize: 12, weight: .regular),
                .foregroundColor: theme.textSecondary.uiColor,
            ]
            let accentAttrs: [NSAttributedString.Key: Any] = [
                .font: UIFont.monospacedSystemFont(ofSize: 12, weight: .semibold),
                .foregroundColor: theme.accent.uiColor,
            ]
            ("Fieldnotes · Card Layout Spec (720×450)" as NSString).draw(at: CGPoint(x: 84, y: 17), withAttributes: titleAttrs)

            // Sidebar items
            let navItems = ["Overview", "Card.tsx", "Metrics", "Tests (25)", "Deployments"]
            for (idx, item) in navItems.enumerated() {
                let y = 72 + idx * 36
                if idx == 1 {
                    theme.accent.uiColor.withAlphaComponent(0.18).setFill()
                    UIBezierPath(roundedRect: CGRect(x: 12, y: y - 4, width: 160, height: 28), cornerRadius: ShinRadius.control).fill()
                }
                (item as NSString).draw(at: CGPoint(x: 24, y: y + 2), withAttributes: idx == 1 ? accentAttrs : subAttrs)
            }

            // 3 Bento KPI cards
            let cards: [(String, String, UIColor)] = [
                ("Tests Passed", "25 / 25", theme.accent.uiColor),
                ("P95 Latency", "14.2 ms", theme.info.uiColor),
                ("Bundle Delta", "-3.4 KB", theme.warning.uiColor),
            ]
            for (idx, card) in cards.enumerated() {
                let x = 204 + idx * 168
                let rect = CGRect(x: x, y: 72, width: 156, height: 84)
                theme.raised.uiColor.setFill()
                UIBezierPath(roundedRect: rect, cornerRadius: ShinRadius.card).fill()
                theme.hairline.uiColor.setStroke()
                let border = UIBezierPath(roundedRect: rect, cornerRadius: ShinRadius.card)
                border.lineWidth = 1
                border.stroke()
                (card.0 as NSString).draw(at: CGPoint(x: x + 14, y: 86), withAttributes: subAttrs)
                let valAttrs: [NSAttributedString.Key: Any] = [
                    .font: UIFont.systemFont(ofSize: 22, weight: .bold),
                    .foregroundColor: card.2,
                ]
                (card.1 as NSString).draw(at: CGPoint(x: x + 14, y: 112), withAttributes: valAttrs)
            }

            // Lower code diff preview card
            let codeRect = CGRect(x: 204, y: 174, width: 492, height: 252)
            theme.raised.uiColor.setFill()
            UIBezierPath(roundedRect: codeRect, cornerRadius: ShinRadius.card).fill()
            theme.hairline.uiColor.setStroke()
            UIBezierPath(roundedRect: codeRect, cornerRadius: ShinRadius.card).stroke()
            let codeLines = [
                "diff --git a/src/Card.tsx b/src/Card.tsx",
                "@@ -12,6 +12,8 @@ export function Card({ title, body }) {",
                "-  padding: 8px 12px;",
                "+  padding: 12px 16px;",
                "+  border-radius: 14px;",
                "   display: flex; gap: 10px;",
                "   // Verified on iPhone 16 Pro & iPad Air",
                "   ✓ 25 unit & snapshot checks passed (0.84s)",
            ]
            for (idx, line) in codeLines.enumerated() {
                let y = 192 + idx * 27
                if line.hasPrefix("+") {
                    theme.accent.uiColor.withAlphaComponent(0.14).setFill()
                    cg.fill(CGRect(x: 214, y: y - 3, width: 472, height: 22))
                } else if line.hasPrefix("-") {
                    theme.danger.uiColor.withAlphaComponent(0.14).setFill()
                    cg.fill(CGRect(x: 214, y: y - 3, width: 472, height: 22))
                }
                (line as NSString).draw(at: CGPoint(x: 222, y: y), withAttributes: line.hasPrefix("+") ? accentAttrs : subAttrs)
            }
        }
    }

    private static let richCleanupSource = """
    dev@production:~/fieldnotes$ swift test --filter SyncPipelineTests --par
    allel
    ┌──────────────────────────────────────────────────────────┐
    │ Sync Pipeline · Full Verification Suite (iOS 26 / Swift) │
    └──────────────────────────────────────────────────────────┘
    [1/4] Building target ShinMarkdown (arm64-apple-ios-simulator)...
    [2/4] Running SyncPipelineTests.testOfflineQueueReplaysInOrder:
          → replayed 128 queued mutations from https://sync.example.internal
    /v2/batches?cursor=eyJ0cyI6MTc5NTAwMDAwMH0%3D
    [3/4] 检查 CJK 断行与长路径包裹：
          /home/me/fieldnotes/native-ios/Packages/FilesUI/Sources/FilesU
    I/Preview/Markdown/MermaidFullscreenViewController.swift:142
    [4/4] Summary:
          ✓ 42 passed, 0 failed, 0 skipped (1.84s)
          • Artifacts: build/ui-review/iter-20261225/round-01/host/
          • Commit:    4b260569 (feat/ui-atlas-rich-fixtures-tier-a)
          • Status:    READY_FOR_IMPECCABLE_REVIEW
    dev@production:~/fieldnotes$
    """

    private static let richCleanupReflowed = """
    swift test --filter SyncPipelineTests --parallel
    Sync Pipeline · Full Verification Suite (iOS 26 / Swift)
    [1/4] Building target ShinMarkdown (arm64-apple-ios-simulator)...
    [2/4] Running SyncPipelineTests.testOfflineQueueReplaysInOrder:
      → replayed 128 queued mutations from https://sync.example.internal/v2/batches?cursor=eyJ0cyI6MTc5NTAwMDAwMH0%3D
    [3/4] 检查 CJK 断行与长路径包裹：
      /home/me/fieldnotes/native-ios/Packages/FilesUI/Sources/FilesUI/Preview/Markdown/MermaidFullscreenViewController.swift:142
    [4/4] Summary:
      ✓ 42 passed, 0 failed, 0 skipped (1.84s)
      • Artifacts: build/ui-review/iter-20261225/round-01/host/
      • Commit: 4b260569 (feat/ui-atlas-rich-fixtures-tier-a)
      • Status: READY_FOR_IMPECCABLE_REVIEW
    """

    private static func newSessionVC(theme: ShinTheme) -> NewSessionViewController {
        let probe = NewSessionProbe(
            supportedKinds: [.herdr, .rex, .tmux],
            herdrSpaces: [],
            tmuxSessions: ["work", "gateway"])
        let model = NewSessionModel(probe: probe, operationId: "atlas-new-session")
        model.folder = "/home/me/fieldnotes"
        return NewSessionViewController(
            theme: theme, model: model, creator: AtlasDemoSessionCreator(), computerName: "Production")
    }

    private static func demoKeyBarModel() -> KeyBarSettingsModel {
        let snapshot = KeyBarSettingsSnapshot(
            activeRawNames: KeyBarSettingsSnapshot.defaults.activeRawNames,
            customActions: [sampleCustomAction()])
        return KeyBarSettingsModel(snapshot: snapshot)
    }

    private static func sampleCustomAction() -> TerminalCustomAction {
        TerminalCustomAction(id: "atlas-test", label: "npm test", kind: .text, text: "npm test", appendEnter: true)
    }

    private static func fileBrowserVC(theme: ShinTheme, rich: Bool = false) -> FileBrowserViewController {
        let backend = AtlasDemoFileBackend(richListing: rich, previewTheme: theme)
        let model = FileBrowserModel(backend: backend, startPath: "/home/me/fieldnotes")
        let vc = FileBrowserViewController(model: model, theme: theme, previewBackend: backend)
        Task { @MainActor in await model.load("/home/me/fieldnotes") }
        return vc
    }

    private static func fileBrowserRenameVC(theme: ShinTheme) -> FileBrowserRenameViewController {
        let backend = AtlasDemoFileBackend()
        let model = FileBrowserModel(backend: backend, startPath: "/home/me/fieldnotes")
        let target = RemoteEntry(name: "Card.tsx", path: "/home/me/fieldnotes/src/Card.tsx",
                                 kind: .file, size: 2418, modified: fixedNow)
        model.requestRename(target)
        return FileBrowserRenameViewController(model: model, theme: theme)
    }

    private static func fileBrowserCreateVC(theme: ShinTheme) -> FileBrowserCreateViewController {
        let backend = AtlasDemoFileBackend()
        let model = FileBrowserModel(backend: backend, startPath: "/home/me/fieldnotes")
        model.requestCreation(of: .file)
        return FileBrowserCreateViewController(model: model, theme: theme, kind: .file)
    }

    private static func directoryPickerVC(theme: ShinTheme) -> DirectoryPickerViewController {
        let backend = AtlasDemoFileBackend()
        let server = DirectoryPickerServer(
            id: "prod",
            list: { path, hidden in try await backend.list(path, includeHidden: hidden) },
            realPath: { path in path == "~" ? "/home/me" : path })
        let model = DirectoryPickerModel(server: server, options: DirectoryPickerOptions(theme: theme))
        return DirectoryPickerViewController(
            model: model, theme: theme, startPath: "/home/me/fieldnotes", onFinish: { _ in })
    }

    private static func filePreviewVC(theme: ShinTheme, editor: Bool) -> UIViewController {
        let backend = AtlasDemoFileBackend()
        let model = FilePreviewModel(backend: backend, directory: "/home/me/fieldnotes/src")
        let entry = RemoteEntry(
            name: "Card.tsx", path: "/home/me/fieldnotes/src/Card.tsx",
            kind: .file, size: 420, modified: fixedNow)
        let vc: UIViewController = editor
            ? FilePreviewEditorViewController(model: model, theme: theme)
            : FilePreviewViewController(model: model, theme: theme)
        Task { @MainActor in await model.open(entry) }
        return vc
    }

    private static func settingsRootVC(theme: ShinTheme) -> SettingsRootViewController {
        let root = SettingsRootViewController(
            theme: theme,
            model: demoAppearanceModel(),
            appVersion: "1.3.0",
            appBuild: "243",
            terminal: demoTerminalAppearanceModel(),
            terminalFonts: TerminalFontProvider(fontDirectory: nil))
        root.language = demoLanguageModel()
        root.homeLayout = demoHomeLayoutModel()
        root.backgroundKeepAlive = demoKeepAliveModel()
        root.terminalFrameRate = demoFrameRateModel()
        root.onCustomizeKeyBar = { _ in }
        root.onNotifications = { _ in }
        root.onSecurity = { _ in }
        root.onDeviceKeys = { _ in }
        root.onVoice = { _ in }
        root.onHelp = { _ in }
        return root
    }

    private static func demoAppearanceModel() -> AppearanceSettingsModel {
        AppearanceSettingsModel(store: AtlasDemoSettingsStore())
    }

    private static func demoLanguageModel() -> LanguageSettingsModel {
        LanguageSettingsModel(store: AtlasDemoSettingsStore(), systemLanguage: { ShinL10n.currentLanguage })
    }

    private static func demoHomeLayoutModel() -> HomeLayoutSettingsModel {
        HomeLayoutSettingsModel(store: AtlasDemoSettingsStore())
    }

    private static func demoTerminalAppearanceModel() -> TerminalAppearanceSettingsModel {
        TerminalAppearanceSettingsModel(store: AtlasDemoSettingsStore())
    }

    private static func demoFrameRateModel() -> TerminalFrameRateSettingsModel {
        TerminalFrameRateSettingsModel(store: AtlasDemoSettingsStore())
    }

    private static func demoKeepAliveModel() -> BackgroundKeepAliveSettingsModel {
        BackgroundKeepAliveSettingsModel(store: AtlasDemoSettingsStore())
    }

    private static func demoNotificationPreviewModel() -> NotificationPreviewSettingsModel {
        NotificationPreviewSettingsModel(store: AtlasDemoSettingsStore())
    }

    private static func demoNotificationSettingsModel() -> NotificationSettingsModel {
        NotificationSettingsModel(
            hosts: [
                NotificationHostInput(id: "prod", name: "Production"),
                NotificationHostInput(id: "staging", name: "Staging"),
            ],
            freeTier: false,
            hasPro: true,
            requiresInvitation: false,
            configured: true,
            hasCredentials: true,
            initialStatuses: ["prod": .ready, "staging": .notSetUp],
            actions: NotificationSettingsActions())
    }

    private static func demoVoiceSettingsModel() -> VoiceSettingsModel {
        VoiceSettingsModel(
            settingsStore: AtlasDemoVoiceStore(),
            secretStore: AtlasDemoVoiceSecretStore(),
            allowAdvanced: { true })
    }

    private static func demoSecurityModel() -> SecuritySettingsModel {
        SecuritySettingsModel(store: AtlasDemoBiometricStore(), confirm: { true })
    }

    private static func hookHostVC(theme: ShinTheme) -> HookHostViewController {
        let status = HookStatus(.ready, running: 18, latest: 18, setupSupported: true)
        let model = HookSetupModel(
            prerequisite: false, initialStatus: status,
            check: { status }, install: { _ in status })
        let summary = TargetBoundSecuritySummary()
        let gen = summary.beginLoad(for: "prod")
        summary.completeLoad(generation: gen, for: "prod",
                             summary: HostSecuritySummary(title: "Device key", status: "Active (Face ID)"))
        return HookHostViewController(
            theme: theme, model: model, summary: summary, hostName: "Production",
            onNotifications: {}, onSecureLogin: {})
    }

    private static func pairedDevicesVC(theme: ShinTheme) -> PairedDevicesViewController {
        let json: [String: ShinModels.JSONValue] = [
            "pairings": .array([
                .object([
                    "profile": .string("iphone-current"),
                    "lane": .string("production"),
                    "private": .bool(true),
                    "thisPhone": .bool(true),
                    "created": .string("2026-12-10T09:00:00Z"),
                ]),
                .object([
                    "profile": .string("ipad-work"),
                    "lane": .string("production"),
                    "private": .bool(true),
                    "thisPhone": .bool(false),
                    "created": .string("2026-12-12T15:30:00Z"),
                    "last": .object(["code": .string("accepted"), "at": .string("2026-12-20T18:00:00Z")]),
                ]),
            ]),
        ]
        let report = HostPairingsReport.parse(json, hostId: "prod", ownProfile: "iphone-current",
                                              afterNewPairing: false)
        let model = report.flatMap {
            HostPairingsSheetModel(report: $0, hostName: "Production", now: fixedNow, onRetire: { _ in nil })
        }
        return PairedDevicesViewController(theme: theme, model: model, onClose: {})
    }

    private static func serverInfoVC(theme: ShinTheme) -> ServerInfoViewController {
        let snapshot = HardwareStatusSnapshot(
            hostname: "prod.example.invalid",
            osInfo: "Ubuntu 24.04.1 LTS (arm64)",
            uptime: "14d 6h 42m",
            workingDirectory: "/home/me/fieldnotes",
            loadAverage: "0.42, 0.38, 0.31",
            memoryUsage: "6.4 GB / 16.0 GB",
            diskUsage: "48.2 GB / 256 GB (19%)",
            checkedAt: fixedNow)
        let model = ServerInfoModel(
            target: ServerInfoTarget(id: "prod", name: "Production", address: "me@prod.example.invalid:22",
                                     keyKind: .hardware),
            collector: AtlasDemoStatusCollector(snapshot: snapshot),
            initialStatus: .online(snapshot))
        return ServerInfoViewController(theme: theme, model: model, copyText: { _ in })
    }

    private static func demoLicences() -> [LicenceEntry] {
        [
            LicenceEntry(name: "libghostty-vt", version: "1.1.0", text: "MIT License\n\nPermission is hereby granted, free of charge, to any person obtaining a copy of this software."),
            LicenceEntry(name: "libssh2", version: "1.11.1", text: "BSD 3-Clause License\n\nRedistribution and use in source and binary forms, with or without modification, are permitted."),
            LicenceEntry(name: "OpenSSL", version: "3.4.0", text: "Apache License 2.0\n\nLicensed under the Apache License, Version 2.0."),
        ]
    }

    private static func demoStoredKeys() -> [StoredSshKey] {
        [
            StoredSshKey(id: "se-p256:atlas-key", name: "iPhone Secure Enclave",
                         createdAt: fixedNow, comment: "shinphony-iphone"),
        ]
    }

    private static func demoDeviceKey() -> DeviceKeyDetail {
        DeviceKeyDetail(
            id: "se-p256:atlas-key",
            name: "iPhone Secure Enclave",
            typeLabel: "ECDSA P-256 (Secure Enclave)",
            fingerprint: "SHA256:q3Zk7mX0aT1nWc8pRvLd2eUo5HyJb9sNfGtAi4KxVQE",
            publicKeyLine: "ecdsa-sha2-nistp256 AAAAE2VjZHNhLXNoYTItbmlzdHAyNTYAAAAIbmlzdHAyNTY= shinphony-iphone",
            installedOn: ["Production", "Staging"],
            isFaceIdProtected: true,
            alwaysAsk: false,
            privateKeyAvailable: true,
            comment: "shinphony-iphone",
            importedDateText: "Dec 10, 2026")
    }
}

// MARK: - Scripted Remote screen host (DEBUG only)

/// Answers the first client write (the `Hello`) with `script`, then calls `onScriptDone` on the main actor.
private final class AtlasScreenTransport: ScreenByteTransport, @unchecked Sendable {
    private let lock = NSLock()
    private let script: [ScreenHostMessage]
    private var onReceive: (@Sendable (Data) -> Void)?
    private var answered = false
    var onScriptDone: (@MainActor () -> Void)?

    init(script: [ScreenHostMessage]) { self.script = script }

    func start(onReceive: @escaping @Sendable (Data) -> Void, onClose: @escaping @Sendable (String?) -> Void) {
        lock.withLock { self.onReceive = onReceive }
    }

    func send(_ data: Data) {
        let receive: (@Sendable (Data) -> Void)? = lock.withLock {
            guard !answered else { return nil }
            answered = true
            return onReceive
        }
        guard let receive else { return }
        let script = script
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) { [weak self] in
            for message in script { receive(message.encoded()) }
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) {
                MainActor.assumeIsolated { self?.onScriptDone?() }
            }
        }
    }

    func close() { lock.withLock { onReceive = nil } }
}

// MARK: - #884 Host Monitor / #913 Herdr helpers fixtures

extension DebugAtlasScenes {
    private static let atlasGiB: UInt64 = 1 << 30
    private static let atlasMiB: UInt64 = 1 << 20
    private static let atlasBaseUptime: Double = 1_233_720 // 14 days, 6 hours, 42 minutes.

    /// A collector that answers at once with the seeded reading, 3 s of host clock apart per tick, so the poller
    /// the sheet starts on appear keeps the live Bento cards, network rates and Top Processes (HN-1).
    private final class AtlasSeededCollector: HostMonitorCollecting {
        private var tick: UInt64 = 0

        func collectSample(for target: ServerInfoTarget, allowAuthorization: Bool) async throws -> HostMonitorRawSample {
            let n = tick
            tick += 1
            return DebugAtlasScenes.atlasRawSample(tick: n)
        }
    }

    /// Returns at once for the short first-delta wait, then never fires, so the sheet settles after two ticks.
    private struct AtlasSettlingClock: HostMonitorClock {
        func sleep(seconds: Double) async throws {
            guard seconds >= 60 else { return }
            try await Task.sleep(nanoseconds: 3_600 * 1_000_000_000)
        }
    }

    private static func atlasProcesses() -> [HostMonitorProcess] {
        let gib = atlasGiB, mib = atlasMiB
        func process(_ pid: Int, _ name: String, cpu: Double, rss: UInt64) -> HostMonitorProcess {
            HostMonitorProcess(pid: pid, user: "dev", command: name, cpuPercent: cpu, residentBytes: rss)
        }
        return [
            process(102, "claude", cpu: 142.0, rss: UInt64(1.8 * Double(gib))),
            process(101, "vitest", cpu: 64.5, rss: 612 * mib),
            process(103, "postgres", cpu: 3.2, rss: 6 * gib),
            process(104, "sshd", cpu: 0.1, rss: 12 * mib)
        ]
    }

    private static func atlasDisks() -> [HostMonitorDisk] {
        let gib = atlasGiB
        return [
            HostMonitorDisk(mount: "/", totalBytes: 480 * gib, usedBytes: 342 * gib, availableBytes: 138 * gib),
            HostMonitorDisk(mount: "/data", totalBytes: 2_000 * gib, usedBytes: 600 * gib, availableBytes: 1_400 * gib)
        ]
    }

    /// The deterministic probe answer for tick `n`: CPU 38 %, 12.4 MB/s down and 1.8 MB/s up over 3 s.
    fileprivate static func atlasRawSample(tick n: UInt64) -> HostMonitorRawSample {
        let gib = atlasGiB
        let seconds = 3.0 * Double(n)
        let uptime = atlasBaseUptime + seconds
        let monotonic = 1_000.0 + seconds
        let load = HostMonitorLoad(one: 1.42, five: 1.18, fifteen: 0.94)
        let memory = HostMonitorMemory(totalBytes: 32 * gib, usedBytes: 22 * gib, swapTotalBytes: 0, swapUsedBytes: 0)
        let elapsedSeconds = n * 3
        let rxBytes: UInt64 = 80_000_000_000 + elapsedSeconds * 12_400_000
        let txBytes: UInt64 = 9_000_000_000 + elapsedSeconds * 1_800_000
        let interfaces = [HostMonitorInterfaceCounters(name: "eth0", rxBytes: rxBytes, txBytes: txBytes)]
        return HostMonitorRawSample(
            platform: .linux, hostname: "production", platformDescription: "Linux 6.8 arm64", cores: 8,
            uptimeSeconds: uptime, monotonicSeconds: monotonic, load: load, cpu: .instantPercent(38),
            memory: memory, interfaces: interfaces, disks: atlasDisks(), processes: atlasProcesses(), receivedAt: monotonic)
    }

    /// Settings ▸ Host Monitor with a live reading: Bento cards, a 12-sample CPU sparkline and Top Processes.
    static func hostMonitorVC(theme: ShinTheme) -> UIViewController {
        let target = ServerInfoTarget(id: "atlas-prod", name: "Production", address: "me@prod.example.invalid")
        let poller = HostMonitorPoller(
            target: target, collector: AtlasSeededCollector(), clock: AtlasSettlingClock(),
            timing: HostMonitorTiming(firstDeltaDelay: 0, interval: 3_600, tickTimeout: 3_600, idlePauseTicks: 200))
        let controller = HostMonitorViewController(theme: theme, poller: poller, liveModel: nil, copyText: { _ in })
        let gib = atlasGiB
        func snapshot(cpu: Double) -> HostMonitorSnapshot {
            let load = HostMonitorLoad(one: 1.42, five: 1.18, fifteen: 0.94)
            let memory = HostMonitorMemory(totalBytes: 32 * gib, usedBytes: 22 * gib, swapTotalBytes: 0, swapUsedBytes: 0)
            let network = HostMonitorNetwork(interfaceName: "eth0", rxBytesPerSecond: 12_400_000, txBytesPerSecond: 1_800_000)
            return HostMonitorSnapshot(
                platform: .linux, hostname: "production", platformDescription: "Linux 6.8 arm64", cores: 8,
                uptimeSeconds: atlasBaseUptime, load: load, cpuPercent: cpu, memory: memory, network: network,
                disks: atlasDisks(), processes: atlasProcesses())
        }
        controller.loadViewIfNeeded()
        let cpu: [Double] = [22, 31, 27, 44, 58, 41, 36, 52, 63, 47, 39, 38]
        for value in cpu { controller.apply(snapshot: snapshot(cpu: value), recordSample: true) }
        return controller
    }

    /// #898: the lazy-history overlay on a 200-line page with more to load and live output waiting.
    static func hcHistoryVC(theme: ShinTheme) -> UIViewController {
        let rows = (1...200).map { index -> String in
            index % 25 == 0 ? "$ swift test --filter Suite\(index / 25)" : "Test Case 'Suite.test\(index)' passed (0.01 seconds)"
        }
        let controller = HcHistoryViewController(
            theme: theme,
            glassEnvironment: ShinGlassEnvironment(glassAvailable: false, reduceTransparency: false, increaseContrast: false))
        controller.apply(HcHistoryState(
            text: rows.joined(separator: "\n"), requestedLines: 200, lineCount: 200, hasMore: true, newOutput: true))
        return controller
    }

    /// The Herdr helpers Peek sheet: a blocked and two working helpers, an unread done one and finished ones.
    static func herdrHelpersVC(theme: ShinTheme) -> UIViewController {
        let nowMs = 1_766_000_000_000
        let root = "t2sh"
        func helper(
            _ address: String, title: String, agent: String?, activity: String? = nil, parent: String = root,
            createdAgo: Int, statusAgo: Int? = nil, message: String? = nil, directory: String? = nil,
            state: String? = nil, finishedAgo: Int? = nil, exitCode: Int? = nil, turn: Int? = nil, seenTurn: Int? = nil
        ) -> RemoteSessionTarget {
            RemoteSessionTarget(
                manager: .hc, name: address, directory: directory, agent: agent, activity: activity,
                hcCoreId: "core1", hcCreatedMs: nowMs - createdAgo, hcPid: 4242, hcParent: parent, hcMessage: message,
                hcState: state ?? "live", hcStatusMs: statusAgo.map { nowMs - $0 },
                hcFinishedMs: finishedAgo.map { nowMs - $0 }, hcExitCode: exitCode, hcTurn: turn, hcSeenTurn: seenTurn,
                hcName: title, displayName: title)
        }
        let blocked = helper(
            "devbox/t76", title: "card-a-contracts", agent: "claude", activity: "blocked", createdAgo: 900_000,
            statusAgo: 30_000, message: "trust this folder", directory: "/var/tmp/research/offline")
        let working = helper(
            "t36k", title: "topbar-pill", agent: "pi", activity: "working", createdAgo: 600_000, statusAgo: 5_000,
            directory: "~/repos/app-topbar", turn: 0)
        let working2 = helper(
            "t37a", title: "carbon-plan", agent: "codex", activity: "working", createdAgo: 500_000, statusAgo: 2_000,
            directory: "~/repos/carbon")
        let done = helper(
            "devbox/t6x", title: "track-testing", agent: "claude", activity: "done", createdAgo: 800_000,
            statusAgo: 60_000, message: "Card SW-1 complete: 14 tests pass", directory: "~/labs/web", turn: 2, seenTurn: 1)
        let finished = helper(
            "t3aa", title: "seed-fixtures", agent: nil, createdAgo: 1_200_000, directory: "~/repos/seed",
            state: "finished", finishedAgo: 240_000, exitCode: 0)
        let terminals = [working, blocked, working2, done, finished]
        let subtree = HerdrHelperSubtree.build(rootAddress: root, terminals: terminals, nowMs: nowMs)
        let list = HcListResult(entries: terminals.map { target in
            let status: HcStatusDetail?
            switch target.name {
            case blocked.name:
                status = HcStatusDetail(app: "claude", state: "blocked", kind: "permission", msg: "trust this folder",
                                        title: nil, progress: nil)
            case working.name:
                status = HcStatusDetail(app: "pi", state: "working", kind: nil, msg: nil, title: "Running swift test",
                                        progress: nil)
            case done.name:
                status = HcStatusDetail(app: "claude", state: "done", kind: nil, msg: done.hcMessage, title: nil,
                                        progress: nil)
            default:
                status = nil
            }
            return HcListEntry(target: target, status: status, template: nil)
        }, hiddenFinished: 18, machines: [
            HcMachineView(name: "devbox", host: "devbox", id: "3fb8a0c0", state: "connected", version: "0.1.16")
        ])
        var reads = HerdrReadCache()
        reads.put(blocked.name, HcReadResult(text: """
            Do you trust the files in this folder?

            /var/tmp/research/offline

            > 1. Yes, proceed
              2. No, exit
            """, complete: false, how: "screen", why: "working"))
        reads.put(working.name, HcReadResult(
            text: (["$ swift test"] + (1...12).map { "Test Case 'TopBarTests.test\($0)' passed (0.0\($0 % 10) seconds)" })
                .joined(separator: "\n"), complete: false, how: "stitched", why: nil))
        let controller = HerdrHelpersViewController(
            theme: theme, rootAddress: root, initialSelection: blocked.name,
            glassEnvironment: ShinGlassEnvironment(glassAvailable: false, reduceTransparency: false, increaseContrast: false))
        controller.announce = { _ in }
        controller.setPollStatus("Live · 2s")
        controller.apply(subtree: subtree, list: list, reads: reads)
        return controller
    }

    /// The first terminal page under `root`, so the helpers sheet is configured by the production presenter.
    static func firstTerminalPage(in root: UIViewController) -> TerminalPageViewController? {
        if let page = root as? TerminalPageViewController { return page }
        for child in root.children {
            if let page = firstTerminalPage(in: child) { return page }
        }
        return nil
    }
}

// MARK: - In-memory Atlas fixtures (DEBUG only)

@MainActor
private final class AtlasSheetHost: UIViewController {
    private let content: UIViewController
    private let makeSheet: () -> UIViewController
    private let presentSheet: @MainActor (UIViewController, UIViewController) -> Void
    private var didPresent = false

    /// `present` receives this host and the sheet; the default presents the sheet as it configured itself.
    init(
        content: UIViewController,
        makeSheet: @escaping () -> UIViewController,
        present: @escaping @MainActor (UIViewController, UIViewController) -> Void = { $0.present($1, animated: false) }
    ) {
        self.content = content
        self.makeSheet = makeSheet
        self.presentSheet = present
        super.init(nibName: nil, bundle: nil)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    override func viewDidLoad() {
        super.viewDidLoad()
        addChild(content)
        content.view.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(content.view)
        NSLayoutConstraint.activate([
            content.view.topAnchor.constraint(equalTo: view.topAnchor),
            content.view.bottomAnchor.constraint(equalTo: view.bottomAnchor),
            content.view.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            content.view.trailingAnchor.constraint(equalTo: view.trailingAnchor),
        ])
        content.didMove(toParent: self)
    }

    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        guard !didPresent else { return }
        didPresent = true
        presentSheet(self, makeSheet())
    }
}

private struct AtlasDemoSessionCreator: NewSessionCreating {
    func create(_ request: NewSessionRequest) async throws -> String { "atlas-session-1" }
}

private struct AtlasDemoFileBackend: FileBrowserBackend, FilePreviewBackend {
    private let now = Date(timeIntervalSince1970: 1_795_000_000)
    let richListing: Bool
    let previewTheme: ShinTheme
    let customFiles: [String: Data]

    init(richListing: Bool = false, previewTheme: ShinTheme = .appDark, customFiles: [String: Data] = [:]) {
        self.richListing = richListing
        self.previewTheme = previewTheme
        self.customFiles = customFiles
    }

    func list(_ path: String, includeHidden: Bool) async throws -> DirectoryListing {
        if richListing {
            return DirectoryListing(path: path, entries: [
                RemoteEntry(name: "src", path: "\(path)/src", kind: .directory, modified: now, permissions: 0o755),
                RemoteEntry(name: "docs", path: "\(path)/docs", kind: .directory, modified: now, permissions: 0o755),
                RemoteEntry(name: "tests", path: "\(path)/tests", kind: .directory, modified: now, permissions: 0o755),
                RemoteEntry(name: ".env", path: "\(path)/.env", kind: .file, size: 428, modified: now, permissions: 0o600),
                RemoteEntry(name: "ARCHITECTURE_RICH_PREVIEW.md", path: "\(path)/ARCHITECTURE_RICH_PREVIEW.md", kind: .file, size: 8420, modified: now, permissions: 0o644),
                RemoteEntry(name: "Card.tsx", path: "\(path)/Card.tsx", kind: .file, size: 2418, modified: now, permissions: 0o644),
                RemoteEntry(name: "SyncPipelineCoordinator.swift", path: "\(path)/SyncPipelineCoordinator.swift", kind: .file, size: 6140, modified: now, permissions: 0o644),
                RemoteEntry(name: "dashboard-mockup-2x.png", path: "\(path)/dashboard-mockup-2x.png", kind: .file, size: 184_320, modified: now, permissions: 0o644),
                RemoteEntry(name: "release-notes-v1.3.4.pdf", path: "\(path)/release-notes-v1.3.4.pdf", kind: .file, size: 942_080, modified: now, permissions: 0o644),
                RemoteEntry(name: "screen-walkthrough-capture.mp4", path: "\(path)/screen-walkthrough-capture.mp4", kind: .file, size: 12_480_000, modified: now, permissions: 0o644),
                RemoteEntry(name: "artifacts-round-01-bundle.zip", path: "\(path)/artifacts-round-01-bundle.zip", kind: .file, size: 4_194_304, modified: now, permissions: 0o644),
                RemoteEntry(name: "current-release-link", path: "\(path)/current-release-link", kind: .symlink, size: 32, modified: now, permissions: 0o777),
                RemoteEntry(name: "very_long_deterministic_integration_snapshot_report_for_wrapping_verification_20261225.json",
                            path: "\(path)/very_long_deterministic_integration_snapshot_report_for_wrapping_verification_20261225.json",
                            kind: .file, size: 15_230, modified: now, permissions: 0o644),
            ])
        }
        return DirectoryListing(path: path, entries: [
            RemoteEntry(name: "src", path: "\(path)/src", kind: .directory, modified: now, permissions: 0o755),
            RemoteEntry(name: "tests", path: "\(path)/tests", kind: .directory, modified: now, permissions: 0o755),
            RemoteEntry(name: "Card.tsx", path: "\(path)/Card.tsx", kind: .file, size: 2418, modified: now, permissions: 0o644),
            RemoteEntry(name: "package.json", path: "\(path)/package.json", kind: .file, size: 912, modified: now, permissions: 0o644),
            RemoteEntry(name: "README.md", path: "\(path)/README.md", kind: .file, size: 3180, modified: now, permissions: 0o644),
        ])
    }

    func rename(_ entry: RemoteEntry, to newName: String) async throws {}
    func delete(_ entry: RemoteEntry) async throws {}
    func upload(local: URL, toDirectory: String, progress: @escaping @Sendable (Int64) -> Void) async throws {}
    func download(remotePath: String, toLocal: URL, progress: @escaping @Sendable (Int64) -> Void) async throws -> URL { toLocal }
    func createFile(named name: String, inDirectory directory: String) async throws -> RemoteEntry {
        RemoteEntry(name: name, path: "\(directory)/\(name)", kind: .file, size: 0, modified: now)
    }
    func createDirectory(named name: String, inDirectory directory: String) async throws -> RemoteEntry {
        RemoteEntry(name: name, path: "\(directory)/\(name)", kind: .directory, modified: now)
    }

    func credential() async throws -> String? { nil }
    func readBytes(path: String, secret: String?) async throws -> Data {
        if let hit = customFiles[path] { return hit }
        let code = """
        import React from "react";

        export function Card({ title, body }: { title: string; body: string }) {
          return (
            <article className="card card--notes">
              <header className="card__header">
                <h3>{title}</h3>
              </header>
              <p>{body}</p>
            </article>
          );
        }
        """
        return Data(code.utf8)
    }
    func writeText(path: String, content: String, secret: String?) async throws {}
    func createFile(path: String, secret: String?) async throws {}
}

// MARK: - Table A & Table B Rich Fixture Builders (DEBUG only)

extension DebugAtlasScenes {
    enum AtlasPreviewVariant {
        case markdownRich
        case mermaidError
        case image
        case pdfPlaceholder
        case notFound
        case codeLineHighlight
    }

    enum AtlasGitVariant {
        case diffRich
        case history
        case clean
    }

    static let richMarkdownDocument = """
    # Sync Pipeline & Architecture Spec
    ## Release Verification Overview
    ### Native UIKit + Metal Rendering
    #### Tier A HostRender Contract
    ##### Determinism & Theme Parity
    ###### Build Metadata (v1.3.4)

    Fieldnotes syncs **offline edits**, *staged attachments*, ~~retired edge gestures~~, and inline `hc send` envelopes via [the sync spec](https://docs.shinphony.example/sync). 支持中文排版与混排折行验证。

    | Surface | Render Engine | Dark & Light | AX3 |
    | :--- | :---: | :---: | ---: |
    | Markdown + Mermaid | CoreText + CG | Verified | 100% |
    | Git Workspace | UIKit Diff | Verified | 100% |
    | Host Key Warning | ServerUI | Verified | 100% |

    - [x] Verify GFM table alignment and horizontal scroll
    - [x] Render all five GitHub-style callout tones cleanly
    - [ ] Ship PR 2 SwiftUI ImageRenderer extension catalog

    > [!NOTE]
    > Tier A Mac Catalyst HostRender runs in seconds with zero simulator boots.

    > [!TIP]
    > Tap any Mermaid diagram to open the pinch-to-zoom fullscreen viewer.

    > [!IMPORTANT]
    > Keep all demo fixtures inside `#if DEBUG` so Release archives contain zero debug symbols.

    > [!WARNING]
    > A changed host key fingerprint blocks connection until verified out-of-band.

    > [!CAUTION]
    > Never force-push over shared integration branches without passing all review gates.

    ```mermaid
    flowchart TD
        Phone["iPhone App · 移动端"] --> Relay["Push Relay"]
        Relay --> Check{"25 Tests Pass?"}
        Check -->|Yes| Ship["Ship Release"]
        Check -->|No| Fix["Fix & Re-verify"]
    ```

    ```mermaid
    graph LR
        Draft["Draft PR"] --> HostRender["Tier A HostRender"]
        HostRender --> Review["Impeccable Review"]
        Review --> Merge["Merge Main"]
    ```

    ```swift
    struct SyncBatch: Sendable {
        let cursor: String
        let entries: [String]
    }
    ```
    """

    static let malformedMermaidDocument = """
    # Mermaid Fallback Verification

    When a diagram uses an unsupported type or invalid syntax, the viewer falls back gracefully to a readable source card with no blank box.

    ```mermaid
    flowchart TD
        A[Start] ---> %%% broken syntax (((
        B -->
    ```
    """

    static let complexMermaidSource = """
    flowchart TD
        subgraph Client["移动端 · iOS App"]
            Tap["用户点击 · Tap"] --> Parse["解析链路 · Parse"]
        end
        subgraph Hub["协同主机 · Hub"]
            Parse --> Stat{"检查完成？"}
            Stat -->|是 · File| Preview["原生预览 · Preview"]
            Stat -->|是 · Dir| Browser["文件浏览 · Browser"]
            Stat -->|否 · Missing| NotFound["错误提示 · Not Found"]
        end
    """

    static let highlightedSwiftCode = """
    import Foundation
    import ShinModels

    public actor SyncPipelineCoordinator {
        private var pending: [String] = []
        private var generation: Int = 0

        public init() {}

        public func enqueue(_ item: String) {
            pending.append(item)
        }

        public func flushBatch(limit: Int = 32) async throws -> [String] {
            generation += 1
            let slice = Array(pending.prefix(limit))
            pending.removeFirst(slice.count)
            return slice
        }

        public func count() -> Int { pending.count }
    }
    """

    private static func filePreviewVariantVC(theme: ShinTheme, variant: AtlasPreviewVariant) -> UIViewController {
        let dir = "/home/me/fieldnotes/docs"
        let imgData = samplePreviewImage(theme: theme).pngData() ?? Data()
        let files: [String: Data] = [
            "\(dir)/architecture-rich.md": Data(richMarkdownDocument.utf8),
            "\(dir)/mermaid-broken.md": Data(malformedMermaidDocument.utf8),
            "\(dir)/dashboard-mockup.png": imgData,
            "\(dir)/release-notes.pdf": Data("%PDF-1.7\n".utf8),
            "\(dir)/SyncPipelineCoordinator.swift": Data(highlightedSwiftCode.utf8),
        ]
        let backend = AtlasDemoFileBackend(richListing: true, previewTheme: theme, customFiles: files)
        let model = FilePreviewModel(backend: backend, directory: dir, serverID: "prod")
        let vc = FilePreviewViewController(model: model, theme: theme)
        switch variant {
        case .markdownRich:
            let entry = RemoteEntry(name: "architecture-rich.md", path: "\(dir)/architecture-rich.md",
                                    kind: .file, size: UInt64(richMarkdownDocument.utf8.count), modified: fixedNow)
            Task { @MainActor in await model.open(entry) }
        case .mermaidError:
            let entry = RemoteEntry(name: "mermaid-broken.md", path: "\(dir)/mermaid-broken.md",
                                    kind: .file, size: UInt64(malformedMermaidDocument.utf8.count), modified: fixedNow)
            Task { @MainActor in await model.open(entry) }
        case .image:
            let entry = RemoteEntry(name: "dashboard-mockup.png", path: "\(dir)/dashboard-mockup.png",
                                    kind: .file, size: UInt64(imgData.count), modified: fixedNow)
            Task { @MainActor in await model.open(entry) }
        case .pdfPlaceholder:
            let entry = RemoteEntry(name: "release-notes.pdf", path: "\(dir)/release-notes.pdf",
                                    kind: .file, size: 942_080, modified: fixedNow)
            Task { @MainActor in await model.open(entry) }
        case .notFound:
            model.showNotFound(path: "/home/me/fieldnotes/src/MissingModule.swift")
        case .codeLineHighlight:
            let entry = RemoteEntry(name: "SyncPipelineCoordinator.swift", path: "\(dir)/SyncPipelineCoordinator.swift",
                                    kind: .file, size: UInt64(highlightedSwiftCode.utf8.count), modified: fixedNow)
            let target = FilePreviewLineTarget(start: 14, end: 18)
            Task { @MainActor in await model.open(entry, lineTarget: target) }
        }
        return vc
    }

    private static func mermaidFullscreenScene(theme: ShinTheme) -> UIViewController {
        let dir = "/home/me/fieldnotes/docs"
        let md = "```mermaid\n\(complexMermaidSource)\n```\n"
        let path = "\(dir)/mermaid-full.md"
        let backend = AtlasDemoFileBackend(previewTheme: theme, customFiles: [path: Data(md.utf8)])
        let model = FilePreviewModel(backend: backend, directory: dir, serverID: "prod")
        let entry = RemoteEntry(name: "mermaid-full.md", path: path, kind: .file, size: UInt64(md.utf8.count), modified: fixedNow)
        let preview = FilePreviewViewController(model: model, theme: theme)
        return AtlasMermaidFullscreenHost(preview: preview, model: model, entry: entry, theme: theme)
    }

    private static func gitWorkspaceVariantVC(theme: ShinTheme, variant: AtlasGitVariant) -> UIViewController {
        let service = AtlasDemoGitService(clean: variant == .clean)
        let model = GitWorkspaceModel(service: service, root: "/home/me/fieldnotes", remote: service)
        let vc = GitWorkspaceViewController(model: model, theme: theme)
        Task { @MainActor in
            await model.loadWorkspace()
            switch variant {
            case .diffRich:
                if let first = model.changes.first {
                    await model.selectChange(first, presentDetail: false)
                }
            case .history:
                model.setMode(.history)
                if let firstCommit = model.history.first {
                    await model.selectCommit(firstCommit, presentDetail: false)
                }
            case .clean:
                break
            }
            vc.view.setNeedsLayout()
        }
        return vc
    }

    private static func atlasTerminalPage(
        theme: ShinTheme,
        session: OpenSession? = nil,
        header: TerminalPageHeader? = nil
    ) -> TerminalPageViewController? {
        let scale = UIScreen.main.scale > 0 ? UIScreen.main.scale : 3
        let fonts = (try? FontSet.bundled(.jetBrainsMono, pixelSize: 13 * scale))
            ?? (try? FontSet.systemMonospace(pixelSize: 13 * scale))
        let termPalette: TerminalTheme = .builtIn(theme.isDark ? .shinphonyDark : .lightModern)
        guard let fonts,
              let renderer = try? TerminalRenderer(fonts: fonts, theme: termPalette),
              let terminal = try? Terminal(cols: 80, rows: 24, cellWidth: fonts.metrics.cellWidth,
                                           cellHeight: fonts.metrics.cellHeight, scrollbackLines: 2000),
              let page = try? TerminalPageViewController(
                theme: theme, terminal: terminal, renderer: renderer,
                session: session ?? OpenSession(id: "cl-search", serverID: "prod", title: "cl · add search to notes",
                                                target: RemoteSessionTarget(manager: .hc, name: "t1"), status: .connected),
                header: header ?? TerminalPageHeader(title: "cl · add search to notes", space: "fieldnotes", computer: "Production"),
                traits: TerminalSourceTraits(manager: .hc),
                tools: PlaceholderToolProvider(tools: [.files, .git]))
        else { return nil }
        page.terminalView.feed(Data("dev@production:~/fieldnotes$ swift test\r\n✓ 42 tests passed (1.42s)\r\n".utf8))
        return page
    }

    private static func switcherCardScene(theme: ShinTheme, singleSession: Bool, isWide: Bool) -> UIViewController {
        let coordinator = OpenSession(
            id: "cl-search", serverID: "prod", title: "cl · add search to notes",
            target: RemoteSessionTarget(manager: .hc, name: "t1"), status: .connected)
        let page = atlasTerminalPage(theme: theme, session: coordinator) ?? UIViewController()
        let tree = HerdrTreeStore()
        let rows = HcProvider.parseListJSON("""
        {"terminals":[
            {"address":"t1","name":"cl · add search to notes","status":"working"},
            {"address":"t2","name":"review","parent":"t1","status":"blocked"},
            {"address":"t3","name":"test-runner","parent":"t1","status":"working"}
        ]}
        """)
        if let target = coordinator.target {
            tree.record(rows: rows, for: target, serverID: "prod", source: .discoveryRead, startedEpoch: tree.beginEpoch())
        }
        let sessions: [OpenSession] = singleSession ? [coordinator] : [
            coordinator,
            OpenSession(id: "work", serverID: "prod", title: "work",
                        target: RemoteSessionTarget(manager: .tmux, name: "work"), status: .connected),
            OpenSession(id: "review", serverID: "prod", title: "review · PR #1024",
                        target: RemoteSessionTarget(manager: .hc, name: "t2", hcParent: "t1"), status: .connected),
            OpenSession(id: "api-logs", serverID: "staging", title: "api-logs (offline)",
                        target: RemoteSessionTarget(manager: .tmux, name: "api-logs"), status: .disconnected),
            OpenSession(id: "deploy-check", serverID: "lab", title: "deploy-check", status: .connected),
        ]
        var latch = SessionWorkingSetLatch()
        let projection = QuickSwitcherRailProjection.build(
            openSessions: sessions,
            currentID: coordinator.id,
            previousID: singleSession ? nil : "work",
            treeStore: tree,
            latch: &latch,
            needsYouIDs: singleSession ? [] : ["review"])
        let snapImg = samplePreviewImage(theme: theme)
        let previews: [String: QuickSwitcherRailPreview] = singleSession ? [:] : [
            "work": QuickSwitcherRailPreview(image: snapImg, capturedAt: fixedNow.addingTimeInterval(-90), isOffline: false),
            "review": QuickSwitcherRailPreview(image: snapImg, capturedAt: fixedNow.addingTimeInterval(-180), isOffline: false),
            "api-logs": QuickSwitcherRailPreview(image: snapImg, capturedAt: fixedNow.addingTimeInterval(-600), isOffline: true),
        ]
        let overlay = QuickSwitcherRailOverlayController(
            theme: theme,
            glassEnvironment: ShinGlassEnvironment(glassAvailable: false, reduceTransparency: false, increaseContrast: false))
        overlay.configuration = QuickSwitcherRailConfiguration(
            topExclusion: 96, bottomExclusion: 92, isPad: isWide, isTerminalVisible: true)
        overlay.update(projection: projection, previews: previews, now: fixedNow)
        return AtlasSwitcherHost(content: page, overlay: overlay)
    }

    private static func hcInspectSheetVC(theme: ShinTheme) -> UIViewController {
        let message = """
        <hc from="t7 reviewer" reach="hc send t7 --reply-to t2q1">
        UI Atlas 覆盖检查已完成 ✅

        发现 3 项高价值改进：
        1. `files-preview-markdown-rich` 补齐 GFM 表格、5 种 Callout 与双 Mermaid 图表；
        2. `server-host-key-changed` 覆盖 `.replaces` 高危告警样式；
        3. 所有场景同时在 Dark/Light 与 Default/AX3 下通过 Tier A HostRender 验收。
        </hc>
        """
        return HcMessageInspectSheet(text: message, theme: theme) ?? UIViewController()
    }

    private static func herdrOrientationVC(theme: ShinTheme) -> UIViewController {
        let leaf = RemoteSessionTarget(
            manager: .hc, name: "t9", directory: "/home/me/fieldnotes", agent: "claude",
            hcCoreId: "core1", hcParent: "t4", hcState: "live",
            displayName: "ui-atlas-worker")
        let rows = HcProvider.parseListJSON("""
        {"terminals":[
            {"address":"t1","name":"root-orchestrator","status":"working"},
            {"address":"t4","name":"release-manager","parent":"t1","status":"working"},
            {"address":"t9","name":"ui-atlas-worker","parent":"t4","status":"working"},
            {"address":"t10","name":"carbon-review","parent":"t4","status":"blocked"},
            {"address":"t11","name":"widget-catalog","parent":"t4","status":"working"},
            {"address":"t12","name":"l10n-audit","parent":"t4","status":"done"}
        ]}
        """)
        let tree = HerdrTreeStore()
        tree.record(rows: rows, for: leaf, serverID: "prod", source: .discoveryRead, startedEpoch: tree.beginEpoch())
        let context = HerdrOrientationContext(
            target: leaf,
            serverID: "prod",
            treeStore: tree,
            labels: ["hc.brief": "Rendering Tier A HostRender fixtures for FilesUI, GitUI, ServerUI, and NotifyUI"])
        return HerdrOrientationPopoverController(context: context, theme: theme)
    }

    private static func connectionDetailsVC(theme: ShinTheme) -> UIViewController {
        let summary = ConnectionDetailsSummary(
            title: "Production",
            rows: [
                .init(title: "Host", value: "prod.example.invalid", monospaced: true),
                .init(title: "Port", value: "22", monospaced: true),
                .init(title: "User", value: "me", monospaced: true),
                .init(title: "Authentication", value: "Device Key · Secure Enclave (ECDSA P-256)", monospaced: false),
                .init(title: "Jump Chain", value: "bastion.example.internal → prod.example.invalid", monospaced: true),
                .init(title: "Transport", value: "Direct SSH (me@prod.example.invalid)", monospaced: false),
                .init(title: "Workspace", value: "/home/me/fieldnotes", monospaced: true),
                .init(title: "Session", value: "hc:t1 · fieldnotes", monospaced: true),
            ])
        return ConnectionDetailsViewController(theme: theme, summary: summary, onOpenHook: {}, onClose: {})
    }

    private static func herdrHistoryVC(theme: ShinTheme) -> UIViewController {
        let selection = HomeHistorySelection(
            serverID: "prod",
            address: "t8k2",
            title: "cl · verify release pipeline",
            directory: "~/repos/fieldnotes",
            space: "fieldnotes",
            exitCode: 0)
        let transcript = """
        $ swift test --filter ReleaseGateTests
        Building for debugging...
        [1/1] Linking ReleaseGateTests
        Test Suite 'ReleaseGateTests' started at 2026-12-25 14:22:10.012
        Test Case '-[ReleaseGateTests testZeroDebugSymbolsInRelease]' passed (0.042 seconds).
        Test Case '-[ReleaseGateTests testEmbeddedExtensionsSigned]' passed (0.018 seconds).
        Test Case '-[ReleaseGateTests testL10nCatalogParity]' passed (0.115 seconds).
        Test Suite 'ReleaseGateTests' passed at 2026-12-25 14:22:10.189.
             Executed 3 tests, with 0 failures (0 unexpected) in 0.175 seconds.
        """
        return HerdrHistoryViewController(
            theme: theme,
            selection: selection,
            computerName: "Production",
            loadOutput: { transcript },
            onNewSession: {},
            onClose: {})
    }

    private static func toolHostBannerVC(theme: ShinTheme) -> UIViewController {
        let host = AppM5ToolHostViewController(theme: theme)
        host.loadViewIfNeeded()
        host.label.isHidden = true
        host.showBanner("Showing Production (hub) — this terminal runs on devbox (peer)")
        let browser = fileBrowserVC(theme: theme, rich: true)
        host.addChild(browser)
        browser.view.translatesAutoresizingMaskIntoConstraints = false
        host.view.addSubview(browser.view)
        NSLayoutConstraint.activate([
            browser.view.topAnchor.constraint(equalTo: host.banner.bottomAnchor, constant: ShinSpacing.xs),
            browser.view.leadingAnchor.constraint(equalTo: host.view.leadingAnchor),
            browser.view.trailingAnchor.constraint(equalTo: host.view.trailingAnchor),
            browser.view.bottomAnchor.constraint(equalTo: host.view.bottomAnchor),
        ])
        browser.didMove(toParent: host)
        host.view.bringSubviewToFront(host.banner)
        return host
    }

    private static func terminalLeafLineageVC(theme: ShinTheme) -> UIViewController {
        let leafSession = OpenSession(
            id: "leaf-worker", serverID: "prod", title: "ui-atlas-worker",
            target: RemoteSessionTarget(manager: .hc, name: "t9-leaf", hcParent: "t4-mid"),
            status: .connected)
        let header = TerminalPageHeader(title: "ui-atlas-worker", space: "fieldnotes", computer: "Production")
        guard let page = atlasTerminalPage(theme: theme, session: leafSession, header: header) else {
            return UIViewController()
        }
        page.setHelpers(.parentBreadcrumb(parentTitle: "release-mgr", parentAddress: "t4-mid", blockedSiblings: 1))
        page.topBar.setLineage(HerdrLineage(parentTitle: "release-mgr", rootTitle: "root-coord", hostTitle: "Production"))
        return page
    }

    private static func voicePreviewRewrittenVC(theme: ShinTheme) -> VoicePreviewSheetViewController {
        var settings = VoiceSettings()
        settings.postEnabled = true
        settings.postBaseUrl = "https://api.example.internal/v1"
        settings.postModel = "gpt-5-mini"
        settings.postKey = "demo-key"
        let style = VoiceSettings.builtInStyles.count > 1 ? VoiceSettings.builtInStyles[1] : VoiceSettings.builtInStyles[0]
        return VoicePreviewSheetViewController(
            theme: theme,
            result: VoiceResult(
                original: "uh hey can you please uh update the file preview tests to include like markdown tables and mermaid errors and also check dark and light mode",
                text: "Update FilePreviewRenderTests to cover:\n- GFM tables and malformed Mermaid fallback\n- Dark and Light themes at Default and AX3 sizes",
                style: style,
                settings: settings,
                note: "Polished with \(style.name) · 3 filler phrases removed"),
            service: AtlasDemoVoiceService(),
            target: "Production · fieldnotes",
            glassEnvironment: ShinGlassEnvironment(glassAvailable: false, reduceTransparency: false, increaseContrast: false),
            onInsert: { _, _ in nil })
    }

    private static func terminalAttachStatesVC(theme: ShinTheme) -> UIViewController {
        guard let page = atlasTerminalPage(theme: theme) else { return UIViewController() }
        page.onComposerAttach = {}
        page.showComposer()
        page.composerView.setText("Review the three staged screenshots and fix the clipping in Card.tsx")
        let thumb = samplePreviewImage(theme: theme).pngData()
        page.stageComposerAttachment(id: "att-ready", displayName: "card-padding.png", thumbnailData: thumb)
        page.completeComposerAttachment(id: "att-ready", remoteReference: "sftp://fieldnotes/card-padding.png")
        page.stageComposerAttachment(id: "att-failed", displayName: "trace-capture.mov", thumbnailData: thumb)
        page.failComposerUploadingAttachments(message: "SFTP timeout")
        page.stageComposerAttachment(id: "att-uploading", displayName: "mermaid-zoom.png", thumbnailData: thumb)
        page.updateComposerAttachmentProgress(id: "att-uploading", progress: 0.62)
        return page
    }

    private static func herdrHelpersHcScrolledVC(theme: ShinTheme) -> UIViewController {
        let nowMs = 1_766_000_000_000
        let root = "t2q1"
        let hcMsg = "<hc from=\"t2q1 sms\" reach=\"hc send t2q1\">Tier A HostRender parity check ready — please review 18 new PNG fixtures.</hc>"
        let helper = RemoteSessionTarget(
            manager: .hc, name: "devbox/t92", directory: "~/repos/fieldnotes", agent: "claude",
            activity: "blocked", hcCoreId: "core1", hcCreatedMs: nowMs - 420_000, hcPid: 8821,
            hcParent: root, hcMessage: hcMsg, hcState: "live", hcStatusMs: nowMs - 15_000,
            hcName: "atlas-rich-fixtures", displayName: "atlas-rich-fixtures")
        let subtree = HerdrHelperSubtree.build(rootAddress: root, terminals: [helper], nowMs: nowMs)
        let list = HcListResult(
            entries: [
                HcListEntry(
                    target: helper,
                    status: HcStatusDetail(app: "claude", state: "blocked", kind: "question",
                                           msg: hcMsg, title: "Awaiting Impeccable check", progress: nil),
                    template: nil),
            ],
            hiddenFinished: 4,
            machines: [HcMachineView(name: "devbox", host: "devbox", id: "3fb8a0c0", state: "connected", version: "0.1.16")])
        var reads = HerdrReadCache()
        let lines = (1...80).map { "[\(String(format: "%02d", $0))/80] Rendered host fixture batch #\($0) — 0 clipping defects" }
        reads.put(helper.name, HcReadResult(text: lines.joined(separator: "\n"), complete: false, how: "stitched", why: nil))
        let controller = HerdrHelpersViewController(
            theme: theme, rootAddress: root, initialSelection: helper.name,
            glassEnvironment: ShinGlassEnvironment(glassAvailable: false, reduceTransparency: false, increaseContrast: false))
        controller.announce = { _ in }
        controller.setPollStatus("Live · 2s")
        controller.apply(subtree: subtree, list: list, reads: reads)
        controller.loadViewIfNeeded()
        controller.transcriptCard.textView.setContentOffset(.zero, animated: false)
        controller.transcriptCard.latestButton.isHidden = false
        return controller
    }

    private static func demoKeyBarPinnedFullModel() -> KeyBarSettingsModel {
        let customs = [
            TerminalCustomAction(id: "atlas-test", label: "swift test", kind: .text, text: "swift test", appendEnter: true),
            TerminalCustomAction(id: "atlas-status", label: "git status", kind: .text, text: "git status -sb", appendEnter: true),
            TerminalCustomAction(id: "atlas-lint", label: "review lint", kind: .text, text: "python3 tool/review_lint.py", appendEnter: true),
        ]
        let snapshot = KeyBarSettingsSnapshot(
            activeRawNames: KeyBarSettingsSnapshot.defaults.activeRawNames + customs.map { "custom:\($0.id)" },
            customActions: customs,
            pinnedRawNames: [
                TerminalAccessoryAction.switcher.rawValue,
                TerminalAccessoryAction.voice.rawValue,
                TerminalAccessoryAction.enter.rawValue,
            ])
        return KeyBarSettingsModel(snapshot: snapshot)
    }

    private static func nestedSessionSwitcherVC(theme: ShinTheme) -> UIViewController {
        let list: [SwitcherSession] = [
            SwitcherSession(
                id: "prod-coord", name: "fieldnotes", hostName: "Production", isConnected: true, isCurrent: true,
                agent: "claude", statusWord: "Working", timeText: "1m", focusedAt: fixedNow.addingTimeInterval(-30),
                serverID: "prod", address: "t1", disambiguator: "Production · t1"),
            SwitcherSession(
                id: "prod-leaf-1", name: "ui-atlas-worker", hostName: "Production", isConnected: true, isCurrent: false,
                agent: "claude", statusWord: "Needs you", tone: .warning, timeText: "2m", needsYou: true,
                focusedAt: fixedNow.addingTimeInterval(-120), serverID: "prod",
                parentSessionID: "prod-coord", ancestry: ["fieldnotes"], address: "t9"),
            SwitcherSession(
                id: "prod-leaf-2", name: "l10n-verifier", hostName: "Production", isConnected: true, isCurrent: false,
                agent: "codex", statusWord: "Done", tone: .success, timeText: "4m",
                focusedAt: fixedNow.addingTimeInterval(-240), serverID: "prod",
                parentSessionID: "prod-coord", ancestry: ["fieldnotes"], address: "t12"),
            SwitcherSession(
                id: "staging-dup", name: "fieldnotes", hostName: "Staging", isConnected: true, isCurrent: false,
                agent: "codex", statusWord: "Working", timeText: "5m", focusedAt: fixedNow.addingTimeInterval(-300),
                serverID: "staging", address: "t1", disambiguator: "Staging · t1"),
            SwitcherSession(
                id: "lab-deploy", name: "deploy-check", hostName: "Home Lab", isConnected: false, isCurrent: false,
                statusWord: "Offline", tone: .idle, timeText: "18m", focusedAt: fixedNow.addingTimeInterval(-1080),
                serverID: "lab"),
        ]
        return SessionSwitcherViewController(theme: theme, sessions: list, currentID: "prod-coord")
    }

    private static func homeDashboardHcStaleVC(theme: ShinTheme, compact: Bool) -> UIViewController {
        let prodServer = ServerProfile(id: "prod", name: "Production", host: "prod.example.invalid", port: 22, username: "me")
        let stagingServer = ServerProfile(id: "staging", name: "Staging", host: "staging.example.invalid", port: 22, username: "me")
        let entries: [AgentEntry] = [
            AgentEntry(
                conversation: AgentConversation(
                    id: "cl-hc", title: "cl · ui-atlas-worker", mux: "hc", group: AgentGroup(name: "fieldnotes"),
                    directory: "/home/me/fieldnotes", agent: "claude", state: .question, stateSource: .hook,
                    since: fixedNow.addingTimeInterval(-90),
                    message: "<hc from=\"t7 reviewer\" reach=\"hc send t7\">Approve Light + AX3 HostRender screenshots?</hc>"),
                hostId: "prod", hostName: "Production"),
            AgentEntry(
                conversation: AgentConversation(
                    id: "cx-fail", title: "cx · migrate-schema", mux: "hc", group: AgentGroup(name: "billing"),
                    directory: "/home/me/billing", agent: "codex", state: .failed, stateSource: .hook,
                    since: fixedNow.addingTimeInterval(-180),
                    message: "Migration 0043_audit_index failed: lock timeout after 30s"),
                hostId: "staging", hostName: "Staging"),
        ]
        let tree = ConversationTree(machines: [
            TreeMachine(server: prodServer, connected: true, stateLabel: "Connected", groups: [
                TreeGroup(id: "g-prod", label: "fieldnotes", kind: .hcSpace, conversations: [
                    TreeConversation(id: "cl-hc", title: "cl · ui-atlas-worker", agent: "claude", activity: "blocked",
                                     updatedAt: fixedNow.addingTimeInterval(-90), isOpen: true,
                                     panes: [TreePane(id: "p1", title: "zsh", directory: "/home/me/fieldnotes", active: true)]),
                ]),
            ]),
            TreeMachine(server: stagingServer, connected: false, stateLabel: "As of 3m", groups: [
                TreeGroup(id: "g-stg", label: "billing", kind: .hcSpace, conversations: [
                    TreeConversation(id: "cx-fail", title: "cx · migrate-schema", agent: "codex", activity: "failed",
                                     updatedAt: fixedNow.addingTimeInterval(-180), isOpen: false,
                                     panes: [TreePane(id: "p2", title: "zsh", directory: "/home/me/billing", active: true)]),
                ]),
            ]),
        ])
        let input = HomeListInput(
            entries: entries,
            tree: tree,
            recentCandidates: [
                RecentCandidate(id: "cl-hc", serverId: "prod", focusedAt: fixedNow.addingTimeInterval(-60),
                                needsYou: true, connected: true),
            ],
            hostNotes: [
                AgentHostNote(hostId: "staging", hostName: "Staging", state: .notSeenRecently,
                              lastSeen: fixedNow.addingTimeInterval(-180)),
            ],
            computers: [
                HomeComputerInput(id: "prod", name: "Production", stateLabel: "1 needs you · connected"),
                HomeComputerInput(id: "staging", name: "Staging", stateLabel: "as of 3m"),
            ],
            lastSeen: ["staging": fixedNow.addingTimeInterval(-180)],
            now: fixedNow,
            compact: compact,
            expandedMachines: ["prod", "staging"])
        return HomeListViewController(theme: theme, input: input)
    }
}

@MainActor
private final class AtlasSwitcherHost: UIViewController {
    private let content: UIViewController
    private let overlay: QuickSwitcherRailOverlayController
    private var didReveal = false

    init(content: UIViewController, overlay: QuickSwitcherRailOverlayController) {
        self.content = content
        self.overlay = overlay
        super.init(nibName: nil, bundle: nil)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("not used") }

    override func viewDidLoad() {
        super.viewDidLoad()
        addChild(content)
        content.view.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(content.view)
        NSLayoutConstraint.activate([
            content.view.topAnchor.constraint(equalTo: view.topAnchor),
            content.view.bottomAnchor.constraint(equalTo: view.bottomAnchor),
            content.view.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            content.view.trailingAnchor.constraint(equalTo: view.trailingAnchor),
        ])
        content.didMove(toParent: self)
        overlay.attach(to: self, host: view)
    }

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        guard !didReveal, view.bounds.width > 0, view.bounds.height > 0 else { return }
        didReveal = true
        let anchor = CGRect(x: view.bounds.width - 56, y: view.bounds.height - 92, width: 44, height: 44)
        overlay.reveal(from: anchor, animated: false)
    }
}

@MainActor
private final class AtlasMermaidFullscreenHost: UIViewController {
    private let preview: FilePreviewViewController
    private let model: FilePreviewModel
    private let entry: RemoteEntry
    private let theme: ShinTheme
    private var didTrigger = false

    init(preview: FilePreviewViewController, model: FilePreviewModel, entry: RemoteEntry, theme: ShinTheme) {
        self.preview = preview
        self.model = model
        self.entry = entry
        self.theme = theme
        super.init(nibName: nil, bundle: nil)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("not used") }

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = theme.canvas.uiColor
        addChild(preview)
        preview.view.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(preview.view)
        NSLayoutConstraint.activate([
            preview.view.topAnchor.constraint(equalTo: view.topAnchor),
            preview.view.bottomAnchor.constraint(equalTo: view.bottomAnchor),
            preview.view.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            preview.view.trailingAnchor.constraint(equalTo: view.trailingAnchor),
        ])
        preview.didMove(toParent: self)
    }

    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        guard !didTrigger else { return }
        didTrigger = true
        Task { @MainActor in
            await model.open(entry)
            preview.view.layoutIfNeeded()
            if let expand = findButton(in: preview.view, identifier: "preview.markdown.mermaid.expand") {
                expand.sendActions(for: .touchUpInside)
            }
        }
    }

    private func findButton(in root: UIView, identifier: String) -> UIButton? {
        if let button = root as? UIButton, button.accessibilityIdentifier == identifier { return button }
        for child in root.subviews {
            if let hit = findButton(in: child, identifier: identifier) { return hit }
        }
        return nil
    }
}

private struct AtlasDemoGitService: GitServicing, GitRemoteServicing {
    let clean: Bool

    func currentBranch(root: String) async throws -> String { "feat/ui-atlas-rich-fixtures" }
    func fetch(root: String) async throws -> String { "Fetched origin" }
    func pull(root: String) async throws -> String { "Already up to date." }
    func push(root: String) async throws -> String { "Everything up-to-date" }

    func status(root: String) async throws -> [GitFileChange] {
        guard !clean else { return [] }
        return [
            GitFileChange(path: "src/Card.tsx", index: " ", worktree: "M", diff: Self.multiHunkDiff),
            GitFileChange(path: "src/NewPreviewCard.swift", index: "A", worktree: " "),
            GitFileChange(path: "src/LegacyEdgeSwipe.swift", index: " ", worktree: "D"),
            GitFileChange(path: "src/QuickSwitcherCard.swift", index: "R", worktree: " "),
            GitFileChange(path: "docs/notes-draft.md", index: "?", worktree: "?"),
            GitFileChange(path: "config/release.xcconfig", index: "U", worktree: "U"),
        ]
    }

    func diff(root: String, path: String) async throws -> String {
        Self.multiHunkDiff
    }

    func history(root: String, page: Int, pageSize: Int) async throws -> [GitCommit] {
        guard page == 0 else { return [] }
        return [
            GitCommit(hash: "4b260569a1b2c3d4e5f60718293a4b5c6d7e8f90", author: "me Bot", date: "2026-12-25",
                      subject: "Harden UI Atlas coverage gate & rich Tier A fixtures",
                      decorations: "HEAD -> feat/ui-atlas-rich-fixtures", graph: "* "),
            GitCommit(hash: "91d2e3f4a5b6c7d8e9f0123456789abcdef01234", author: "Alex Chen", date: "2026-12-24",
                      subject: "Retire right-edge swipe in favor of KeyBar S1+ card",
                      decorations: "origin/main", graph: "* "),
            GitCommit(hash: "3c4d5e6f7a8b9c0d1e2f3a4b5c6d7e8f9a0b1c2d", author: "Alex Chen", date: "2026-12-23",
                      subject: "Add Mermaid fullscreen zoom viewer and GFM table support", graph: "* "),
        ]
    }

    func showCommit(root: String, hash: String) async throws -> String {
        """
        commit \(hash)
        Author: me Bot <bot@shinphony.example>
        Date:   2026-12-25

            Harden UI Atlas coverage gate & rich Tier A fixtures

         src/Card.tsx | 14 ++++++++------
         1 file changed, 8 insertions(+), 6 deletions(-)

        \(Self.multiHunkDiff)
        """
    }

    func stage(root: String, path: String) async throws {}
    func unstage(root: String, path: String) async throws {}

    private static let multiHunkDiff = """
    diff --git a/src/Card.tsx b/src/Card.tsx
    index 8f31a12..c942b88 100644
    --- a/src/Card.tsx
    +++ b/src/Card.tsx
    @@ -1,8 +1,10 @@
     import React from "react";
    +import { StatusBadge } from "./StatusBadge";

    -export function Card({ title, body }: { title: string; body: string }) {
    +export function Card({ title, body, status }: { title: string; body: string; status: string }) {
       return (
    -    <article className="card card--notes">
    +    <article className="card card--notes card--elevated">
           <header className="card__header">
             <h3>{title}</h3>
    +        <StatusBadge value={status} />
           </header>
    @@ -14,5 +16,7 @@ export function Card({ title, body }: { title: string; body: string }) {
           <footer className="card__meta">
    -        <span>Updated recently</span>
    +        <span>Verified via Tier A HostRender</span>
    +        <span>Dark &amp; Light · Default &amp; AX3</span>
           </footer>
         </article>
       );
    """
}

private struct AtlasDemoVoiceService: VoiceCloudServing {
    func transcribe(_ settings: VoiceSettings, wav: Data) async throws -> String { "" }
    func postProcess(_ settings: VoiceSettings, style: VoiceStyle, transcript: String) async throws -> VoicePostResult {
        VoicePostResult(text: transcript, timedOut: false)
    }
}

private final class AtlasDemoSettingsStore:
    AppearancePersisting,
    LanguagePersisting,
    HomeLayoutPersisting,
    TerminalAppearancePersisting,
    TerminalFrameRatePersisting,
    BackgroundKeepAliveSettingsPersisting,
    NotificationPreviewPersisting,
    @unchecked Sendable {
    func loadAppearance() async -> AppColorMode { .dark }
    func saveAppearance(_ mode: AppColorMode) async {}
    func loadSelection() async -> AppLanguageSelection { .system }
    func saveSelection(_ selection: AppLanguageSelection) async {}
    func loadHomeLayout() async -> HomeLayout { .cards }
    func saveHomeLayout(_ layout: HomeLayout) async {}
    func loadTerminalAppearance() async -> TerminalAppearance { TerminalAppearance() }
    func saveTerminalAppearance(_ appearance: TerminalAppearance) async {}
    func loadTerminalFrameRate() async -> TerminalFrameRateSetting { .auto }
    func saveTerminalFrameRate(_ setting: TerminalFrameRateSetting) async {}
    func loadBackgroundKeepAlive() async -> BackgroundKeepAliveSettings { BackgroundKeepAliveSettings() }
    func saveBackgroundKeepAlive(_ settings: BackgroundKeepAliveSettings) async {}
    func loadNotificationPreview() async -> NotificationPreviewLevel? { .full }
    func saveNotificationPreview(_ level: NotificationPreviewLevel) async {}
}

@MainActor
private final class AtlasDemoVoiceStore: VoiceSettingsStoring {
    func load() async -> VoiceSettings { VoiceSettings() }
    func save(_ settings: VoiceSettings) async throws {}
}

@MainActor
private final class AtlasDemoVoiceSecretStore: VoiceSecretStoring {
    func read() async -> [String: String] { [:] }
    func write(_ keys: [String: String]) async throws {}
}

private struct AtlasDemoBiometricStore: BiometricSettingsStore {
    func load() async -> StoredBiometricSettings { .absent }
    func save(_ values: StoredBiometricValues) async -> Bool { true }
}

private final class AtlasDemoStatusCollector: ServerStatusCollecting {
    private let snapshot: HardwareStatusSnapshot
    init(snapshot: HardwareStatusSnapshot) { self.snapshot = snapshot }
    func collectStatus(for target: ServerInfoTarget, allowAuthorization: Bool) async throws -> HardwareStatusSnapshot {
        snapshot
    }
}

private final class AtlasDemoDeviceKeyGate: DeviceKeyGate {
    func authenticate(reason: String) -> Bool { true }
    func setAlwaysAsk(_ value: Bool, forKeyID keyID: String) {}
}
#endif
