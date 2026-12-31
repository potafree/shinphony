import Foundation
import ScreenUI
import ShinConnect
import ShinKit
import ShinModels
import ShinPairing
import ShinStore

/// Where a Remote screen session was asked for (the permanent GA entry points, §1.4.2).
public enum RemoteScreenEntryPoint: String, CaseIterable, Sendable {
    case homeMenu
    case computerContextMenu
    case terminalMenu
    case serverEditor
}

/// U24 (`remoteScreen.controls.<server>`): per-server Remote Screen control settings (input mode, quality,
/// pointer size, dock, zoom lock), so reopening a computer restores how it was left.
@MainActor
public final class RemoteScreenControlSettingsStore {
    private let defaults: DefaultsStore
    private let receipt: MigrationReceipt

    public init(defaults: DefaultsStore, receipt: MigrationReceipt) {
        self.defaults = defaults
        self.receipt = receipt
    }

    /// The stored settings for `serverID`, or the defaults when nothing (or something unreadable) is stored.
    public func settings(forServer serverID: String) async -> ScreenControlSettings {
        let stored = await defaults.read(DefaultsKeys.remoteScreenControls.key(serverID)).value
        return ScreenControlSettings.decode(stored) ?? ScreenControlSettings()
    }

    public func save(_ settings: ScreenControlSettings, forServer serverID: String) async {
        try? await defaults.write(settings.encode(), to: DefaultsKeys.remoteScreenControls.key(serverID), receipt: receipt)
    }
}

/// Adapts a `ShinConnect.ByteChannel` (e.g. an SSH `openTCPStream` loopback forward) to `ScreenByteTransport`.
public final class ByteChannelScreenTransport: ScreenByteTransport, @unchecked Sendable {
    private let lock = NSLock()
    private let channel: any ByteChannel
    private var pending: [Data] = []
    private var writeTask: Task<Void, Never>?
    /// `true` while a drain loop is live. Set atomically with the `pending.append` in `send(_:)` so two
    /// concurrent senders can never both start a drain loop (`#855` Round 2 P0-1).
    private var draining = false
    private var receiveHandler: (@Sendable (Data) -> Void)?
    private var closeHandler: (@Sendable (String?) -> Void)?
    private var started = false
    private var closed = false
    private var readTask: Task<Void, Never>?

    public init(channel: any ByteChannel) {
        self.channel = channel
    }

    public func start(
        onReceive: @escaping @Sendable (Data) -> Void,
        onClose: @escaping @Sendable (String?) -> Void
    ) {
        let shouldStart: Bool = lock.withLock {
            receiveHandler = onReceive
            closeHandler = onClose
            if closed || started { return false }
            started = true
            return true
        }
        guard shouldStart else {
            if lock.withLock({ closed }) {
                onClose(nil)
            }
            return
        }
        let channel = channel
        let task = Task { [weak self] in
            guard let self else { return }
            do {
                for try await chunk in channel.output {
                    guard !chunk.isEmpty else { continue }
                    let handler = self.lock.withLock { self.closed ? nil : self.receiveHandler }
                    handler?(chunk)
                }
                self.finish(reason: nil)
            } catch {
                self.finish(reason: String(describing: error))
            }
        }
        lock.withLock { readTask = task }
    }

    /// Coalesces a burst of outbound chunks into a single `channel.write` per drain (`#855` P1-2), so 120 Hz
    /// pointer moves never serialise one `await channel.write` per 9-byte packet. Only one drain loop can ever
    /// be live: `draining`, `writeTask` and `pending.append` are mutated in the same critical section.
    public func send(_ data: Data) {
        guard !data.isEmpty else { return }
        lock.withLock {
            guard !closed else { return }
            pending.append(data)
            guard !draining else { return }
            draining = true
            writeTask = Task { [weak self] in await self?.runDrainLoop() }
        }
    }

    public func close() {
        let (activeReadTask, activeWriteTask, handler): (Task<Void, Never>?, Task<Void, Never>?, (@Sendable (String?) -> Void)?) = lock.withLock {
            if closed { return (nil, nil, nil) }
            closed = true
            let r = readTask; readTask = nil
            let w = writeTask
            receiveHandler = nil
            let c = closeHandler
            closeHandler = nil
            return (r, w, c)
        }
        activeReadTask?.cancel()
        let channel = channel
        Task { [weak self] in
            await activeWriteTask?.value
            await self?.flushPendingWrites()
            await channel.close()
        }
        handler?(nil)
    }

    private func finish(reason: String?) {
        let (activeWriteTask, handler): (Task<Void, Never>?, (@Sendable (String?) -> Void)?) = lock.withLock {
            if closed { return (nil, nil) }
            closed = true
            readTask = nil
            receiveHandler = nil
            let w = writeTask
            let c = closeHandler
            closeHandler = nil
            return (w, c)
        }
        let channel = channel
        Task { [weak self] in
            await activeWriteTask?.value
            await self?.flushPendingWrites()
            _ = channel
        }
        handler?(reason)
    }

    /// The single drain loop. Each iteration atomically takes every queued chunk (so there is exactly one
    /// `channel.write` in flight), and only when the queue is empty does it clear `draining`/`writeTask` under
    /// the same lock — so a concurrent `send(_:)` can never miss the restart window.
    private func runDrainLoop() async {
        while true {
            let batch: Data? = lock.withLock {
                guard !pending.isEmpty else {
                    draining = false
                    writeTask = nil
                    return nil
                }
                let joined = pending.reduce(into: Data()) { $0.append($1) }
                pending.removeAll(keepingCapacity: true)
                return joined
            }
            guard let batch else { break }
            do {
                try await channel.write(batch)
            } catch {
                lock.withLock {
                    pending.removeAll(keepingCapacity: true)
                    draining = false
                    writeTask = nil
                }
                failWrite(error)
                break
            }
        }
    }

    /// A write failed: the channel is half-open (the far end is gone but no EOF reached the read side). Close
    /// both directions and tell the session once, so it can reconnect instead of waiting on a dead read.
    private func failWrite(_ error: any Error) {
        let (activeReadTask, handler): (Task<Void, Never>?, (@Sendable (String?) -> Void)?) = lock.withLock {
            if closed { return (nil, nil) }
            closed = true
            let r = readTask; readTask = nil
            receiveHandler = nil
            let c = closeHandler
            closeHandler = nil
            return (r, c)
        }
        guard let handler else { return }
        activeReadTask?.cancel()
        let channel = channel
        Task { await channel.close() }
        handler(String(describing: error))
    }

    /// Drains leftover bytes after the loop has stopped (only called once `writeTask` is awaited).
    private func flushPendingWrites() async {
        while true {
            let batch: Data? = lock.withLock {
                guard !pending.isEmpty else { return nil }
                let joined = pending.reduce(into: Data()) { $0.append($1) }
                pending.removeAll(keepingCapacity: true)
                return joined
            }
            guard let batch else { break }
            try? await channel.write(batch)
        }
    }
}

/// Bridges an ensured SSH `ChainConnection` to `ScreenHostRemoteTransporting` for Hook `screen` / `app`
/// commands and `127.0.0.1:<port>` direct-tcpip forwarding.
public final class ChainScreenHostRemoteTransport: ScreenHostRemoteTransporting, @unchecked Sendable {
    public let connection: any ChainConnection
    public let isWindows: Bool
    public let registryBinary: String?

    public init(
        connection: any ChainConnection,
        isWindows: Bool = false,
        registryBinary: String? = nil
    ) {
        self.connection = connection
        self.isWindows = isWindows
        self.registryBinary = registryBinary
    }

    public func runHookCommand(_ args: [String], stdin: String?) async throws -> String {
        let command = Self.hookCommand(args: args, windows: isWindows, registryBinary: registryBinary)
        return try await execCollectingStdout(command, stdin: stdin)
    }

    public func openLoopbackForward(port: Int) async throws -> any ScreenByteTransport {
        let channel = try await connection.openTCPStream(host: "127.0.0.1", port: port)
        return ByteChannelScreenTransport(channel: channel)
    }

    public func installOrUpdateHookApp(isUpdate: Bool) async throws -> HookAppInstallOutcome {
        let stdout = try await runHookCommand(["app", isUpdate ? "update" : "install", "--json"], stdin: nil)
        return HookAppInstallOutcome.parse(stdout: stdout)
    }

    /// Builds the Hook CLI discovery + exec command matching `hook_screen.dart` (`<state>/cli.json`,
    /// paired binary, newest managed binary, or `{"hook":"none"}`). Token/nonce are never placed in CLI args.
    public static func hookCommand(args: [String], windows: Bool, registryBinary: String?) -> String {
        let hash: String? = if let registryBinary, Self.isHex64(registryBinary) {
            registryBinary
        } else {
            nil
        }
        let words = args.filter(Self.isSafeArgWord).joined(separator: " ")

        if windows {
            let paired: String
            if let hash {
                paired = #"if (-not $b) { foreach ($n in @("shinphony-hook-\#(hash).exe", "agent-\#(hash).exe")) { "#
                    + #"$c = [IO.Path]::Combine($d, $n); if ([IO.File]::Exists($c)) { $b = $c; break } } }; "#
            } else {
                paired = ""
            }
            let script = #"$u = $env:USERPROFILE; if ([string]::IsNullOrEmpty($u)) { $u = [Environment]::GetFolderPath('UserProfile') }; "#
                + #"if ([string]::IsNullOrEmpty($u)) { [Console]::WriteLine('{"hook":"none"}'); exit 0 }; "#
                + #"$env:USERPROFILE = $u; "#
                + #"$d = [IO.Path]::Combine($u, '.shinphony-agent'); $b = $null; "#
                + #"$j = [IO.Path]::Combine($d, 'cli.json'); "#
                + #"if ([IO.File]::Exists($j)) { try { "#
                + #"$m = [regex]::Match([IO.File]::ReadAllText($j), '"path"\s*:\s*"((?:[^"\\]|\\.)*)"'); "#
                + #"if ($m.Success) { $p = [regex]::Unescape($m.Groups[1].Value); "#
                + #"if ($p -and [IO.Path]::IsPathRooted($p) -and "#
                + #"([IO.Path]::GetDirectoryName([IO.Path]::GetFullPath($p)) -ieq [IO.Path]::GetFullPath($d)) -and "#
                + #"[IO.File]::Exists($p)) { $b = $p } } } catch {} }; "#
                + paired
                + #"if (-not $b -and [IO.Directory]::Exists($d)) { try { $f = $null; "#
                + #"foreach ($c in ([IO.DirectoryInfo]$d).EnumerateFiles('*.exe')) { "#
                + #"if (($c.Name -cmatch '^(shinphony-hook-|agent-)[0-9a-f]{64}\.exe$') -and "#
                + #"(-not $f -or $c.LastWriteTimeUtc -gt $f.LastWriteTimeUtc)) { $f = $c } }; "#
                + #"if ($f) { $b = $f.FullName } } catch {} }; "#
                + #"if (-not $b) { [Console]::WriteLine('{"hook":"none"}'); exit 0 }; "#
                + #"$ErrorActionPreference='Continue'; & $b \#(words); exit $LASTEXITCODE"#
            return HookShellSyntax.powerShell(script)
        }

        let paired: String
        if let hash {
            paired = #"[ -n "$b" ] || for c in "$d/shinphony-hook-\#(hash)" "$d/agent-\#(hash)"; do "#
                + #"[ -f "$c" ] && [ -x "$c" ] && { b=$c; break; }; done; "#
        } else {
            paired = ""
        }
        return #"d="$HOME/.shinphony-agent"; b=; "#
            + #"if [ -f "$d/cli.json" ]; then "#
            + #"p=$(sed -n 's/.*"path"[[:space:]]*:[[:space:]]*"\([^"]*\)".*/\1/p' "$d/cli.json" | head -n 1); "#
            + #"case "$p" in "$d"/*/*|*/..|*/..*) ;; "$d"/?*) [ -f "$p" ] && [ -x "$p" ] && b=$p ;; esac; fi; "#
            + paired
            + #"[ -n "$b" ] || { n=$(\#(HookBinary.discoveryCommand)); "#
            + #"for c in "$d/shinphony-hook-$n" "$d/agent-$n"; do "#
            + #"[ -n "$n" ] && [ -f "$c" ] && [ -x "$c" ] && { b=$c; break; }; done; }; "#
            + #"[ -n "$b" ] || { printf '{"hook":"none"}\n'; exit 0; }; "#
            + #"exec "$b" \#(words)"#
    }

    private func execCollectingStdout(_ command: String, stdin: String?, limit: Int = 1024 * 1024) async throws -> String {
        let channel = try await connection.exec(command)
        if let stdin {
            try await channel.write(Data(stdin.utf8))
            await channel.closeInput()
        }
        async let stdoutTask = collectStream(channel.output, limit: limit)
        async let stderrTask = collectStream(channel.errors, limit: limit)
        let stdoutData: Data
        let stderrData: Data?
        do {
            stdoutData = try await stdoutTask
            stderrData = try? await stderrTask
        } catch {
            await channel.close()
            throw error
        }
        _ = await channel.exitStatus()
        await channel.close()
        let stdout = String(decoding: stdoutData, as: UTF8.self)
        if case .oldHook = HookScreenAnswer.parse(stdout: stdout), let stderrData {
            let stderr = String(decoding: stderrData, as: UTF8.self)
            let stateDirError = stderr.split(whereSeparator: \.isNewline).contains { rawLine in
                let line = rawLine.trimmingCharacters(in: .whitespacesAndNewlines)
                return line == "state-dir"
                    || line.range(of: #"^unsafe_state_directory(_[a-z]{1,16})?$"#, options: .regularExpression) != nil
            }
            if stateDirError { return #"{"error":"state-dir"}"# }
        }
        return stdout
    }

    private func collectStream(
        _ stream: AsyncThrowingStream<Data, any Error>,
        limit: Int
    ) async throws -> Data {
        var data = Data()
        for try await chunk in stream {
            if data.count < limit {
                data.append(chunk.prefix(limit - data.count))
            }
        }
        return data
    }

    private static func isHex64(_ value: String) -> Bool {
        value.utf8.count == 64 && value.utf8.allSatisfy { (48...57).contains($0) || (97...102).contains($0) }
    }

    private static func isSafeArgWord(_ value: String) -> Bool {
        !value.isEmpty && value.utf8.allSatisfy { (97...122).contains($0) || $0 == 45 }
    }
}

/// Manages open/pause/resume/close lifecycle of the active Remote Screen session. A live session needs Pro or the
/// trial (D7): `entitlementAllowed` is checked on every open, so no entry point can dial without it.
@MainActor
public final class ScreenSessionLifecycleManager {
    public typealias DialHandler = @Sendable (
        _ server: ServerProfile,
        _ ticket: ScreenHostHandoffTicket?,
        _ maxWidth: Int,
        _ maxHeight: Int
    ) async throws -> ScreenDialEndpoint

    private let entitlementAllowed: @MainActor () -> Bool
    private let dial: DialHandler
    private let clock: (any AppClock)?
    private let makeNetworkMonitor: () -> any ScreenNetworkMonitoring
    private let controlSettings: RemoteScreenControlSettingsStore?

    public private(set) var activeServerID: String?
    public private(set) var activeController: ScreenSessionController?
    /// U24 settings of the open computer (defaults when none are stored or no store is wired).
    public private(set) var activeControlSettings = ScreenControlSettings()

    public init(
        entitlementAllowed: @escaping @MainActor () -> Bool,
        dial: @escaping DialHandler,
        clock: (any AppClock)? = nil,
        networkMonitor: @escaping () -> any ScreenNetworkMonitoring = { NWPathScreenNetworkMonitor() },
        controlSettings: RemoteScreenControlSettingsStore? = nil
    ) {
        self.entitlementAllowed = entitlementAllowed
        self.dial = dial
        self.clock = clock
        self.makeNetworkMonitor = networkMonitor
        self.controlSettings = controlSettings
    }

    /// Opens like `open(...)`, first restoring the computer's U24 settings; the stored quality is applied to the
    /// session before it dials, and `activeControlSettings` hands input mode / pointer size to the view.
    @discardableResult
    public func openRestoringControls(
        server: ServerProfile,
        hostPlatform: String? = "Darwin",
        ticket: ScreenHostHandoffTicket? = nil,
        maxScreenSidePixels: Int = 1704
    ) async -> ScreenSessionController? {
        guard entitlementAllowed() else { return nil }
        let settings = await controlSettings?.settings(forServer: server.id) ?? ScreenControlSettings()
        return open(
            server: server,
            hostPlatform: hostPlatform,
            ticket: ticket,
            maxScreenSidePixels: maxScreenSidePixels,
            settings: settings
        )
    }

    /// Records a change the user made on the open computer and persists it (U24).
    public func updateActiveControlSettings(_ settings: ScreenControlSettings) async {
        guard let serverID = activeServerID else { return }
        let previous = activeControlSettings
        activeControlSettings = settings
        let qualityChanged = previous.preset != settings.preset || previous.resolution != settings.resolution
            || previous.maxMbps != settings.maxMbps
        if qualityChanged, let controller = activeController {
            settings.applyQuality(to: controller)
        }
        await controlSettings?.save(settings, forServer: serverID)
    }

    @discardableResult
    public func open(
        server: ServerProfile,
        hostPlatform: String? = "Darwin",
        ticket: ScreenHostHandoffTicket? = nil,
        maxScreenSidePixels: Int = 1704
    ) -> ScreenSessionController? {
        open(
            server: server,
            hostPlatform: hostPlatform,
            ticket: ticket,
            maxScreenSidePixels: maxScreenSidePixels,
            settings: ScreenControlSettings()
        )
    }

    private func open(
        server: ServerProfile,
        hostPlatform: String?,
        ticket: ScreenHostHandoffTicket?,
        maxScreenSidePixels: Int,
        settings: ScreenControlSettings
    ) -> ScreenSessionController? {
        guard entitlementAllowed() else { return nil }
        closeActive()

        let dialFn = dial
        let maxSide = max(1, maxScreenSidePixels)
        let controller = ScreenSessionController(
            serverName: server.name,
            hostPlatform: hostPlatform,
            maxScreenSidePixels: maxSide,
            clock: clock,
            networkMonitor: makeNetworkMonitor(),
            dialer: {
                try await dialFn(server, ticket, maxSide, maxSide)
            }
        )
        activeServerID = server.id
        activeController = controller
        activeControlSettings = settings
        // Quality first, so the first Settings message after Welcome already carries it.
        settings.applyQuality(to: controller)
        controller.connect()
        return controller
    }

    public func applyLifecyclePhase(_ phase: LifecyclePhase, isVisible: Bool = true) {
        activeController?.applyLifecyclePhase(phase, isVisible: isVisible)
    }

    public func closeActive() {
        let controller = activeController
        activeController = nil
        activeServerID = nil
        activeControlSettings = ScreenControlSettings()
        controller?.close()
    }
}

