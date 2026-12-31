#if DEBUG
import ActivityKit
import AppCore
import AppShell
import FilesUI
import GitUI
import HomeUI
import Inventory
import OnboardingUI
import Sessions
import ShinDesign
import ShinFiles
import ShinGit
import ShinL10n
import ShinModels
import ShinVoice
import TerminalCore
import TerminalRenderer
import TerminalScreen
import UIKit

/// #865 Wave 0B: the deterministic App Store demo scene harness.
///
/// `tool/store_capture_130.sh` launches the app with `-ShinStoreDemoScene <id>`; this router mounts the real
/// production view controllers over 100% in-memory demo fixtures. No network, no real hosts, no personal data,
/// no Web tool. A Release archive contains none of it: `checks.d/71-release-no-spike.sh` proves 0 `DebugStoreDemo`
/// symbol or string bytes in the shipped binary.
///
/// Scenes (`-ShinStoreDemoScene <id>`):
///   iphone-home / home-tap            Home (Needs You, Continue working, Pinned, Computers)
///   ipad-home                         iPad sidebar + Home dashboard
///   iphone-sessions                   session tree / switcher (Pinned, fieldnotes, tmux work, Rex)
///   iphone-terminal / iphone-capsule  native Metal terminal (fieldnotes, 25 tests)
///   onboard-terminal / terminal-burst / duo-closed
///   iphone-rail / duo-closed-rail      native terminal + open Quick Switcher Rail
///   iphone-markdown                   native architecture.md preview with Mermaid
///   ipad-markdown / duo-open-markdown  sidebar + native document preview
///   iphone-attach / composer-attach   Composer with a staged local screenshot chip
///   iphone-voice / voice-motion       native Voice preview sheet over the terminal
///   ipad-terminal / duo-open          iPad / Duo split: sidebar + Metal terminal
///   ipad-voice                        iPad split + Voice preview sheet
///   ipad-git                          iPad split + Git workspace diff
///   iphone-pairing / onboard-pair-sheet / onboard-pair-step1     Pair a Computer Step 1 sheet
///   onboard-confirm / onboard-pair-review                        Confirm computer
///   onboard-pair-code / onboard-sas-code                         Confirm on your computer (SAS code)
///   onboard-connected / onboard-connected-sheet                  You're connected sheet
///   onboard-empty-home                Empty Home hero (Pair a Computer)
///   live-activity-lock                Live Activity Lock Screen fixture (requests a real TaskActivity)
///   film-terminal                     Timed film: streamed `npm test`, then the Needs-You capsule
///   film-home                         Timed film: Home scroll, then the session switcher
///   film-voice                        Timed film: the Voice preview sheet over the terminal
///   film-git-attach                   Timed film: the Composer prompt, then the Git workspace
@MainActor
enum DebugStoreDemoScenes {
    static let argument = "-ShinStoreDemoScene"

    /// The scene id passed after `-ShinStoreDemoScene`, or nil when the app is launched normally.
    static func sceneID(from arguments: [String] = ProcessInfo.processInfo.arguments) -> String? {
        guard let index = arguments.firstIndex(of: argument) else { return nil }
        let next = arguments.index(after: index)
        guard next < arguments.endIndex else { return nil }
        let id = arguments[next]
        return id.isEmpty || id.hasPrefix("-") ? nil : id
    }

    /// The root controller for a scene id, or nil for an unknown id (the app then starts normally).
    static func makeRoot(for id: String, windowScene: UIWindowScene?) -> UIViewController? {
        let theme = ShinTheme.appDark
        let root: UIViewController?
        switch id {
        case "iphone-home", "home-tap":
            root = homeList(theme: theme)
        case "ipad-home":
            root = splitShell(theme: theme, content: nil)
        case "iphone-sessions":
            root = sessions(theme: theme)
        case "iphone-terminal", "terminal-burst":
            root = terminalScene(theme: theme, split: false, capsule: false)
        case "iphone-capsule", "onboard-terminal":
            root = terminalScene(theme: theme, split: false, capsule: true)
        case "duo-closed":
            root = terminalScene(theme: theme, split: false, capsule: false)
        case "ipad-terminal":
            root = terminalScene(theme: theme, split: true, capsule: true)
        case "duo-open":
            root = terminalScene(theme: theme, split: true, capsule: false)
        case "iphone-rail", "duo-closed-rail":
            root = terminalScene(theme: theme, split: false, capsule: false, rail: true)
        case "iphone-markdown":
            root = markdownScene(theme: theme, split: false)
        case "ipad-markdown", "duo-open-markdown":
            root = markdownScene(theme: theme, split: true)
        case "iphone-attach", "composer-attach":
            root = attachScene(theme: theme)
        case "iphone-voice", "voice-motion":
            root = voiceScene(theme: theme, split: false)
        case "ipad-voice":
            root = voiceScene(theme: theme, split: true)
        case "ipad-git":
            root = gitScene(theme: theme)
        case "iphone-pairing", "onboard-pair-sheet", "onboard-pair-step1":
            root = pairingScene(theme: theme)
        case "onboard-confirm", "onboard-pair-review":
            root = pairingConfirmScene(theme: theme, scrollToCode: false)
        case "onboard-pair-code", "onboard-sas-code":
            root = pairingConfirmScene(theme: theme, scrollToCode: true)
        case "onboard-connected", "onboard-connected-sheet":
            root = connectedSheetScene(theme: theme)
        case "onboard-empty-home":
            root = emptyHomeScene(theme: theme)
        case "live-activity-lock":
            root = liveActivityLockScene(theme: theme)
        case "film-terminal":
            root = filmTerminalScene(theme: theme)
        case "film-home":
            root = filmHomeScene(theme: theme)
        case "film-voice":
            root = filmVoiceScene(theme: theme)
        case "film-git-attach":
            root = filmGitAttachScene(theme: theme)
        default:
            root = nil
        }
        if let root {
            root.view.accessibilityIdentifier = "store-demo-\(id)"
        }
        return root
    }

    // MARK: - Fixtures (public capture controller's fictional world)

    /// A fixed clock, so every relative time and as-of label is deterministic across captures.
    private static let now = Date(timeIntervalSince1970: 1_795_000_000)

    private static func server(_ id: String, _ name: String, _ host: String, _ user: String) -> ServerProfile {
        ServerProfile(id: id, name: name, host: host, port: 22, username: user)
    }

    private static let production = server("prod", "Production", "prod.example.invalid", "me")
    private static let staging = server("staging", "Staging", "staging.example.invalid", "me")
    private static let devbox = server("lab", "Home Lab", "lab.local", "alice")

    private static func needsYouEntry(_ id: String, _ title: String, agent: String, hostId: String,
                                      hostName: String, group: String = "fieldnotes",
                                      directory: String = "/home/me/fieldnotes",
                                      ago: TimeInterval = 120, message: String) -> AgentEntry {
        AgentEntry(
            conversation: AgentConversation(
                id: id, title: title, mux: "hc", group: AgentGroup(name: group),
                directory: directory, agent: agent, state: .question, stateSource: .hook,
                since: now.addingTimeInterval(-ago), message: message),
            hostId: hostId, hostName: hostName)
    }

    private static func conversation(_ id: String, _ title: String, agent: String? = nil,
                                     activity: String = "working", open: Bool = false,
                                     directory: String = "/home/me/fieldnotes",
                                     ago: TimeInterval = 60) -> TreeConversation {
        TreeConversation(
            id: id, title: title, agent: agent, activity: activity, updatedAt: now.addingTimeInterval(-ago),
            isOpen: open,
            panes: [TreePane(id: "\(id)-pane", title: "zsh", directory: directory, active: true)])
    }

    private static func tree() -> ConversationTree {
        // #883: 6 varied open Continue Working sessions across Production, Staging, and Home Lab (filling iPad's
        // 3×2 grid while iPhone naturally caps to top 4), 3 authoritative Pinned sessions, and 2 unclaimed Working
        // sessions so `ipad/02-needs-you.png` displays all 4 dashboard sections cleanly above the fold.
        let pinned = TreeGroup(id: "g-pinned", label: "Pinned", kind: .pinned, conversations: [
            conversation("cl-search", "add search to notes", agent: "claude", open: true, ago: 30),
            conversation("work", "work", open: true, ago: 90),
        ], pinned: true)
        let fieldnotes = TreeGroup(id: "g-hc", label: "fieldnotes", kind: .hcSpace, conversations: [
            conversation("cl-tidy", "tidy error messages", agent: "claude", open: true, ago: 60),
            conversation("cx-rate", "rate-limit uploads", agent: "codex", activity: "done", open: true, ago: 360),
        ])
        let gateway = TreeGroup(id: "g-gateway", label: "gateway", kind: .tmuxSession, conversations: [
            conversation("api-logs", "api-logs", activity: "working", open: true,
                         directory: "/home/me/gateway", ago: 240),
        ])
        let workGroup = TreeGroup(id: "g-tmux", label: "work", kind: .tmuxSession, conversations: [
            conversation("work-tmux", "work", ago: 90),
        ])
        let prod = TreeMachine(server: production, connected: true, stateLabel: "Connected",
                               groups: [pinned, fieldnotes, gateway, workGroup])
        let stagingMachine = TreeMachine(server: staging, connected: true, stateLabel: "Connected", groups: [
            TreeGroup(id: "g-staging", label: "fieldnotes", kind: .hcSpace, conversations: [
                conversation("cx-migrate", "run schema migration", agent: "codex", ago: 180),
                conversation("cx-bench", "benchmark fts query", agent: "codex", activity: "working",
                             open: true, ago: 120),
                conversation("cl-index", "index search corpus", agent: "claude", activity: "working",
                             ago: 150),
            ]),
        ])
        let lab = TreeMachine(server: devbox, connected: true, stateLabel: "Idle", groups: [
            TreeGroup(id: "g-lab-pin", label: "Pinned", kind: .pinned, conversations: [
                conversation("deploy-check-lab", "deploy-check", activity: "done", open: true,
                             directory: "/home/alice/infra", ago: 600),
            ], pinned: true),
        ])
        return ConversationTree(machines: [prod, stagingMachine, lab])
    }

    private static func homeInput(compact: Bool) -> HomeListInput {
        var entries: [AgentEntry] = [
            needsYouEntry("cl-tidy", "tidy error messages", agent: "claude", hostId: "prod",
                          hostName: "Production", ago: 60, message: "Keep the old error codes as aliases?"),
            needsYouEntry("cx-migrate", "run schema migration", agent: "codex", hostId: "staging",
                          hostName: "Staging", ago: 120, message: "Apply 0042_notes_fts.sql on staging?"),
        ]
        if !compact {
            // 3rd Needs You fills Row 1 (3×1) on iPad while keeping iPhone's 2-card strip clean without "1 more".
            entries.append(needsYouEntry("cl-webhook", "rotate webhook secret", agent: "claude", hostId: "prod",
                                         hostName: "Production", group: "billing",
                                         directory: "/home/me/billing", ago: 180,
                                         message: "Reload worker pool with the new secret?"))
        }
        var input = HomeListInput(
            entries: entries,
            tree: tree(),
            recentCandidates: [
                RecentCandidate(id: "cl-search", serverId: "prod", focusedAt: now.addingTimeInterval(-30),
                                needsYou: false, connected: true),
                RecentCandidate(id: "cl-tidy", serverId: "prod", focusedAt: now.addingTimeInterval(-60),
                                needsYou: false, connected: true),
                RecentCandidate(id: "work", serverId: "prod", focusedAt: now.addingTimeInterval(-90),
                                needsYou: false, connected: true),
                RecentCandidate(id: "cx-bench", serverId: "staging", focusedAt: now.addingTimeInterval(-120),
                                needsYou: false, connected: true),
                RecentCandidate(id: "api-logs", serverId: "prod", focusedAt: now.addingTimeInterval(-240),
                                needsYou: false, connected: true),
                RecentCandidate(id: "cx-rate", serverId: "prod", focusedAt: now.addingTimeInterval(-360),
                                needsYou: false, connected: true),
                RecentCandidate(id: "deploy-check-lab", serverId: "lab", focusedAt: now.addingTimeInterval(-600),
                                needsYou: false, connected: true),
            ],
            computers: [
                HomeComputerInput(id: "prod", name: "Production", stateLabel: "2 needs you · 4 working"),
                HomeComputerInput(id: "staging", name: "Staging", stateLabel: "1 needs you · 2 working"),
                HomeComputerInput(id: "lab", name: "Home Lab", stateLabel: "1 pinned · idle"),
            ],
            now: now, compact: compact, expandedMachines: ["prod", "staging", "lab"])
        input.layout = .cards
        // #811: Continue Working draws a real 720×450 terminal card only when the card's snapshot has a time; set
        // both the canonical `tab:<id>` key and the bare session id so every card resolves on iPhone and iPad.
        for candidate in input.recentCandidates {
            let canonical = HomeSnapshotKey.resolve(serverID: candidate.serverId, targetIdentity: nil,
                                                    sessionID: candidate.id)
            input.snapshotTimes[canonical] = candidate.focusedAt
            input.snapshotTimes[candidate.id] = candidate.focusedAt
        }
        return input
    }

    /// One transcript line per element: the terminal scene joins them all, `film-terminal` streams the tail.
    private static let transcriptLines: [String] = [
        "\u{1b}[1;32mdev@production\u{1b}[0m:\u{1b}[1;34m~/fieldnotes\u{1b}[0m$ git pull --rebase",
        "From github.com:fieldnotes/fieldnotes",
        "   b2c1f0a..9ad4e12  main       -> origin/main",
        "Successfully rebased and updated refs/heads/main.",
        "",
        " src/routes/notes.ts     | 42 +++++++++++----",
        " src/components/Card.tsx | 18 +++++++--",
        " 2 files changed, 47(+), 13(-)",
        "",
        "\u{1b}[1;32mdev@production\u{1b}[0m:\u{1b}[1;34m~/fieldnotes\u{1b}[0m$ npm test",
        "",
        " > fieldnotes@0.4.0 test",
        " > vitest run",
        "",
        " \u{1b}[32m✓\u{1b}[0m src/routes/notes.test.ts (12 tests)",
        " \u{1b}[32m✓\u{1b}[0m src/components/Card.test.ts (9 tests)",
        " \u{1b}[32m✓\u{1b}[0m src/lib/search.test.ts (4 tests)",
        "",
        " Test Files  \u{1b}[1;32m3 passed\u{1b}[0m (3)",
        "      Tests  \u{1b}[1;32m25 passed\u{1b}[0m (25)",
        "   Duration  1.12s",
        "",
        "\u{1b}[1;32mdev@production\u{1b}[0m:\u{1b}[1;34m~/fieldnotes\u{1b}[0m$ ",
    ]

    /// The whole transcript; the demo terminal feeds it in one go.
    private static let transcript = transcriptLines.joined(separator: "\r\n")

    /// Index of the `npm test` prompt: `film-terminal` feeds everything before it at once, then streams the tail.
    private static let npmTestStart = 9

    // MARK: - Scene builders

    /// D4 (#882): Settings gear + Add share one trailing Liquid Glass pill matching `AppCoordinator.installBarItems()`.
    private static func homeBarItemGroups() -> [UIBarButtonItemGroup] {
        let settings = UIBarButtonItem(image: UIImage(systemName: "gearshape"), primaryAction: UIAction { _ in })
        settings.accessibilityLabel = "Settings"
        let add = UIBarButtonItem(image: UIImage(systemName: "plus"), primaryAction: UIAction { _ in })
        add.accessibilityLabel = "Add"
        return [ShellBarItems.group([settings, add], priority: .high)]
    }

    private static func makeHomeList(theme: ShinTheme, compact: Bool) -> (nav: UINavigationController,
                                                                        home: HomeListViewController) {
        let home = HomeListViewController(theme: theme)
        home.title = "Home"
        home.snapshots = StoreDemoSnapshotProvider.makeDefault()
        home.barItemGroups = homeBarItemGroups()
        home.apply(homeInput(compact: compact))
        let nav = UINavigationController(rootViewController: home)
        nav.navigationBar.prefersLargeTitles = true
        nav.overrideUserInterfaceStyle = .dark
        return (nav, home)
    }

    private static func homeList(theme: ShinTheme) -> UIViewController {
        makeHomeList(theme: theme, compact: true).nav
    }

    private static func splitShell(theme: ShinTheme, content: UIViewController?,
                                   drawsOwnTopBar: Bool = true) -> UIViewController {
        let provider = StoreDemoSnapshotProvider.makeDefault()
        let home = HomeListViewController(theme: theme)
        home.title = "Home"
        home.snapshots = provider
        home.barItemGroups = homeBarItemGroups()
        home.apply(homeInput(compact: false))
        let dashboard = HomeListViewController(theme: theme, presentation: .dashboard)
        dashboard.title = "Home"
        dashboard.snapshots = provider
        dashboard.barItemGroups = homeBarItemGroups()
        dashboard.apply(homeInput(compact: false))
        HomeListViewController.linkSearch(sidebar: home, dashboard: dashboard)
        let shell = ShellRootViewController(theme: theme, container: .splitView, list: home, placeholder: dashboard)
        if let content { shell.showPage(content, drawsOwnTopBar: drawsOwnTopBar, animated: false) }
        return shell
    }

    private static func sessions(theme: ShinTheme) -> UIViewController {
        let list: [SwitcherSession] = [
            SwitcherSession(id: "cl-search", name: "add search to notes", hostName: "Production",
                            agent: "claude", statusWord: "Needs you", needsYou: true,
                            focusedAt: now.addingTimeInterval(-30)),
            SwitcherSession(id: "work", name: "work", hostName: "Production", agent: nil, statusWord: "In a tab",
                            focusedAt: now.addingTimeInterval(-90)),
            SwitcherSession(id: "deploy-check", name: "deploy-check", hostName: "Home Lab", statusWord: "Working",
                            focusedAt: now.addingTimeInterval(-120)),
            SwitcherSession(id: "cl-tidy", name: "tidy error messages", hostName: "Production",
                            isCurrent: true, agent: "claude", statusWord: "Working",
                            focusedAt: now.addingTimeInterval(-60)),
            SwitcherSession(id: "cx-rate", name: "rate-limit uploads", hostName: "Production",
                            agent: "codex", statusWord: "Done", focusedAt: now.addingTimeInterval(-360)),
            SwitcherSession(id: "cx-migrate", name: "run schema migration", hostName: "Staging",
                            agent: "codex", statusWord: "Working", focusedAt: now.addingTimeInterval(-180)),
        ]
        return SessionSwitcherViewController(theme: theme, sessions: list, currentID: "cl-tidy")
    }

    private static func installDemoKeyBarChrome(
        on page: TerminalPageViewController,
        theme: ShinTheme,
        switcherNeedsYouCount: Int = 0
    ) {
        let switcher = KeyBarSwitcherButton(theme: theme)
        switcher.hostCoordinateView = { [weak page] in page?.view }
        switcher.needsYouCount = switcherNeedsYouCount
        page.keyBar.setSwitcherButton(switcher)

        let voiceController = VoiceInputController(
            recorder: FakeVoiceRecorder(),
            service: StoreDemoVoiceService(),
            loadSettings: { VoiceSettings() })
        let mic = VoiceMicButton(theme: theme, controller: voiceController, prominent: true)
        page.keyBar.setVoiceButton(mic)

        let attach = UIButton(type: .system)
        attach.setImage(UIImage(systemName: "paperclip"), for: .normal)
        attach.tintColor = theme.textSecondary.uiColor
        attach.accessibilityIdentifier = AppIdentifiers.attach
        attach.accessibilityLabel = L10n.App.attach
        attach.showsLargeContentViewer = true
        attach.largeContentTitle = L10n.App.attach
        attach.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([
            attach.widthAnchor.constraint(greaterThanOrEqualToConstant: ShinHitSize.touch),
            attach.heightAnchor.constraint(greaterThanOrEqualToConstant: ShinHitSize.touch),
        ])
        page.keyBar.setAttachButton(attach)
    }

    private static func demoTerminalPage(theme: ShinTheme,
                                         tools: TerminalToolProvider? = nil,
                                         coordinator: OpenSession? = nil,
                                         switcherNeedsYouCount: Int = 0) -> TerminalPageViewController? {
        let scale = UIScreen.main.scale > 0 ? UIScreen.main.scale : 3
        let fonts = (try? FontSet.bundled(.jetBrainsMono, pixelSize: 13 * scale))
            ?? (try? FontSet.systemMonospace(pixelSize: 13 * scale))
        let session = coordinator ?? OpenSession(
            id: "cl-tidy", serverID: "prod", title: "tidy error messages",
            target: RemoteSessionTarget(manager: .hc, name: "t1", agent: "claude"), status: .connected)
        guard let fonts,
              let renderer = try? TerminalRenderer(fonts: fonts, theme: .builtIn(.shinphonyDark)),
              let terminal = try? Terminal(cols: 80, rows: 24, cellWidth: fonts.metrics.cellWidth,
                                           cellHeight: fonts.metrics.cellHeight, scrollbackLines: 2000),
              let page = try? TerminalPageViewController(
                theme: theme, terminal: terminal, renderer: renderer,
                session: session,
                header: TerminalPageHeader(title: session.title, space: "fieldnotes",
                                           computer: "Production"),
                traits: TerminalSourceTraits(manager: .hc),
                tools: tools ?? PlaceholderToolProvider(tools: [.files, .git]),
                keyBarActions: TerminalAccessoryAction.defaultActions,
                keyBarPinnedActions: TerminalAccessoryAction.defaultPinnedActions)
        else { return nil }
        installDemoKeyBarChrome(on: page, theme: theme, switcherNeedsYouCount: switcherNeedsYouCount)
        page.terminalView.feed(Data(transcript.utf8))
        return page
    }

    private static func terminalScene(theme: ShinTheme, split: Bool, capsule: Bool,
                                      rail: Bool = false) -> UIViewController {
        let coordinator = OpenSession(
            id: rail ? "cl-search" : "cl-tidy", serverID: "prod",
            title: rail ? "add search to notes" : "tidy error messages",
            target: RemoteSessionTarget(manager: .hc, name: "t1", agent: "claude"), status: .connected)
        guard let page = demoTerminalPage(
            theme: theme, coordinator: coordinator,
            switcherNeedsYouCount: (rail || capsule) ? 1 : 0
        ) else { return fallback() }
        page.setHelpers(.helpers(HerdrHelpersBadge(count: 2, blocked: rail ? 1 : 0, working: 1)))
        if rail {
            return railScene(theme: theme, page: page, coordinator: coordinator)
        }
        let content = split ? splitShell(theme: theme, content: page) : page
        guard capsule else { return content }
        // The real "Needs you" capsule over the terminal (the frame's "It taps your shoulder"): a long hold keeps
        // it on screen for the capture instead of the production 6 s timeout. Only the capsule scenes overlay it.
        return StoreDemoCapsuleHost(
            content: content, theme: theme,
            entries: [needsYouEntry("cl-tidy", "tidy error messages", agent: "claude", hostId: "prod",
                                    hostName: "Production", message: "Keep the old error codes as aliases?")])
    }

    private static func railScene(theme: ShinTheme, page: TerminalPageViewController,
                                  coordinator: OpenSession) -> UIViewController {
        guard let target = coordinator.target else { return page }
        let tree = HerdrTreeStore()
        let rows = HcProvider.parseListJSON("""
        {"terminals":[
            {"address":"t1","name":"add search to notes","status":"working"},
            {"address":"t2","name":"Review helper","parent":"t1","status":"blocked"},
            {"address":"t3","name":"Test helper","parent":"t1","status":"working"}
        ]}
        """)
        tree.record(rows: rows, for: target, serverID: "prod", source: .discoveryRead,
                    startedEpoch: tree.beginEpoch())
        let sessions = [
            coordinator,
            OpenSession(id: "work", serverID: "prod", title: "work",
                        target: RemoteSessionTarget(manager: .tmux, name: "work"), status: .connected),
            OpenSession(id: "deploy-check", serverID: "lab", title: "deploy-check", status: .connected),
            OpenSession(id: "review", serverID: "prod", title: "Review helper",
                        target: RemoteSessionTarget(manager: .hc, name: "t2", agent: "claude", hcParent: "t1"),
                        status: .connected),
        ]
        var latch = SessionWorkingSetLatch()
        let projection = QuickSwitcherRailProjection.build(
            openSessions: sessions, currentID: coordinator.id, previousID: "work", treeStore: tree,
            latch: &latch, needsYouIDs: ["review"],
            hostTitles: ["prod": "Production", "staging": "Staging", "lab": "Home Lab"])
        let previews: [String: QuickSwitcherRailPreview] = [
            coordinator.id: .init(image: StoreDemoArt.terminalSnapshot(),
                                  capturedAt: now.addingTimeInterval(-120), isOffline: false),
            "work": .init(image: StoreDemoArt.gitDiffSnapshot(),
                          capturedAt: now.addingTimeInterval(-300), isOffline: false),
            "deploy-check": .init(image: StoreDemoArt.gatewayLogsSnapshot(),
                                  capturedAt: now.addingTimeInterval(-720), isOffline: false),
        ]
        let overlay = QuickSwitcherRailOverlayController(theme: theme)
        overlay.onOpenAllSessions = {}
        overlay.onNewSession = {}
        overlay.update(projection: projection, previews: previews, now: now)
        return StoreDemoRailHost(page: page, overlay: overlay)
    }

    private static func markdownScene(theme: ShinTheme, split: Bool) -> UIViewController {
        let document = """
        # Sync Pipeline Architecture

        Fieldnotes syncs offline edits through the push relay.
        Every release passes the same 25 tests.

        ```mermaid
        flowchart TD
            Phone[iPhone App] --> Relay[Push Relay]
            Relay --> Tests{25 Tests Pass}
            Tests -->|Yes| me[Ship Release]
            Tests -->|Fix| Agent[Coding Agent]
        ```

        > [!TIP]
        > Keep edits queued until the relay acknowledges them.

        ```swift
        let batch = try await queue.pending()
        try await relay.sync(batch)
        ```
        """
        let directory = "/home/me/fieldnotes/docs"
        let entry = RemoteEntry(name: "architecture.md", path: directory + "/architecture.md",
                                kind: .file, size: UInt64(document.utf8.count), modified: now)
        let model = FilePreviewModel(backend: StoreDemoMarkdownBackend(entry: entry, document: document),
                                     directory: directory, serverID: "prod")
        model.beginLoading(entry)
        let preview = FilePreviewViewController(model: model, theme: theme)
        preview.title = "fieldnotes"
        Task { @MainActor in
            await model.open(entry)
        }
        if split {
            return splitShell(theme: theme, content: preview, drawsOwnTopBar: false)
        }
        let nav = UINavigationController(rootViewController: preview)
        nav.overrideUserInterfaceStyle = .dark
        return nav
    }

    private static func attachScene(theme: ShinTheme, tools: TerminalToolProvider? = nil) -> UIViewController {
        guard let page = demoTerminalPage(theme: theme, tools: tools) else { return fallback() }
        // Reveal the Composer's paperclip, then stage a real local screenshot chip (not an empty placeholder).
        page.onComposerAttach = {}
        page.showComposer()
        page.composerView.setText("Tighten the card header spacing in Card.tsx")
        page.stageComposerAttachment(id: "card-padding", displayName: "card-padding.png",
                                     thumbnailData: StoreDemoArt.uiCardPNG())
        page.completeComposerAttachment(id: "card-padding", remoteReference: "sftp://fieldnotes/card-padding.png")
        return page
    }

    private static func voicePreview(theme: ShinTheme, target: String) -> VoicePreviewSheetViewController {
        let settings = VoiceSettings()
        return VoicePreviewSheetViewController(
            theme: theme,
            result: VoiceResult(
                original: "Add a search box to the notes page and keep the tests passing",
                text: "Add a search box to the notes page and keep the tests passing",
                style: VoiceSettings.builtInStyles[0], settings: settings, note: ""),
            service: StoreDemoVoiceService(),
            target: target,
            onInsert: { _, _ in nil })
    }

    private static func voiceScene(theme: ShinTheme, split: Bool) -> UIViewController {
        guard let page = demoTerminalPage(theme: theme) else { return fallback() }
        let host: UIViewController = split ? splitShell(theme: theme, content: page) : page
        return StoreDemoSheetHost(content: host) {
            // The real presentation: a content-fitted `.formSheet` on iPad / compact sheet on iPhone.
            voicePreview(theme: theme, target: "Production · fieldnotes").makePresentation()
        }
    }

    private static func makeGitWorkspace(theme: ShinTheme) -> (model: GitWorkspaceModel,
                                                              controller: GitWorkspaceViewController) {
        let model = GitWorkspaceModel(service: StoreDemoGitService(), root: "/home/me/fieldnotes",
                                      remote: StoreDemoGitService())
        return (model, GitWorkspaceViewController(model: model, theme: theme))
    }

    private static func loadGitWorkspace(_ model: GitWorkspaceModel, _ git: GitWorkspaceViewController) {
        Task { @MainActor in
            await model.loadWorkspace()
            if let first = model.changes.first { await model.selectChange(first) }
            git.view.setNeedsLayout()
        }
    }

    private static func gitScene(theme: ShinTheme) -> UIViewController {
        let (model, git) = makeGitWorkspace(theme: theme)
        guard let page = demoTerminalPage(theme: theme, tools: StoreDemoToolProvider(git: git)) else {
            return fallback()
        }
        let shell = splitShell(theme: theme, content: page)
        // The Git tool lives inside the terminal page, so the header shows [Terminal | Files | Git] with Git active
        // and the workspace sits in the page's content area beside the iPad Computers sidebar.
        page.selectTool(.git)
        loadGitWorkspace(model, git)
        return shell
    }

    private static func pairingScene(theme: ShinTheme) -> UIViewController {
        let install = PairingInstallViewController(theme: theme, model: PairingFlowModel(), onNext: {})
        let nav = UINavigationController(rootViewController: install)
        nav.navigationBar.prefersLargeTitles = true
        return nav
    }

    private static func pairingConfirmScene(theme: ShinTheme, scrollToCode: Bool) -> UIViewController {
        let candidate = PairingCandidate(
            name: "Mac mini", username: "dev", address: "example-mac.local", port: 22,
            pins: ["SHA256:q3Zk7mX0aT1nWc8pRvLd2eUo5HyJb9sNfGtAi4KxVQE"], sasCode: "233861")
        let confirm = PairingConfirmViewController(
            theme: theme, model: PairingFlowModel(), candidate: candidate, onConfirm: { _ in }, onSaveLater: {})
        let nav = UINavigationController(rootViewController: confirm)
        nav.navigationBar.prefersLargeTitles = true
        guard scrollToCode else { return nav }
        // `onboard-pair-code` centres the 233 861 SAS code + "Allow this phone" by starting at the form's bottom.
        return StoreDemoScrollToCodeHost(nav: nav, tableView: confirm.tableView)
    }

    /// `live-activity-lock`: requests a real 1.3.4 D3 v2 `TaskActivityAttributes` board fixture on the Lock Screen.
    private static func liveActivityLockScene(theme: ShinTheme) -> UIViewController {
        let controller = UIViewController()
        controller.view.backgroundColor = theme.canvas.uiColor
        let label = UILabel()
        label.text = "Live Activity active"
        label.font = ShinTypography.font(for: .headline, category: .large)
        label.textColor = theme.text.uiColor
        label.translatesAutoresizingMaskIntoConstraints = false
        controller.view.addSubview(label)
        NSLayoutConstraint.activate([
            label.centerXAnchor.constraint(equalTo: controller.view.centerXAnchor),
            label.centerYAnchor.constraint(equalTo: controller.view.centerYAnchor),
        ])
        Task { @MainActor in
            for activity in Activity<TaskActivityAttributes>.activities {
                await activity.end(nil, dismissalPolicy: .immediate)
            }
            let updatedAt = Int(Date().timeIntervalSince1970)
            let attributes = TaskActivityAttributes(hostId: "prod", hostName: "Production")
            let state = TaskActivityAttributes.ContentState(
                status: "attention",
                category: "question",
                agent: "claude",
                title: "tidy error messages",
                summary: "Keep the old error codes as aliases?",
                project: "fieldnotes",
                updatedAt: updatedAt,
                counts: TaskActivityAttributes.ContentState.SessionCounts(
                    working: 2, attention: 1, failed: 0, completed: 1),
                items: [
                    TaskActivityAttributes.ContentState.SessionItem(
                        id: "cl-tidy", status: "attention", agent: "claude",
                        title: "tidy error messages", project: "fieldnotes", updatedAt: updatedAt - 60),
                    TaskActivityAttributes.ContentState.SessionItem(
                        id: "cl-search", status: "working", agent: "claude",
                        title: "add search to notes", project: "fieldnotes", updatedAt: updatedAt - 30),
                    TaskActivityAttributes.ContentState.SessionItem(
                        id: "cx-bench", status: "working", agent: "codex",
                        title: "benchmark fts query", project: "fieldnotes", updatedAt: updatedAt - 120),
                ],
                totalCount: 4)
            _ = try? Activity<TaskActivityAttributes>.request(
                attributes: attributes,
                content: ActivityContent(
                    state: state,
                    staleDate: Date().addingTimeInterval(TaskActivityAttributes.staleInterval)))
        }
        return controller
    }

    /// `film-terminal`: feeds the pull at once, streams `npm test` over t=0.8…2.2 s, shows the capsule at 2.8 s.
    private static func filmTerminalScene(theme: ShinTheme) -> UIViewController {
        guard let page = demoTerminalPage(theme: theme, switcherNeedsYouCount: 1) else { return fallback() }
        let host = StoreDemoCapsuleHost(
            content: page, theme: theme,
            entries: [needsYouEntry("cl-tidy", "tidy error messages", agent: "claude", hostId: "prod",
                                    hostName: "Production", message: "Keep the old error codes as aliases?")],
            autoOnAppear: false)
        page.terminalView.feed(Data(transcriptLines[0 ..< npmTestStart].joined(separator: "\r\n").utf8))
        let tail = Array(transcriptLines[npmTestStart...])
        for (index, line) in tail.enumerated() {
            let delay = 0.8 + 1.4 * Double(index) / Double(max(1, tail.count - 1))
            DispatchQueue.main.asyncAfter(deadline: .now() + delay) {
                page.terminalView.feed(Data(("\r\n" + line).utf8))
            }
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 2.8) { host.showCapsuleNow() }
        return host
    }

    /// `film-home`: scrolls Home down 140 pt at 1.6 s, then presents the session switcher at 3.4 s.
    private static func filmHomeScene(theme: ShinTheme) -> UIViewController {
        let (nav, home) = makeHomeList(theme: theme, compact: true)
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.6) {
            let y = home.collectionView.contentOffset.y + 140
            home.collectionView.setContentOffset(CGPoint(x: 0, y: y), animated: true)
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 3.4) {
            nav.present(sessions(theme: theme), animated: true)
        }
        return nav
    }

    /// `film-voice`: presents the real Voice preview sheet over the terminal at 1.0 s.
    private static func filmVoiceScene(theme: ShinTheme) -> UIViewController {
        guard let page = demoTerminalPage(theme: theme) else { return fallback() }
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.0) {
            page.present(voicePreview(theme: theme, target: "Production · fieldnotes").makePresentation(),
                         animated: true)
        }
        return page
    }

    /// `film-git-attach`: the Composer prompt, then the prompt line lands in the terminal at 2.6 s and Git opens at 3.8 s.
    private static func filmGitAttachScene(theme: ShinTheme) -> UIViewController {
        let (model, git) = makeGitWorkspace(theme: theme)
        guard let page = demoTerminalPage(theme: theme, tools: StoreDemoToolProvider(git: git)) else {
            return fallback()
        }
        page.onComposerAttach = {}
        page.showComposer()
        page.composerView.setText("Tighten the card header spacing in Card.tsx")
        page.stageComposerAttachment(id: "card-padding", displayName: "card-padding.png",
                                     thumbnailData: StoreDemoArt.uiCardPNG())
        page.completeComposerAttachment(id: "card-padding", remoteReference: "sftp://fieldnotes/card-padding.png")
        DispatchQueue.main.asyncAfter(deadline: .now() + 2.6) {
            page.hideComposer()
            page.terminalView.feed(Data(("\r\n\u{1b}[1;32mdev@production\u{1b}[0m:\u{1b}[1;34m~/fieldnotes\u{1b}[0m$ " +
                "Tighten the card header spacing in Card.tsx\r\n").utf8))
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 3.8) {
            page.selectTool(.git)
            loadGitWorkspace(model, git)
        }
        return page
    }

    private static func connectedSheetScene(theme: ShinTheme) -> UIViewController {
        return StoreDemoSheetHost(content: homeList(theme: theme)) {
            ConnectedSheetViewController(theme: theme, primary: .turnOnNotifications, liveActivities: true,
                                         onClose: { _ in })
        }
    }

    private static func emptyHomeScene(theme: ShinTheme) -> UIViewController {
        let hosting = UIViewController()
        hosting.view.backgroundColor = theme.canvas.uiColor
        let hero = EmptyHomeHeroView(theme: theme, onPairComputer: {}, onConnectSSH: {}, onOpenDocs: { _ in })
        hero.translatesAutoresizingMaskIntoConstraints = false
        hosting.view.addSubview(hero)
        NSLayoutConstraint.activate([
            hero.centerYAnchor.constraint(equalTo: hosting.view.centerYAnchor),
            hero.leadingAnchor.constraint(equalTo: hosting.view.safeAreaLayoutGuide.leadingAnchor, constant: 24),
            hero.trailingAnchor.constraint(equalTo: hosting.view.safeAreaLayoutGuide.trailingAnchor, constant: -24),
        ])
        return hosting
    }

    private static func fallback() -> UIViewController {
        let controller = UIViewController()
        controller.view.backgroundColor = UIColor.black
        let label = UILabel()
        label.text = "Demo scene unavailable"
        label.textColor = .white
        label.translatesAutoresizingMaskIntoConstraints = false
        controller.view.addSubview(label)
        NSLayoutConstraint.activate([
            label.centerXAnchor.constraint(equalTo: controller.view.centerXAnchor),
            label.centerYAnchor.constraint(equalTo: controller.view.centerYAnchor),
        ])
        return controller
    }
}

/// Overlays the real `NeedsYouCapsuleViewController` on a demo content controller, as `AppCoordinator` does in
/// the running app, and keeps it visible long enough to capture.
@MainActor
private final class StoreDemoCapsuleHost: UIViewController {
    private let content: UIViewController
    private let theme: ShinTheme
    private let entries: [AgentEntry]
    private let autoOnAppear: Bool
    private let capsule: NeedsYouCapsuleViewController
    private var didShow = false

    init(content: UIViewController, theme: ShinTheme, entries: [AgentEntry], autoOnAppear: Bool = true) {
        self.content = content
        self.theme = theme
        self.entries = entries
        self.autoOnAppear = autoOnAppear
        capsule = NeedsYouCapsuleViewController(theme: theme, holdFor: 3600)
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
        addChild(capsule)
        capsule.view.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(capsule.view)
        NSLayoutConstraint.activate([
            // Below the terminal top bar (56): the capsule must not cover the session title.
            capsule.view.topAnchor.constraint(equalTo: view.safeAreaLayoutGuide.topAnchor,
                                             constant: 56),
            capsule.view.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            capsule.view.trailingAnchor.constraint(equalTo: view.trailingAnchor),
        ])
        capsule.didMove(toParent: self)
    }

    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        if autoOnAppear { showCapsuleNow() }
    }

    /// Primes the watcher first (its first batch is only a baseline), then feeds the entries so they announce.
    func showCapsuleNow() {
        guard !didShow else { return }
        didShow = true
        capsule.observe([])
        capsule.observe(entries)
    }
}

/// Presents the production KeyBar Task Manager / Quick Switcher overlay anchored above the KeyBar button.
@MainActor
private final class StoreDemoRailHost: UIViewController {
    private let page: TerminalPageViewController
    private let overlay: QuickSwitcherRailOverlayController
    private var hasAppeared = false
    private var didReveal = false

    init(page: TerminalPageViewController, overlay: QuickSwitcherRailOverlayController) {
        self.page = page
        self.overlay = overlay
        super.init(nibName: nil, bundle: nil)
        overrideUserInterfaceStyle = .dark
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    override func viewDidLoad() {
        super.viewDidLoad()
        addChild(page)
        page.view.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(page.view)
        NSLayoutConstraint.activate([
            page.view.topAnchor.constraint(equalTo: view.topAnchor),
            page.view.bottomAnchor.constraint(equalTo: view.bottomAnchor),
            page.view.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            page.view.trailingAnchor.constraint(equalTo: view.trailingAnchor),
        ])
        page.didMove(toParent: self)
        overlay.onOverlayCoverChange = { [weak page] presented in
            page?.terminalView.overlayCover = presented ? .partial : .none
        }
        overlay.attach(to: page, host: page.view, accessibilityReturnView: page.keyBar.switcherButton ?? page.topBar.titleButton)
    }

    private func updateConfiguration() {
        guard let host = page.viewIfLoaded, host.bounds.width > 0, host.bounds.height > 0 else { return }
        host.layoutIfNeeded()
        let barBottom = page.topBar.convert(page.topBar.bounds, to: host).maxY
        let inputTop = page.keyBar.isHidden ? page.canvas.convert(page.canvas.bounds, to: host).maxY
            : page.keyBar.convert(page.keyBar.bounds, to: host).minY
        let configuration = QuickSwitcherRailConfiguration(
            topExclusion: max(0, barBottom),
            bottomExclusion: max(0, host.bounds.maxY - inputTop),
            trailingSafeInset: host.safeAreaInsets.right,
            isLandscape: host.bounds.width > host.bounds.height,
            isTerminalVisible: true,
            leadingExclusion: host.safeAreaInsets.left)
        if overlay.configuration != configuration {
            overlay.configuration = configuration
        }
    }

    private func switcherAnchorRect(in host: UIView) -> CGRect {
        if let button = page.keyBar.switcherButton, button.bounds.width > 0, button.bounds.height > 0 {
            let barRect = page.keyBar.convert(page.keyBar.bounds, to: host)
            let raw = button.convert(button.bounds, to: host)
            let clipped = raw.intersection(barRect)
            if !clipped.isNull { return clipped }
            if raw.width > 0, raw.height > 0 { return raw }
        }
        let bottom = host.bounds.maxY - overlay.configuration.bottomExclusion
        return CGRect(x: max(16, host.bounds.width - 132), y: max(0, bottom), width: 44, height: 44)
    }

    private func revealIfReady() {
        guard hasAppeared, !didReveal,
              let host = page.viewIfLoaded, host.bounds.width > 0, host.bounds.height > 0 else { return }
        updateConfiguration()
        guard overlay.canReveal else { return }
        didReveal = true
        let anchor = switcherAnchorRect(in: host)
        overlay.reveal(from: anchor, accessibilityReturnView: page.keyBar.switcherButton, animated: false)
        overlay.view.superview?.bringSubviewToFront(overlay.view)
        overlay.view.setNeedsLayout()
        overlay.view.layoutIfNeeded()
    }

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        updateConfiguration()
        revealIfReady()
    }

    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        hasAppeared = true
        view.layoutIfNeeded()
        revealIfReady()
    }
}

/// Hosts a content controller and presents one demo sheet on first appearance (Voice, connected, pairing).
@MainActor
private final class StoreDemoSheetHost: UIViewController {
    private let content: UIViewController
    private let makeSheet: () -> UIViewController?
    private var presented = false

    init(content: UIViewController, makeSheet: @escaping () -> UIViewController?) {
        self.content = content
        self.makeSheet = makeSheet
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
        guard !presented, let sheet = makeSheet() else { return }
        presented = true
        present(sheet, animated: false)
    }
}

/// Hosts a navigation stack and scrolls a form table to its bottom once: `onboard-pair-code` centres the SAS.
@MainActor
private final class StoreDemoScrollToCodeHost: UIViewController {
    private let nav: UINavigationController
    private let tableView: UITableView
    private var didScroll = false

    init(nav: UINavigationController, tableView: UITableView) {
        self.nav = nav
        self.tableView = tableView
        super.init(nibName: nil, bundle: nil)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    override func viewDidLoad() {
        super.viewDidLoad()
        addChild(nav)
        nav.view.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(nav.view)
        NSLayoutConstraint.activate([
            nav.view.topAnchor.constraint(equalTo: view.topAnchor),
            nav.view.bottomAnchor.constraint(equalTo: view.bottomAnchor),
            nav.view.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            nav.view.trailingAnchor.constraint(equalTo: view.trailingAnchor),
        ])
        nav.didMove(toParent: self)
    }

    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        guard !didScroll else { return }
        didScroll = true
        view.layoutIfNeeded()
        tableView.layoutIfNeeded()
        let maxY = max(-tableView.adjustedContentInset.top,
                       tableView.contentSize.height - tableView.bounds.height + tableView.adjustedContentInset.bottom)
        tableView.setContentOffset(CGPoint(x: 0, y: maxY), animated: false)
    }
}

/// Supplies the demo terminal's Files and Git tools: the configured Git workspace for `.git`, a placeholder for `.files`.
@MainActor
private final class StoreDemoToolProvider: TerminalToolProvider {
    let tools: [TerminalTool] = [.files, .git]
    private let git: UIViewController
    private var files: UIViewController?

    init(git: UIViewController) { self.git = git }

    func makeContent(for tool: TerminalTool, theme: ShinTheme) -> UIViewController {
        switch tool {
        case .git:
            return git
        case .files:
            if let files { return files }
            let placeholder = TerminalToolPlaceholderViewController(tool: .files, theme: theme)
            files = placeholder
            return placeholder
        case .terminal:
            return TerminalToolPlaceholderViewController(tool: .terminal, theme: theme)
        }
    }
}

/// Synthetic demo images drawn on the device: distinct Home card terminal snapshots and the Composer chip card.
@MainActor
private enum StoreDemoArt {
    struct TerminalLine {
        enum Tone { case prompt, ink, dim, accent }
        let text: String
        let tone: Tone
        let bold: Bool

        init(_ text: String, _ tone: Tone = .ink, bold: Bool = false) {
            self.text = text
            self.tone = tone
            self.bold = bold
        }
    }

    private static func renderTerminal(
        background: UIColor, prompt: UIColor, ink: UIColor, dim: UIColor, accent: UIColor,
        lines: [TerminalLine]
    ) -> UIImage {
        let size = CGSize(width: 720, height: 450)
        let format = UIGraphicsImageRendererFormat()
        format.opaque = true
        format.scale = 2
        return UIGraphicsImageRenderer(size: size, format: format).image { context in
            background.setFill()
            context.cgContext.fill(CGRect(origin: .zero, size: size))
            let mono = UIFont.monospacedSystemFont(ofSize: 15, weight: .regular)
            let monoBold = UIFont.monospacedSystemFont(ofSize: 15, weight: .semibold)
            var y: CGFloat = 26
            for entry in lines {
                let color: UIColor
                switch entry.tone {
                case .prompt: color = prompt
                case .ink: color = ink
                case .dim: color = dim
                case .accent: color = accent
                }
                if !entry.text.isEmpty {
                    (entry.text as NSString).draw(
                        at: CGPoint(x: 22, y: y),
                        withAttributes: [.font: entry.bold ? monoBold : mono, .foregroundColor: color])
                }
                y += 28
            }
        }
    }

    /// Snapshot A (`cl-search`): fieldnotes `git pull --rebase` + `vitest run` (25 passed).
    static func terminalSnapshot() -> UIImage {
        renderTerminal(
            background: UIColor(red: 0x0A/255, green: 0x0E/255, blue: 0x0C/255, alpha: 1),
            prompt: UIColor(red: 0x7C/255, green: 0xC7/255, blue: 0x9B/255, alpha: 1),
            ink: UIColor(red: 0xE6/255, green: 0xEC/255, blue: 0xE9/255, alpha: 1),
            dim: UIColor(red: 0x8A/255, green: 0x9A/255, blue: 0x93/255, alpha: 1),
            accent: UIColor(red: 0x7C/255, green: 0xC7/255, blue: 0x9B/255, alpha: 1),
            lines: [
                TerminalLine("dev@production:~/fieldnotes$ git pull --rebase", .prompt),
                TerminalLine(" src/routes/notes.ts     | 42 +++++++++--------------", .ink),
                TerminalLine(" src/components/Card.tsx | 18 ++++++---", .ink),
                TerminalLine(""),
                TerminalLine("dev@production:~/fieldnotes$ npm test", .prompt),
                TerminalLine(" ✓ src/routes/notes.test.ts (12)", .dim),
                TerminalLine(" ✓ src/components/Card.test.ts (9)", .dim),
                TerminalLine(" ✓ src/lib/search.test.ts (4)", .dim),
                TerminalLine(""),
                TerminalLine(" Tests  25 passed (25)   Duration 1.12s", .accent, bold: true),
                TerminalLine("dev@production:~/fieldnotes$ ▌", .prompt),
            ])
    }

    /// Snapshot B (`work`, `cx-rate`): git diff summary + live dev server / rate-limit check.
    static func gitDiffSnapshot() -> UIImage {
        renderTerminal(
            background: UIColor(red: 0x0D/255, green: 0x10/255, blue: 0x17/255, alpha: 1),
            prompt: UIColor(red: 0x79/255, green: 0xB8/255, blue: 0xFF/255, alpha: 1),
            ink: UIColor(red: 0xE4/255, green: 0xE8/255, blue: 0xF0/255, alpha: 1),
            dim: UIColor(red: 0x8B/255, green: 0x94/255, blue: 0x9E/255, alpha: 1),
            accent: UIColor(red: 0xE2/255, green: 0xB2/255, blue: 0x3F/255, alpha: 1),
            lines: [
                TerminalLine("me@prod:~/fieldnotes$ git status -sb", .prompt),
                TerminalLine("## main...origin/main", .dim),
                TerminalLine(" M src/middleware/rateLimit.ts", .accent),
                TerminalLine(" M src/routes/uploads.ts", .accent),
                TerminalLine(""),
                TerminalLine("me@prod:~/fieldnotes$ pnpm check && pnpm dev", .prompt),
                TerminalLine(" tsc --noEmit          0 errors", .ink),
                TerminalLine(" vitest rateLimit      14 passed (0.48s)", .ink),
                TerminalLine(" server listening on   http://127.0.0.1:3000", .dim),
                TerminalLine(" [watch] ready in 182 ms", .prompt, bold: true),
            ])
    }

    /// Snapshot C (`cx-bench`): Staging SQLite/Postgres FTS query plan & latency benchmark.
    static func benchmarkSnapshot() -> UIImage {
        renderTerminal(
            background: UIColor(red: 0x0B/255, green: 0x12/255, blue: 0x18/255, alpha: 1),
            prompt: UIColor(red: 0x67/255, green: 0xD4/255, blue: 0xC8/255, alpha: 1),
            ink: UIColor(red: 0xE2/255, green: 0xEE/255, blue: 0xF4/255, alpha: 1),
            dim: UIColor(red: 0x7E/255, green: 0x98/255, blue: 0xA8/255, alpha: 1),
            accent: UIColor(red: 0x67/255, green: 0xD4/255, blue: 0xC8/255, alpha: 1),
            lines: [
                TerminalLine("me@staging:~/fieldnotes$ psql -f bench/fts.sql", .prompt),
                TerminalLine("EXPLAIN ANALYZE SELECT id, rank FROM notes_fts", .dim),
                TerminalLine("  WHERE notes_fts MATCH 'search' LIMIT 25;", .dim),
                TerminalLine(""),
                TerminalLine(" -> Index Scan using notes_fts_idx (cost=0.42..14.8)", .ink),
                TerminalLine("    Rows Removed by Filter: 0   Buffers: hit=18", .ink),
                TerminalLine("    Planning Time:  0.21 ms", .dim),
                TerminalLine("    Execution Time: 1.84 ms  (p99: 2.40 ms)", .accent, bold: true),
                TerminalLine(""),
                TerminalLine(" 10,000 queries / 18.9s — 0 regressions", .prompt),
            ])
    }

    /// Snapshot D (`api-logs`, `deploy-check-lab`): Gateway request tail + multi-host healthcheck.
    static func gatewayLogsSnapshot() -> UIImage {
        renderTerminal(
            background: UIColor(red: 0x12/255, green: 0x11/255, blue: 0x10/255, alpha: 1),
            prompt: UIColor(red: 0x9B/255, green: 0xD6/255, blue: 0x8A/255, alpha: 1),
            ink: UIColor(red: 0xEB/255, green: 0xE7/255, blue: 0xE0/255, alpha: 1),
            dim: UIColor(red: 0x9C/255, green: 0x95/255, blue: 0x8B/255, alpha: 1),
            accent: UIColor(red: 0x9B/255, green: 0xD6/255, blue: 0x8A/255, alpha: 1),
            lines: [
                TerminalLine("me@prod:~/gateway$ tail -f logs/access.log", .prompt),
                TerminalLine("17:04:12 GET  /v1/notes?q=fts      200 OK   4.1ms", .ink),
                TerminalLine("17:04:13 POST /v1/notes/sync       200 OK   6.8ms", .ink),
                TerminalLine("17:04:14 GET  /v1/search/suggest   200 OK   2.3ms", .ink),
                TerminalLine("17:04:15 GET  /healthz             200 OK   0.6ms", .dim),
                TerminalLine(""),
                TerminalLine(" region   nodes   p95     error_rate", .dim),
                TerminalLine(" us-west  3/3     4.4ms   0.00%", .accent, bold: true),
                TerminalLine(" eu-cent  3/3     5.1ms   0.00%", .accent, bold: true),
                TerminalLine(" status: all upstreams healthy", .prompt),
            ])
    }

    /// A 240×160 UI-card screenshot for the Composer's staged attachment chip (frame `06-attach`).
    static func uiCardPNG() -> Data {
        let size = CGSize(width: 240, height: 160)
        let format = UIGraphicsImageRendererFormat()
        format.opaque = true
        format.scale = 2
        let image = UIGraphicsImageRenderer(size: size, format: format).image { context in
            UIColor(red: 0x11/255, green: 0x17/255, blue: 0x14/255, alpha: 1).setFill()
            context.cgContext.fill(CGRect(origin: .zero, size: size))
            // Radii belong to the synthetic mock image, not app chrome: named values, no UI tokens.
            let cardCorner: CGFloat = 12, rowCorner: CGFloat = 4, lineCorner: CGFloat = 3
            let card = CGRect(x: 18, y: 30, width: 204, height: 100)
            UIColor(red: 0x1B/255, green: 0x23/255, blue: 0x1F/255, alpha: 1).setFill()
            UIBezierPath(roundedRect: card, cornerRadius: cardCorner).fill()
            for (index, colour) in [UIColor(red: 0xE2/255, green: 0x68/255, blue: 0x5F/255, alpha: 1),
                                    UIColor(red: 0xE2/255, green: 0xB2/255, blue: 0x3F/255, alpha: 1),
                                    UIColor(red: 0x5F/255, green: 0xBF/255, blue: 0x7A/255, alpha: 1)].enumerated() {
                colour.setFill()
                UIBezierPath(ovalIn: CGRect(x: 30 + CGFloat(index) * 14, y: 40, width: 7, height: 7)).fill()
            }
            // The highlighted header row is the padding the prompt asks to tighten.
            UIColor(red: 0x7C/255, green: 0xC7/255, blue: 0x9B/255, alpha: 0.22).setFill()
            UIBezierPath(roundedRect: CGRect(x: 30, y: 60, width: 180, height: 16), cornerRadius: rowCorner).fill()
            UIColor(red: 0x8A/255, green: 0x9A/255, blue: 0x93/255, alpha: 1).setFill()
            for row in 0 ..< 3 {
                UIBezierPath(roundedRect: CGRect(x: 30, y: 86 + CGFloat(row) * 14,
                                                 width: 150 - CGFloat(row) * 24, height: 6), cornerRadius: lineCorner).fill()
            }
        }
        return image.pngData() ?? Data()
    }
}

/// Home's snapshot source for the demo: maps each session id / canonical snapshot key to one of 4 distinct
/// 720×450 synthetic terminal renders so the iPad 3×2 dashboard shows varied multi-host activity (#883).
private final class StoreDemoSnapshotProvider: HomeSnapshotProviding, @unchecked Sendable {
    private let fallback: Data
    private let bySessionId: [String: Data]
    private let capturedAt = Date(timeIntervalSince1970: 1_795_000_000)

    init(fallback: Data, bySessionId: [String: Data]) {
        self.fallback = fallback
        self.bySessionId = bySessionId
    }

    @MainActor
    static func makeDefault() -> StoreDemoSnapshotProvider {
        let snapA = StoreDemoArt.terminalSnapshot().pngData() ?? Data()
        let snapB = StoreDemoArt.gitDiffSnapshot().pngData() ?? Data()
        let snapC = StoreDemoArt.benchmarkSnapshot().pngData() ?? Data()
        let snapD = StoreDemoArt.gatewayLogsSnapshot().pngData() ?? Data()
        return StoreDemoSnapshotProvider(fallback: snapA, bySessionId: [
            "cl-search": snapA,
            "work": snapB,
            "cx-bench": snapC,
            "api-logs": snapD,
            "cx-rate": snapB,
            "deploy-check-lab": snapD,
        ])
    }

    func snapshot(for sessionId: String) async -> HomeSnapshot? {
        let stripped = sessionId.hasPrefix("tab:") ? String(sessionId.dropFirst(4)) : sessionId
        let data = bySessionId[sessionId]
            ?? bySessionId[stripped]
            ?? bySessionId.first(where: { stripped.hasSuffix("/\($0.key)") })?.value
            ?? fallback
        return HomeSnapshot(data: data, capturedAt: capturedAt)
    }
}

/// In-memory file preview backend for the architecture.md fixture.
private struct StoreDemoMarkdownBackend: FilePreviewBackend {
    let entry: RemoteEntry
    let document: String

    func credential() async throws -> String? { nil }

    func readBytes(path: String, secret: String?) async throws -> Data {
        guard path == entry.path else { throw FilePreviewError.notFound(path) }
        return Data(document.utf8)
    }

    func writeText(path: String, content: String, secret: String?) async throws {}
    func createFile(path: String, secret: String?) async throws {}
}

/// The Git workspace demo data: the fieldnotes working tree, a two-file change list and a Card.tsx diff.
private struct StoreDemoGitService: GitServicing, GitRemoteServicing {
    func status(root: String) async throws -> [GitFileChange] {
        [
            GitFileChange(path: "src/components/Card.tsx", index: " ", worktree: "M"),
            GitFileChange(path: "src/routes/notes.ts", index: "M", worktree: " "),
        ]
    }

    func diff(root: String, path: String) async throws -> String {
        [
            "diff --git a/src/components/Card.tsx b/src/components/Card.tsx",
            "index 1a2b3c4..5d6e7f8 100644",
            "--- a/src/components/Card.tsx",
            "+++ b/src/components/Card.tsx",
            "@@ -12,7 +12,9 @@ export function Card({ note }: CardProps) {",
            "   return (",
            "-    <article className=\"card\">",
            "-      <h3>{note.title}</h3>",
            "+    <article className=\"card card--notes\">",
            "+      <header className=\"card__header\">",
            "+        <h3>{note.title}</h3>",
            "+      </header>",
            "       <p>{note.body}</p>",
            "     </article>",
            "   )",
        ].joined(separator: "\n")
    }

    func history(root: String, page: Int, pageSize: Int) async throws -> [GitCommit] {
        [
            GitCommit(hash: "9ad4e12", author: "alice", date: "2026-12-20",
                      subject: "Add search to notes", decorations: "HEAD -> main"),
            GitCommit(hash: "b2c1f0a", author: "alice", date: "2026-12-18", subject: "Rate-limit uploads"),
        ]
    }

    func showCommit(root: String, hash: String) async throws -> String { try await diff(root: root, path: "") }
    func stage(root: String, path: String) async throws {}
    func unstage(root: String, path: String) async throws {}

    // MARK: GitRemoteServicing (the branch capsule and the remote menu)

    func currentBranch(root: String) async throws -> String { "main" }
    func fetch(root: String) async throws -> String { "" }
    func pull(root: String) async throws -> String { "" }
    func push(root: String) async throws -> String { "" }
}

/// A no-network voice service for the Voice preview sheet (the sheet is shown, not used).
private struct StoreDemoVoiceService: VoiceCloudServing {
    func transcribe(_ settings: VoiceSettings, wav: Data) async throws -> String { "" }
    func postProcess(_ settings: VoiceSettings, style: VoiceStyle,
                     transcript: String) async throws -> VoicePostResult {
        VoicePostResult(text: transcript, timedOut: false)
    }
}
#endif
