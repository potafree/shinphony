import CryptoKit
import Foundation
import ShinModels

/// The notification relay side the installer needs (NR-64's client implements it). Nothing here sees credentials.
public protocol HookNotificationClient: Sendable {
    var lane: PairingLane { get }
    /// Throws when this phone may not use notifications (not Pro); called before any SSH and before each code use.
    func requirePro() throws
    /// This device's opaque installation profile for `hostId`.
    func installationProfile(_ hostId: String) async throws -> String
    /// A one-use pairing code from the relay.
    func pair(_ hostId: String) async throws -> String
    /// Revokes this phone's relay pairing for `hostId`.
    func revoke(_ hostId: String) async throws
}

/// The privacy facts the installer learns on a reach (NR-68 stores them).
public protocol HookPrivacyStore: Sendable {
    func rememberSupport(_ hostId: String, e2e: Bool) async
    func markLiveActivityLinesApplied(_ hostId: String, _ value: Bool) async
}

/// Where the Hook artifact comes from: the signed release the host downloads itself, or an offline package the
/// phone uploads (protocol tests and hosts without a route to the release server).
public enum HookArtifactSource: Sendable {
    case signedRelease(any HookReleaseCatalog)
    case package(@Sendable (String) async throws -> Data)
}

public enum HookAgentChoice: String, Equatable, Sendable, CaseIterable {
    case auto, codex, claude

    public var label: String {
        switch self {
        case .auto: return "Supported agents"
        case .codex: return "Codex"
        case .claude: return "Claude Code"
        }
    }
}

/// One install, check or reach.
public struct HookInstallRequest: Sendable {
    public var hostId: String
    public var agent: HookAgentChoice
    public var resetPairing: Bool
    /// Read only: status, the durable job and the pairing reach; never downloads, installs or pairs.
    public var checkOnly: Bool
    /// Install or update the Hook only: no relay, no pairing, no agent setup.
    public var helperOnly: Bool
    /// The Hook is already installed (a prerequisite step did it): notifications only, no download or service repair.
    public var helperPrepared: Bool
    public var e2ePublicKey: String?
    public var liveActivityLines: Bool
    public var phone: String?

    public init(hostId: String, agent: HookAgentChoice = .codex, resetPairing: Bool = false, checkOnly: Bool = false,
                helperOnly: Bool = false, helperPrepared: Bool = false, e2ePublicKey: String? = nil,
                liveActivityLines: Bool = false, phone: String? = nil) {
        self.hostId = hostId
        self.agent = agent
        self.resetPairing = resetPairing
        self.checkOnly = checkOnly
        self.helperOnly = helperOnly
        self.helperPrepared = helperPrepared
        self.e2ePublicKey = e2ePublicKey
        self.liveActivityLines = liveActivityLines
        self.phone = phone
    }
}

/// Installs, updates and checks the Hook daemon on a host and pairs notifications (notification_installer.dart,
/// daemon path). The server downloads the signed artifact itself; the phone uploads only an offline package. A
/// pairing code travels on stdin, never in argv. A failed setup step keeps its stage in the host journal (M37).
public struct HookInstaller: Sendable {
    public typealias Progress = @Sendable (String) -> Void
    public typealias Pairings = @Sendable (HostPairingsReport) -> Void
    private let shell: any HookShell
    private let client: any HookNotificationClient
    private let registry: any HookRegistry
    private let privacy: any HookPrivacyStore
    private let source: HookArtifactSource
    private let onPlatform: (@Sendable (String, HookPlatform) async -> Void)?

    public init(shell: any HookShell, client: any HookNotificationClient, registry: any HookRegistry,
                privacy: any HookPrivacyStore, source: HookArtifactSource,
                onPlatform: (@Sendable (String, HookPlatform) async -> Void)? = nil) {
        self.shell = shell
        self.client = client
        self.registry = registry
        self.privacy = privacy
        self.source = source
        self.onPlatform = onPlatform
    }

    private var catalog: (any HookReleaseCatalog)? {
        if case let .signedRelease(catalog) = source { return catalog }
        return nil
    }

    public func install(_ request: HookInstallRequest, progress: Progress? = nil, onPairings: Pairings? = nil) async throws -> String? {
        let journalBox = JournalBox()
        do {
            return try await run(request, retire: nil, progress: progress, onPairings: onPairings, journal: journalBox)
        } catch {
            if let journal = await journalBox.journal {
                try? await journal.update(await journal.phase, state: error is HookInstallError ? "failed" : "unknown")
            }
            throw error
        }
    }

    /// Retires `profiles` on the computer (`pairings --stdin` with `retireProfiles`) and returns the list after it.
    public func retirePairings(hostId: String, profiles: [String], phone: String?) async throws -> HostPairingsReport {
        let box = ReportBox()
        _ = try await run(HookInstallRequest(hostId: hostId, agent: .auto, checkOnly: true, phone: phone), retire: profiles,
                          progress: nil, onPairings: { _ in }, journal: JournalBox(),
                          reportBox: box)
        guard let report = await box.report else { throw HookInstallError("pairings_unavailable") }
        return report
    }

    // MARK: - The steps

    private func run(_ request: HookInstallRequest, retire: [String]?, progress: Progress?, onPairings: Pairings?,
                     journal journalBox: JournalBox, reportBox: ReportBox? = nil) async throws -> String? {
        if !request.helperOnly { try client.requirePro() }
        let hostId = request.hostId
        let useInstalled = request.checkOnly || request.helperPrepared
        progress?("Detecting the SSH host…")
        var probe = try await shell.run(HookShellSyntax.posixPlatformProbe, input: nil)
        if probe.code != 0 { probe = try await shell.run(HookShellSyntax.windowsPlatformProbe, input: nil) }
        guard probe.code == 0 else { throw HookInstallError("unsupported_platform") }
        let platform = try HookPlatform.parse(probe.output)
        await onPlatform?(hostId, platform)
        let digest = HookDistribution.hex(SHA256.hash(data: Data(hostId.utf8)))
        let journal = HookInstallProgress(shell: shell, platform: platform, key: String(digest.prefix(24)))
        let installProgress = request.checkOnly ? await journal.read() : nil
        if let installProgress, installProgress.hasPrefix("Installation in progress:") { return installProgress }
        func stage(_ phase: String) async throws {
            progress?(HookInstallProgress.labels[phase]!)
            try await journal.update(phase)
        }

        var bytes: Data?
        var target: HookReleaseTarget?
        let hash: String
        if useInstalled {
            guard let binary = await registry.read(hostId)?.binary, HookRelease.isHash(binary) else {
                if let installProgress { return installProgress }
                throw HookInstallError("service_not_configured")
            }
            hash = binary
        } else if let catalog {
            progress?("Checking the signed release on the server…")
            let manifest = try await shell.run(HookShellSyntax.manifestDownload(windows: platform.windows), input: nil)
            // Only a transport failure lets the phone fetch the manifest; a bad signature, expiry or rollback is fatal.
            let verified = try await catalog.prepare(platform.target, manifestBytes: manifest.code == 0 ? Data(manifest.output.utf8) : nil)
            target = verified
            hash = verified.sha256
        } else if case let .package(load) = source {
            let package = try await load(platform.target)
            bytes = package
            hash = HookDistribution.hex(SHA256.hash(data: package))
        } else {
            throw HookInstallError("legacy_helper_retired")
        }

        let exe = platform.windows ? ".exe" : ""
        let dir = platform.directory
        let stateDir = platform.stateDirectory
        var executable = "\(dir)/notifier-\(hash)\(exe)"
        let q = HookShellSyntax.quote, ps = HookShellSyntax.psQuote
        let runner = try HookShellCommandRunner(shell: shell, binary: hash, platform: platform)
        let commandFor: @Sendable ([String], String) throws -> String = { args, executable in
            if useInstalled { return try runner.commandLine(args) }
            let all = ["--state-dir", stateDir, "--credentials-dir", dir] + args
            return platform.windows
                ? HookShellSyntax.powerShell("& \(ps(executable)) \(all.map(ps).joined(separator: " ")); exit $LASTEXITCODE")
                : "\(q(executable)) \(all.map(q).joined(separator: " "))"
        }
        let shell = self.shell
        let invokeAt: @Sendable ([String], String?, String) async throws -> [String: JSONValue] = { args, input, executable in
            let result = try await shell.run(try commandFor(args, executable), input: input)
            guard result.code == 0 else {
                let word = result.error.components(separatedBy: CharacterSet(charactersIn: "\r\n"))
                    .map { $0.trimmingCharacters(in: .whitespaces) }
                    .first { $0.range(of: "^[a-z][a-z0-9_]{0,79}$", options: .regularExpression) != nil }
                let printed = (try? JSONValue(parsingJSON: result.output))?.objectValue.flatMap(HookErrorOutput.code)
                throw HookInstallError(word ?? printed ?? "remote_operation_failed")
            }
            guard let object = (try? JSONValue(parsingJSON: result.output))?.objectValue else {
                throw HookInstallError("invalid_remote_response")
            }
            return object
        }

        if !useInstalled {
            progress?("Preparing Shinphony Hook…")
            let statCmd = platform.os == "darwin" ? "stat -f" : "stat -c"
            let mode = platform.os == "darwin" ? "%Lp" : "%a"
            let prepare = platform.windows
                ? HookShellSyntax.powerShell(WindowsPrivateACL.directory(dir))
                : "umask 077; d=\(q(dir)); if [ ! -e \"$d\" ]; then mkdir \"$d\" || exit 1; fi; test -d \"$d\" && test ! -L \"$d\" && test \"$(\(statCmd) \(mode) \"$d\")\" = 700 && test \"$(\(statCmd) %u \"$d\")\" = \"$(id -u)\""
            let prepared = try await shell.run(prepare, input: nil)
            if prepared.code != 0 {
                let specific = platform.windows
                    ? prepared.error.replacingOccurrences(of: "\r", with: "").split(separator: "\n").map(String.init)
                        .first { $0.range(of: "^unsafe_remote_path_[a-z]+$", options: .regularExpression) != nil }
                    : nil
                throw HookInstallError(specific ?? "unsafe_remote_path")
            }
            try await journal.start()
            await journalBox.set(journal)
            func verify(_ path: String) -> String {
                platform.windows
                    ? HookShellSyntax.powerShell("if (!(Test-Path -LiteralPath \(ps(path)) -PathType Leaf)) {exit 1}; if ((Get-Item -Force -LiteralPath \(ps(path))).Attributes -band [IO.FileAttributes]::ReparsePoint) {exit 1}; if ((Get-FileHash -Algorithm SHA256 -LiteralPath \(ps(path))).Hash.ToLower() -ne '\(hash)') {exit 1}")
                    : "test -f \(q(path)) && test ! -L \(q(path)) && test \"$( \(platform.os == "darwin" ? "shasum -a 256" : "sha256sum") \(q(path)) | cut -d \" \" -f 1)\" = \"\(hash)\" && chmod 700 \(q(path))"
            }
            var installedAgent = "\(stateDir)/shinphony-hook-\(hash)\(exe)"
            var installed = (try await shell.run(verify(installedAgent), input: nil)).code == 0
            if !installed {
                installedAgent = "\(stateDir)/agent-\(hash)\(exe)"
                installed = (try await shell.run(verify(installedAgent), input: nil)).code == 0
            }
            if installed {
                executable = installedAgent
            } else if (try await shell.run(verify(executable), input: nil)).code != 0 {
                // Never reuse an old partial file: each attempt owns a random staging name, and only a verified,
                // closed file is published under the executable name.
                executable = "\(dir)/notifier-\(hash)-\(Self.randomHex(16))\(exe)"
                let staging = executable + ".part"
                let removeStaging = platform.windows
                    ? HookShellSyntax.powerShell("Remove-Item -Force -ErrorAction SilentlyContinue -LiteralPath \(ps(staging))")
                    : "rm -f \(q(staging))"
                do {
                    var downloaded = false
                    if let target {
                        try await stage("downloading")
                        let url = target.url.absoluteString
                        let download = platform.windows
                            ? HookShellSyntax.powerShell(WindowsPrivateACL.createFile(staging) + "curl.exe --fail --silent --show-error --proto '=https' --connect-timeout 15 --max-time 210 --max-filesize \(target.length) --output \(ps(staging)) \(ps(url)); exit $LASTEXITCODE")
                            : "SHINPHONY_DOWNLOAD=1; umask 077; (set -C; : > \(q(staging))) || exit 73; curl --fail --silent --show-error --proto '=https' --connect-timeout 15 --max-time 210 --max-filesize \(target.length) --output \(q(staging)) \(q(url))"
                        let result = try await shell.run(download, input: nil)
                        if result.code == 73 { throw HookInstallError("unsafe_remote_path") }
                        if result.code == 63 { throw HookInstallError("artifact_mismatch") }
                        guard result.code == 0 else {
                            _ = try? await shell.run(removeStaging, input: nil)
                            throw HookInstallError("host_download_failed")
                        }
                        downloaded = true
                    }
                    if !downloaded, let bytes {
                        try await stage("uploading")
                        try await shell.upload(staging, bytes)
                        if platform.windows,
                           (try await shell.run(HookShellSyntax.powerShell(WindowsPrivateACL.sealFile(staging)), input: nil)).code != 0 {
                            throw HookInstallError("unsafe_remote_path")
                        }
                    }
                    try await stage("verifying")
                    guard (try await shell.run(verify(staging), input: nil)).code == 0 else { throw HookInstallError("artifact_mismatch") }
                    let publish = platform.windows
                        ? HookShellSyntax.powerShell("[IO.File]::Move(\(ps(staging)), \(ps(executable)))")
                        : "mv -n \(q(staging)) \(q(executable))"
                    guard (try await shell.run(publish, input: nil)).code == 0,
                          (try await shell.run(verify(executable), input: nil)).code == 0
                    else { throw HookInstallError("artifact_publish_failed") }
                } catch {
                    _ = try? await shell.run(removeStaging, input: nil)
                    throw error
                }
                _ = try? await shell.run(removeStaging, input: nil)
            }
        }
        let installedExecutable = executable
        let invoke: @Sendable ([String], String?) async throws -> [String: JSONValue] = { args, input in
            try await invokeAt(args, input, installedExecutable)
        }

        let profile = request.helperOnly
            ? (await registry.read(hostId)).map { $0.profile.isEmpty ? "helper" : $0.profile } ?? "helper"
            : try await client.installationProfile(hostId)
        if !request.checkOnly && !request.helperPrepared {
            try await stage("installing")
            guard try await invoke(["ensure-service"], nil)["installed"] == .bool(true) else {
                throw HookInstallError("service_not_ready")
            }
        }
        var status: [String: JSONValue]
        do {
            status = try await invoke(["status"], nil)
        } catch let error as HookInstallError where error.code == "service_unavailable" && !request.checkOnly && !request.helperPrepared {
            progress?("Starting the background notification service…")
            guard try await invoke(["install-service"], nil)["installed"] == .bool(true) else {
                throw HookInstallError("service_not_ready")
            }
            status = try await invoke(["status"], nil)
        }
        guard status["apiVersion"] == .int(2), status["setupJobs"] == .bool(true) else {
            throw HookInstallError("daemon_upgrade_required")
        }

        // This computer's pairings for the sheet. Listing is best effort; a retire is the user's action and reports.
        func pairings(afterNewPairing: Bool, retire: [String]? = nil) async throws {
            guard let onPairings else { return }
            var input: [String: JSONValue] = [:]
            if let phone = request.phone { input["phone"] = .string(phone) }
            if let retire { input["retireProfiles"] = .array(retire.map(JSONValue.string)) }
            let out: [String: JSONValue]
            do {
                out = try await invoke(["pairings", "--stdin"], PairJSON.encode(.object(input)))
            } catch let error as HookInstallError {
                if retire != nil { throw error }
                return
            }
            let report = HostPairingsReport.parse(out, hostId: hostId, ownProfile: profile, afterNewPairing: afterNewPairing)
            if report == nil, retire != nil { throw HookInstallError("invalid_remote_response") }
            if let report {
                await reportBox?.set(report)
                onPairings(report)
            }
        }

        if let retire {
            try await pairings(afterNewPairing: false, retire: retire)
            return nil
        }
        if !request.helperOnly {
            // One reach: a changed Live Activity choice arrives here, and a paired host says whether it is private.
            let synced = await syncPairingChoice(request, profile: profile, invoke: invoke)
            if request.checkOnly, case .bool? = synced?["phoneTagged"] { try await pairings(afterNewPairing: false) }
        }
        if !request.checkOnly && !request.helperPrepared && !request.helperOnly, let policy = await catalog?.updatePolicy {
            _ = try await invoke(["configure-updates"], PairJSON.encode(policy))
        } else if let catalog, status["updatesConfigured"] != .bool(true) {
            await configureMissingUpdates(catalog, platform: platform, invoke: invoke)
        }
        let platformName = platform.windows ? "windows" : "posix"
        let running = HookBinary.binary(fromPath: status["executable"]) ?? hash

        if request.helperOnly {
            if let expected = await catalog?.releaseSequence {
                guard case let .int(sequence)? = status["releaseSequence"], sequence >= expected else {
                    throw HookInstallError("helper_update_not_running")
                }
            }
            let previous = await registry.read(hostId)
            try await registry.save(hostId, HookRegistryRow(binary: running, profile: profile, platform: platformName,
                                                            revoked: previous?.revoked ?? false))
            try await journal.update("accepted", state: "accepted")
            return "Helper ready"
        }
        if request.checkOnly {
            return try await checkMessage(status: status, profile: profile, agent: request.agent,
                                          installProgress: installProgress, invoke: invoke)
        }

        let pairing: [String: JSONValue] = ["profile": .string(profile), "lane": .string(client.lane.rawValue),
                                            "hostId": .string(hostId)]
        try await stage("pairing")
        if request.resetPairing {
            try client.requirePro()
            progress?("Revoking the previous pairing for this phone…")
            try await client.revoke(hostId)
            guard try await invoke(["reset-profile"], PairJSON.encode(.object(pairing)))["reset"] == .bool(true) else {
                throw HookInstallError("pairing_recovery_failed")
            }
        }
        let paired = try await invoke(["pairing-status"], PairJSON.encode(.object(pairing)))
        guard case let .bool(isPaired)? = paired["paired"] else { throw HookInstallError("invalid_remote_response") }
        let tagsKnown: Bool = { if case .bool? = paired["phoneTagged"] { return true } else { return false } }()
        if !isPaired {
            try client.requirePro()
            let code = try await client.pair(hostId)
            try client.requirePro()
            func pairWith(_ publicKey: String?) async throws -> [String: JSONValue] {
                var body = pairing
                body["code"] = .string(code)
                body["liveActivityLines"] = .bool(request.liveActivityLines)
                if let publicKey { body["e2e"] = .object(["v": .int(1), "pub": .string(publicKey)]) }
                // Only a Hook that knows tags: an older one rejects the field.
                if let phone = request.phone, tagsKnown { body["phone"] = .string(phone) }
                return try await invoke(["pair"], PairJSON.encode(.object(body)))
            }
            let supportsKey: Bool? = { if case let .bool(value)? = paired["e2eSupported"] { return value } else { return nil } }()
            var keySent = supportsKey == false ? nil : request.e2ePublicKey
            if supportsKey == false, request.e2ePublicKey != nil { await privacy.rememberSupport(hostId, e2e: false) }
            var result: [String: JSONValue]
            do {
                result = try await pairWith(keySent)
            } catch let error as HookInstallError where keySent != nil && error.code == "invalid_pairing" {
                // A Hook older than the e2e field rejects it before consuming the one-use code.
                result = try await pairWith(nil)
                keySent = nil
                await privacy.rememberSupport(hostId, e2e: false)
            }
            guard result["paired"] == .bool(true) else { throw HookInstallError("pairing_needs_reconciliation") }
            if keySent != nil { await privacy.rememberSupport(hostId, e2e: true) }
            await privacy.markLiveActivityLinesApplied(hostId, request.liveActivityLines)
        }
        if tagsKnown { try await pairings(afterNewPairing: !isPaired) }
        try client.requirePro()
        let jobId = Self.randomHex(16)
        var setup = pairing
        setup["jobId"] = .string(jobId)
        setup["agent"] = .string(request.agent.rawValue)
        let job = try await invoke(["setup"], PairJSON.encode(.object(setup)))
        guard job["jobId"] == .string(jobId), case let .string(state)? = job["state"],
              ["queued", "running", "succeeded"].contains(state)
        else { throw HookInstallError("invalid_remote_response") }
        try await registry.save(hostId, HookRegistryRow(binary: running, profile: profile, platform: platformName))
        try await journal.update("accepted", state: "accepted")
        return "The server has accepted \(request.agent.label) setup. You can leave this page or disconnect SSH. Use “Check host setup” to see the result. Setup does not send a task-completed notification. Delivery is not yet verified."
    }

    /// The read-only reach: the durable job, the update state, never "delivered" (R11: a running daemon is not a
    /// paired, delivering notification path).
    private func checkMessage(status: [String: JSONValue], profile: String, agent: HookAgentChoice, installProgress: String?,
                              invoke: @Sendable ([String], String?) async throws -> [String: JSONValue]) async throws -> String {
        let previousAttempt = installProgress.map { "\n\($0)" } ?? ""
        let updateLabels = ["checking": "Checking for a signed update", "downloading": "Downloading an update on the server",
                            "verifying": "Verifying the update", "applying": "Installing the update",
                            "healthy": "Service is up to date", "failed": "Update failed; check the current service"]
        var updateText = ""
        if case let .object(update)? = status["update"], case let .string(state)? = update["state"], let label = updateLabels[state] {
            var stale = false
            if case let .int(sequence)? = update["sequence"], case let .int(running)? = status["releaseSequence"] {
                stale = sequence <= running && state != "healthy"
            }
            if !stale { updateText = "\nAutomatic update: \(label)\(update["stale"] == .bool(true) ? " (status needs confirmation)" : "")." }
        }
        let job = try await invoke(["setup-latest", profile], nil)
        let labels = ["not_started": "No setup requested yet", "queued": "Setup queued on the server",
                      "running": "Setup is running on the server",
                      "succeeded": "Setup complete. Start a new agent session and accept any hook trust prompt",
                      "failed": "Setup failed", "interrupted": "Setup was interrupted; check and retry"]
        guard case let .string(state)? = job["state"], let label = labels[state] else {
            throw HookInstallError("invalid_remote_response")
        }
        var code: String?
        if case let .string(value)? = job["code"], value.range(of: "^[a-z_]{1,80}$", options: .regularExpression) != nil { code = value }
        if state == "failed" || state == "interrupted" { throw HookInstallError(code ?? "setup_failed") }
        let footer = "\nThe local service is running. Notification delivery is not verified.\(updateText)\(previousAttempt)"
        let jobAgent = job["agent"]
        if state == "succeeded", jobAgent == .string("codex") || (jobAgent == nil && agent == .codex) {
            let diagnostic = (try? await invoke(["diagnose-codex"], nil)) ?? [:]
            return codexBackendGuidance(diagnostic) + footer
        }
        return label + (code.map { "\n\($0)" } ?? "") + footer
    }

    /// Pairing-status is the "next reach" for the privacy choices: an existing pairing becomes private in place, a
    /// changed Live Activity choice is sent, and an untagged pairing gets the phone tag — all without a code. A
    /// failure is retried on the next reach. Returns the status, or nil when it could not be read.
    private func syncPairingChoice(_ request: HookInstallRequest, profile: String,
                                   invoke: @Sendable ([String], String?) async throws -> [String: JSONValue]) async -> [String: JSONValue]? {
        let hostId = request.hostId
        let pairing: [String: JSONValue] = ["profile": .string(profile), "lane": .string(client.lane.rawValue),
                                            "hostId": .string(hostId)]
        guard let status = try? await invoke(["pairing-status"], PairJSON.encode(.object(pairing))) else { return nil }
        let e2eSupported: Bool? = { if case let .bool(value)? = status["e2eSupported"] { return value } else { return nil } }()
        if e2eSupported != true { await privacy.rememberSupport(hostId, e2e: false) }
        guard status["paired"] == .bool(true) else { return status }
        let isPrivate = status["private"] == .bool(true)
        if e2eSupported == true, isPrivate { await privacy.rememberSupport(hostId, e2e: true) }
        let reportedLines: Bool? = { if case let .bool(value)? = status["liveActivityLines"] { return value } else { return nil } }()
        let needsKey = e2eSupported == true && !isPrivate && request.e2ePublicKey != nil
        let needsLines = reportedLines != nil && reportedLines != request.liveActivityLines
        let tagsKnown: Bool = { if case .bool? = status["phoneTagged"] { return true } else { return false } }()
        let needsPhone = request.phone != nil && status["phoneTagged"] == .bool(false)
        guard needsKey || needsLines || needsPhone else {
            if reportedLines != nil { await privacy.markLiveActivityLinesApplied(hostId, request.liveActivityLines) }
            return status
        }
        var body = pairing
        if needsKey, let key = request.e2ePublicKey { body["e2e"] = .object(["v": .int(1), "pub": .string(key)]) }
        if needsLines { body["liveActivityLines"] = .bool(request.liveActivityLines) }
        if let phone = request.phone, tagsKnown { body["phone"] = .string(phone) }
        if let updated = try? await invoke(["pair"], PairJSON.encode(.object(body))) {
            // Read the resulting state, never the `updated` list.
            if case let .bool(value)? = updated["private"] { await privacy.rememberSupport(hostId, e2e: value) }
            if updated["liveActivityLines"] == .bool(request.liveActivityLines) {
                await privacy.markLiveActivityLinesApplied(hostId, request.liveActivityLines)
            }
        }
        return status
    }

    /// Writes the signed update policy only to a Hook that does not report it configured; never fails the caller.
    private func configureMissingUpdates(_ catalog: any HookReleaseCatalog, platform: HookPlatform,
                                         invoke: @Sendable ([String], String?) async throws -> [String: JSONValue]) async {
        do {
            if await catalog.updatePolicy == nil { _ = try await catalog.prepare(platform.target, manifestBytes: nil) }
            guard let policy = await catalog.updatePolicy else { return }
            _ = try await invoke(["configure-updates"], PairJSON.encode(policy))
        } catch {
            return
        }
    }

    static func randomHex(_ count: Int) -> String {
        var generator = SystemRandomNumberGenerator()
        return (0..<count).map { _ in String(format: "%02x", UInt8.random(in: 0...255, using: &generator)) }.joined()
    }
}

/// The journal of the attempt in flight, so a failure can mark its stage (M37).
private actor JournalBox {
    var journal: HookInstallProgress?
    func set(_ value: HookInstallProgress) { journal = value }
}

private actor ReportBox {
    var report: HostPairingsReport?
    func set(_ value: HostPairingsReport) { report = value }
}

/// Copy for the Windows folder failures the installer reports by code.
public func hookUnsafePathMessage(_ code: String) -> String {
    switch code {
    case "unsafe_remote_path_owner":
        return "The Hook folder (.shinphony-notify) on this computer belongs to another account, so Shinphony did not change it. Give it back to your account, then retry."
    case "unsafe_remote_path_reparse":
        return "The Hook folder (.shinphony-notify) on this computer is a link or junction, so Shinphony did not use it. Replace it with a normal folder, then retry."
    case "unsafe_remote_path_acl":
        return "Other accounts can open the Hook folder (.shinphony-notify) on this computer, and its permissions could not be repaired. Run the setup from an account that owns the folder, then retry."
    case "unsafe_remote_path_type":
        return "The Hook folder path (.shinphony-notify) on this computer is not a folder. Remove or rename that file, then retry."
    default:
        return "The remote installation directory does not have safe permissions. No agent configuration was changed."
    }
}
