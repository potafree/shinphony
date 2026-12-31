import AppCore
import Foundation
import SettingsUI
import ShinKit
import ShinStore

/// Where the app's launch lands after the first-launch migration read (data_migration.md §5.3).
public enum AppLaunchRoute: Equatable, Sendable {
    /// Nothing blocks the normal Home list.
    case home
    /// U1 is unreadable as a whole: show the full-page recovery screen, never an empty Home.
    case migrationUnreadable
}

/// NR-80: the launch migration read and its support diagnostic, wired once for the app and its tests.
@MainActor
public enum AppLaunchMigration {
    /// Reads every critical store once, records the allowlisted diagnostic JSON, and returns the audit.
    public static func readAndRecord(
        defaultsBackend: any DefaultsBackend,
        keychain: any MigrationKeychainChecking,
        diagnostics: SupportDiagnostics,
        notificationLanes: [String] = ["sandbox", "testflight", "production"]
    ) async -> MigrationAudit {
        let audit = await FirstLaunchMigrationReader(
            backend: defaultsBackend, keychain: keychain, notificationLanes: notificationLanes).read()
        diagnostics.recordMigrationDiagnostic(audit.diagnostic.jsonString)
        return audit
    }

    public static func route(for audit: MigrationAudit) -> AppLaunchRoute {
        audit.serverProfilesWholeUnreadable ? .migrationUnreadable : .home
    }
}

/// NR-80: destructive recovery runs only after the migration read completed and allowed it (M91/M93).
@MainActor
public enum AppLaunchSequence {
    @discardableResult
    public static func runDestructive(
        audit: MigrationAudit,
        pairedMigration: () async -> Void,
        resumeRevocations: () async -> Void
    ) async -> Bool {
        guard audit.destructiveActionsAllowed else { return false }
        await pairedMigration()
        await resumeRevocations()
        return true
    }

    /// R2a (#670): the saved preferences (appearance first) are applied before the recovery page is presented, so
    /// it never opens in the wrong theme and then flips. `.home` only loads preferences.
    public static func presentLaunch(
        route: AppLaunchRoute,
        loadPreferences: () async -> Void,
        presentMigrationUnreadable: () -> Void
    ) async {
        await loadPreferences()
        if route == .migrationUnreadable { presentMigrationUnreadable() }
    }

    /// #716: the launch order of Home. The saved computers are a defaults read (no keychain) and Home shows them at
    /// once; the restore connect of the tab in front runs after the first render, never before it (it may wait for
    /// keychain and Face ID). Returns the restore connect.
    @discardableResult
    public static func openHome(
        registry: OpenSessionRegistry,
        loadServers: () async -> Void,
        seedSnapshot: (RegistrySnapshot) -> Void = { _ in },
        showHome: () -> Void
    ) async -> Task<Void, Never> {
        await registry.start(connectRestored: false)
        LaunchTiming.mark("registry.loaded")
        await loadServers()
        // #720: the restored sessions are in the registry already; seed them so frame 0 has Continue Working.
        seedSnapshot(await registry.snapshot())
        showHome()
        LaunchTiming.mark("home.shown")
        return Task {
            await registry.connectRestored()
            LaunchTiming.mark("restore.connected")
        }
    }
}
