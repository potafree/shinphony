import Foundation

/// One row of the data_migration.md §6.2 migration checklist (15 rows: 11 simulator, 4 device).
public struct MigrationChecklistRow: Equatable, Sendable {
    public let label: String
    public let fillAction: String
    public let passStandard: String
    public let deviceOnly: Bool
    public let executableCheck: String

    public init(
        label: String,
        fillAction: String,
        passStandard: String,
        deviceOnly: Bool,
        executableCheck: String
    ) {
        self.label = label
        self.fillAction = fillAction
        self.passStandard = passStandard
        self.deviceOnly = deviceOnly
        self.executableCheck = executableCheck
    }
}

public enum MigrationChecklist {
    public static let rows: [MigrationChecklistRow] = [
        MigrationChecklistRow(
            label: "U1/K1",
            fillAction: "Add two computers: one password with saved password, one with a one-hop jump host",
            passStandard: "Same two computers with same name, address and color; connect without a password prompt",
            deviceOnly: false,
            executableCheck: "migration_run.sh --scenario upgrade; compare --allow-modified flutter.shinphony.serverProfiles.v1"),
        MigrationChecklistRow(
            label: "U2/K2",
            fillAction: "Import an ed25519 private key and use it for a third computer",
            passStandard: "Key page shows the key with the same fingerprint; connection succeeds",
            deviceOnly: false,
            executableCheck: "MigrationHarnessTests.testEveryValidDefaultsFixtureDecodesRoundTripsAndDisappearsNoJSONKeys"),
        MigrationChecklistRow(
            label: "E1/K9/K10",
            fillAction: "Pair a computer and generate a device key",
            passStandard: "Native connection asks Face ID, signs in, public key fingerprint unchanged",
            deviceOnly: true,
            executableCheck: "D checklist: E1/K9/K10 device pairing + Face ID sign-in"),
        MigrationChecklistRow(
            label: "K8",
            fillAction: "Save one password with Face ID",
            passStandard: "Native connection connects directly after Face ID passes",
            deviceOnly: true,
            executableCheck: "D checklist: K8 protected password Face ID unlock"),
        MigrationChecklistRow(
            label: "U3",
            fillAction: "Trust the host key while connecting",
            passStandard: "No trust prompt on native; changed host key is refused",
            deviceOnly: false,
            executableCheck: "migration_run.sh --scenario upgrade; compare disappeared_keys == 0 for flutter.shinphony.knownHosts.v1"),
        MigrationChecklistRow(
            label: "U4",
            fillAction: "Open three tabs: one hc terminal, one Rex terminal, one plain shell",
            passStandard: "Native restores the same three tabs and reconnects to the same targets",
            deviceOnly: false,
            executableCheck: "migration_run.sh --scenario upgrade; compare disappeared_keys == 0 for flutter.shinphony.terminalWorkspace.v1"),
        MigrationChecklistRow(
            label: "U5/U6",
            fillAction: "Set Face ID policy to Keep unlocked 4 h",
            passStandard: "Settings shows Keep unlocked · 4 h",
            deviceOnly: false,
            executableCheck: "MigrationHarnessTests.testEveryValidDefaultsFixtureDecodesRoundTripsAndDisappearsNoJSONKeys"),
        MigrationChecklistRow(
            label: "U11-U15",
            fillAction: "Choose Nord, font size 15, import a theme, reorder key bar, add a custom action",
            passStandard: "Every item matches in native Settings",
            deviceOnly: false,
            executableCheck: "migration_run.sh --scenario upgrade; compare disappeared_keys == 0 for U11-U15 keys"),
        MigrationChecklistRow(
            label: "K4/K5/K11/K12",
            fillAction: "Enable notifications for one computer (end to end)",
            passStandard: "Test notification decrypts on lock screen and opens the right session",
            deviceOnly: true,
            executableCheck: "D checklist: K4/K5/K11/K12 notification pairing and lock-screen decryption"),
        MigrationChecklistRow(
            label: "U20/U21/K13",
            fillAction: "Enable Live Activity auto-start",
            passStandard: "New tasks start a Live Activity after upgrade",
            deviceOnly: true,
            executableCheck: "D checklist: U20/U21/K13 Live Activity auto-start and task binding"),
        MigrationChecklistRow(
            label: "U26",
            fillAction: "Add a bookmark in Web Preview",
            passStandard: "Bookmark is still present",
            deviceOnly: false,
            executableCheck: "migration_run.sh --scenario upgrade; compare disappeared_keys == 0 for web preview bookmarks"),
        MigrationChecklistRow(
            label: "U28",
            fillAction: "Leave one session Done unread",
            passStandard: "Unread dot is still present",
            deviceOnly: false,
            executableCheck: "migration_run.sh --scenario upgrade; compare disappeared_keys == 0 for agents lastSeen"),
        MigrationChecklistRow(
            label: "U29/U30",
            fillAction: "Dismiss Getting started",
            passStandard: "Native does not show it again",
            deviceOnly: false,
            executableCheck: "migration_run.sh --scenario upgrade; compare disappeared_keys == 0 for gettingStarted/onboarding keys"),
        MigrationChecklistRow(
            label: "corrupt",
            fillAction: "Truncate flutter.shinphony.serverProfiles.v1 before native launch",
            passStandard: "Native shows the unreadable computers page; plist value bytes unchanged",
            deviceOnly: false,
            executableCheck: "migration_run.sh --scenario corrupt; migration_plist_diff.py corrupt-u1 + compare --expect-unchanged"),
        MigrationChecklistRow(
            label: "rollback",
            fillAction: "Rename one computer in native, overlay-install Flutter back",
            passStandard: "Flutter shows renamed computer; flutter_test fixture cases keep passing",
            deviceOnly: false,
            executableCheck: "migration_run.sh --scenario rollback; flutter test --no-pub flutter_test/migration_fixture_export_test.dart"),
    ]

    public static var simulatorRows: [MigrationChecklistRow] {
        rows.filter { !$0.deviceOnly }
    }

    public static var deviceRows: [MigrationChecklistRow] {
        rows.filter(\.deviceOnly)
    }
}
