import AppCore
import FilesUI
import Foundation
import GitUI
import SettingsUI
import ShinConnect
import ShinKit
import ShinFiles
import ShinFilesSSH
import ShinGit
import ShinModels
import ShinPlatform
import ShinSSH
import ShinStore
import ShinTrace
import ShinVoice

/// The two Files UI seams over one SFTP connection.
public struct M5FilesBackends {
    public let browser: any FileBrowserBackend
    public let preview: any FilePreviewBackend

    public init(browser: any FileBrowserBackend, preview: any FilePreviewBackend) {
        self.browser = browser
        self.preview = preview
    }
}

/// The M5 composition root's services: workspace tool connections, stores and diagnostics.
@MainActor public final class M5Services {
    public let defaults: DefaultsStore
    public let receipt: MigrationReceipt
    public let keychain: KeychainStore
    public let catalog: any ServerCatalog
    public let connections: M5ToolConnections
    public let support: M5SupportWiring

    public init(
        defaults: DefaultsStore, receipt: MigrationReceipt, keychain: KeychainStore,
        ensurer: any ConnectionEnsurer, catalog: any ServerCatalog,
        diagnostics: SupportDiagnostics, trace: TapTrace
    ) {
        self.defaults = defaults
        self.receipt = receipt
        self.keychain = keychain
        self.catalog = catalog
        support = M5SupportWiring(diagnostics: diagnostics, trace: trace)
        connections = M5ToolConnections(ensurer: ensurer, catalog: catalog)
    }

    public func voiceSettingsModel() async -> VoiceSettingsModel {
        await M5VoiceWiring.settingsModel(defaults: defaults, keychain: keychain)
    }

    public func voiceInputController(
        recorder: any VoiceRecorder = AppleSpeechRecorder(),
        service: any VoiceCloudServing = VoiceCloudClient()
    ) -> VoiceInputController {
        M5VoiceWiring.inputController(
            recorder: recorder, service: service, defaults: defaults, keychain: keychain,
            allowAdvanced: { true })
    }

    public func attachmentQualityStore() async -> M5AttachmentQualityStore {
        await M5AttachmentQualityStore.load(defaults: defaults, receipt: receipt)
    }

    /// One self-healing SFTP tool per computer, shared by its Files browser, previews and terminal link stats.
    private var filesTools: [String: M5SelfHealingTool<M5FilesBundle>] = [:]

    /// The tool's pool id for `serverID`'s Files connection.
    public static let filesTool = "files"

    /// #960: the Files seams over a self-healing SFTP client. The client opens on first use and is replaced when its
    /// channel dies (a roam, a lock-screen wake, an SSH reconnect), so Retry recovers instead of failing forever.
    public func filesBackends(serverID: String) async throws -> M5FilesBackends {
        let connections = self.connections
        let backend = M5ReconnectingFileBackend(tool: filesTool(serverID: serverID)) {
            await connections.transferHold(serverID: serverID)
        }
        return M5FilesBackends(browser: backend, preview: backend)
    }

    public func filesTool(serverID: String) -> M5SelfHealingTool<M5FilesBundle> {
        if let existing = filesTools[serverID] { return existing }
        let connections = self.connections
        let tool = M5SelfHealingTool<M5FilesBundle> { fresh in
            // PW-D2: Files does not pin its transport; every call holds a scoped `.transfer` lease instead.
            let client = try await connections.sftp(serverID: serverID, tool: M5Services.filesTool, fresh: fresh, pin: false)
            return M5FilesBundle.sftp(client)
        }
        filesTools[serverID] = tool
        return tool
    }

    public func readFileBounded(serverID: String, path: String, limit: Int) async throws -> Data {
        // PW-D2: the read holds a scoped `.transfer` lease for its whole length (up to 16 MiB).
        let hold = await connections.transferHold(serverID: serverID)
        do {
            let client = try await connections.sftp(serverID: serverID, tool: "files", pin: false)
            let resolved: String
            if path == "~" || path.hasPrefix("~/") {
                resolved = RemotePath.expandingHome(path, home: try await client.realPath("."))
            } else {
                resolved = path
            }
            let data = try await client.read(resolved, limit: limit)
            await hold?.release()
            return data
        } catch {
            await hold?.release()
            throw error
        }
    }

    public func attachmentBackend(serverID: String) async throws -> SFTPAttachmentBackend {
        let client = try await connections.sftp(serverID: serverID, tool: "attachments")
        return SFTPAttachmentBackend.client(client)
    }

    public func gitModel(serverID: String, root: String) -> GitWorkspaceModel {
        let connections = self.connections
        let runner = M5GitWiring.runner { try await connections.persistentShell(serverID: serverID, tool: "git") }
        let defaults = self.defaults
        let platform: M5GitRemoteClient.PlatformProvider = {
            await ServerPlatformStore.read(serverID: serverID, defaults: defaults).map(M5RemoteShellPlatform.init(platformName:))
        }
        let channel = M5PlatformGitChannel(persistent: runner, platform: platform) { command, timeout in
            try await connections.execResult(serverID: serverID, tool: "git", command: command, timeout: timeout)
        }
        return M5GitWiring.model(channel: channel, root: root)
    }

    public func serverInfoCollector(serverID: String) -> M5ServerStatusCollector {
        let connections = self.connections
        return M5ServerStatusCollector { target, allowAuthorization in
            let intent: ConnectIntent = allowAuthorization ? .interactive : .silent
            return try await connections.echo(
                serverID: serverID, tool: "server-info", command: HardwareStatusSnapshot.command,
                intent: intent, entry: allowAuthorization ? .tap : .poll)
        }
    }

    /// Host Monitor (#884 PR 2A): the live probe over the pooled connection; Tick 0 from a tap may authorize, every
    /// later tick is silent.
    public func hostMonitorCollector(serverID: String) -> M5HostMonitorCollector {
        let connections = self.connections
        let defaults = self.defaults
        let receipt = self.receipt
        return M5HostMonitorCollector(platform: {
            await M5RootHistory.serverPlatform(serverID: serverID, defaults: defaults).map(M5RemoteShellPlatform.init(platformName:))
        }, onDetected: { platform in
            guard platform != .unknown else { return }
            await ServerPlatformStore.record(serverID: serverID, platform: platform.rawValue, defaults: defaults, receipt: receipt)
        }, run: { command, allowAuthorization in
            let intent: ConnectIntent = allowAuthorization ? .interactive : .silent
            return try await connections.echo(
                serverID: serverID, tool: M5HostMonitorWiring.tool, command: command,
                intent: intent, entry: allowAuthorization ? .tap : .poll)
        })
    }
}
