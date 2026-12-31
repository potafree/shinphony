import AppCore
import AppWiring
import FilesUI
import Foundation
import GitUI
import ShinConnect
import ShinFiles
import ShinGit
import ShinKit
import ShinModels
import ShinSSH
import ShinStore
import ShinTrace
import ShinVoice
import Sessions
import SettingsUI
import TerminalScreen
import XCTest

@MainActor
private func makeDefaults() async -> (DefaultsStore, MigrationReceipt, InMemoryDefaultsBackend) {
    let backend = InMemoryDefaultsBackend()
    let defaults = DefaultsStore(backend: backend)
    let receipt = await defaults.migrationRead().receipt
    return (defaults, receipt, backend)
}

@MainActor
final class M5WiringTests: XCTestCase {
    // MARK: Voice settings

    func testVoiceSecretsStayInK7KeychainAndPublicSettingsInU19Defaults() async throws {
        let (defaults, receipt, backend) = await makeDefaults()
        let keychainBackend = InMemoryKeychainBackend()
        let keychain = KeychainStore(backend: keychainBackend)
        let model = await M5VoiceWiring.settingsModel(defaults: defaults, keychain: keychain)
        await model.load()
        XCTAssertTrue(model.advanced)
        model.setEngine(.openAiCompatible)
        model.setField(.openAiBase, "https://api.example.test/v1")
        model.setField(.openAiModel, "whisper-1")
        model.setField(.openAiKey, "sk-secret-openai")
        model.setField(.postKey, "sk-secret-post")
        model.setPostEnabled(true)
        let saved = await model.save()
        XCTAssertTrue(saved)

        let snapshot = await backend.snapshot()
        let stored = try XCTUnwrap(snapshot[DefaultsKeys.voiceSettings.storedName])
        guard case let .string(json) = stored else { return XCTFail("voice settings not stored as JSON string") }
        XCTAssertFalse(json.contains("sk-secret-openai"))
        XCTAssertFalse(json.contains("sk-secret-post"))
        XCTAssertTrue(json.contains("openAiCompatible"))

        for (provider, value) in [("openAi", "sk-secret-openai"), ("bailian", ""), ("soniox", ""), ("post", "sk-secret-post")] {
            let key = KeychainKeys.voiceKey(provider: provider)
            let read = try await keychain.read(key)
            if value.isEmpty {
                XCTAssertEqual(read.status, .absent, provider)
            } else {
                XCTAssertEqual(read.value, value, provider)
                let item = await keychainBackend.item(key.id)
                XCTAssertEqual(item?.accessibility, .afterFirstUnlockThisDeviceOnly, provider)
            }
        }

        let loaded = await M5VoiceWiring.loadSettings(defaults: defaults, keychain: keychain)
        XCTAssertEqual(loaded.openAiKey, "sk-secret-openai")
        XCTAssertEqual(loaded.postKey, "sk-secret-post")
        XCTAssertEqual(loaded.engine, .openAiCompatible)
    }

    func testVoiceSettingsModelIsAlwaysAdvanced() async {
        let (defaults, _, _) = await makeDefaults()
        let keychain = KeychainStore(backend: InMemoryKeychainBackend())
        let model = await M5VoiceWiring.settingsModel(defaults: defaults, keychain: keychain)
        XCTAssertTrue(model.advanced)
    }

    func testVoiceInputControllerUsesWiringSettingsAndProGate() async throws {
        let (defaults, _, _) = await makeDefaults()
        let keychain = KeychainStore(backend: InMemoryKeychainBackend())
        try await KeychainStore(backend: InMemoryKeychainBackend()).write("unused", to: KeychainKeys.voiceKey(provider: "openAi"))
        let store = DefaultsVoiceSettingsStore(defaults: defaults, receipt: await defaults.migrationRead().receipt)
        try await store.save(VoiceSettings(
            engine: .openAiCompatible, openAiBaseUrl: "https://api.example.test/v1",
            openAiModel: "model", openAiKey: "sk-key"))
        let recorder = FakeVoiceRecorder()
        let controller = M5VoiceWiring.inputController(
            recorder: recorder, service: VoiceCloudClient(), defaults: defaults, keychain: keychain,
            allowAdvanced: { false })
        do {
            try await controller.begin(hold: true)
            XCTFail("cloud engine must be refused without Pro")
        } catch {
            XCTAssertTrue((error as? VoiceServiceError)?.message.contains("Pro") == true)
        }
        XCTAssertEqual(recorder.starts, 0)
    }

    // MARK: Attachments (U18, Pro gate, SFTP upload backend)

    func testAttachmentQualityUsesU18StoreAndGateRefusesBeforePicker() async {
        let backend = InMemoryDefaultsBackend(values: [
            DefaultsKeys.attachmentQuality.storedName: .string("original"),
        ])
        let defaults = DefaultsStore(backend: backend)
        let receipt = await defaults.migrationRead().receipt
        let quality = await M5AttachmentQualityStore.load(defaults: defaults, receipt: receipt)
        XCTAssertEqual(quality.quality, .original)
        let store = quality.store()
        XCTAssertEqual(store.load(), .original)
        store.save(.smaller)
        await quality.flush()
        let snapshot = await backend.snapshot()
        XCTAssertEqual(snapshot[DefaultsKeys.attachmentQuality.storedName], .string("smaller"))

        var pickerOpened = false
        var uploads = 0
        let flow = TerminalAttachmentFlow(dependencies: TerminalAttachmentFlow.Dependencies(
            requestAccess: { true },
            presentPicker: { _ in pickerOpened = true; return .photos },
            pick: { _ in [] },
            runUpload: { _, _ in uploads += 1; return .failed(detail: "unused") },
            qualityStore: store))
        await flow.attach(root: "/home/example")
        XCTAssertTrue(pickerOpened, "terminalAttachments is free in 1.3.0")
        XCTAssertEqual(uploads, 0)

        var deniedPickerOpened = false
        let deniedFlow = TerminalAttachmentFlow(dependencies: TerminalAttachmentFlow.Dependencies(
            requestAccess: { false },
            presentPicker: { _ in deniedPickerOpened = true; return .photos },
            pick: { _ in [] },
            runUpload: { _, _ in uploads += 1; return .failed(detail: "unused") },
            qualityStore: store))
        await deniedFlow.attach(root: "/home/example")
        XCTAssertFalse(deniedPickerOpened)
        XCTAssertEqual(uploads, 0)
    }

    func testSFTPFileBackendListsRenamesDeletesAndPreviews() async throws {
        let fake = FakeRemoteFileSystem()
        fake.realPaths["/home/example"] = "/home/example"
        fake.directories["/home/example"] = [
            RawDirectoryEntry(name: "README.md", kind: .file, size: 5),
            RawDirectoryEntry(name: "docs", kind: .directory),
        ]
        fake.files["/home/example/README.md"] = Data("hello".utf8)
        let renamed = LockedBox<[String]>([])
        let deleted = LockedBox<[String]>([])
        let created = LockedBox<[String]>([])
        let backend = SFTPFileBackend(
            backend: fake,
            read: { path, _ in fake.files[path] ?? Data() },
            write: { data, path in fake.files[path] = data },
            create: { path in created.update { $0.append(path) }; fake.files[path] = Data() },
            rename: { entry, name in renamed.update { $0.append("\(entry.name)->\(name)") } },
            delete: { entry in deleted.update { $0.append(entry.name) } })

        let listing = try await backend.list("/home/example", includeHidden: false)
        XCTAssertEqual(listing.entries.map { $0.name }, ["docs", "README.md"])
        let file = try XCTUnwrap(listing.entries.first { $0.name == "README.md" })
        try await backend.rename(file, to: "GUIDE.md")
        XCTAssertEqual(renamed.value, ["README.md->GUIDE.md"])
        try await backend.delete(try XCTUnwrap(listing.entries.first { $0.name == "docs" }))
        XCTAssertEqual(deleted.value, ["docs"])

        let preview = FilePreviewModel(backend: backend, directory: "/home/example")
        await preview.open(file)
        XCTAssertEqual(preview.state, FilePreviewModel.State.ready)
        XCTAssertEqual(preview.draft, "hello")
        preview.setDraft("changed")
        await preview.save()
        XCTAssertEqual(fake.files["/home/example/README.md"], Data("changed".utf8))
        await preview.createFile(named: "new.txt")
        XCTAssertEqual(created.value, ["/home/example/new.txt"])
    }

    func testSFTPAttachmentBackendWritesChunksAndRemovesOnCancel() async throws {
        let recorder = AttachmentRecorder()
        let backend = SFTPAttachmentBackend(
            write: { path, chunks, progress in
                var total = 0
                for try await chunk in chunks {
                    total += chunk.count
                    progress(total)
                }
                await recorder.recordWrite(path: path, bytes: total)
            },
            remove: { paths in
                await recorder.recordRemove(paths: paths)
                return []
            })
        let chunks = AsyncThrowingStream<Data, Error> { continuation in
            continuation.yield(Data([1, 2]))
            continuation.yield(Data([3]))
            continuation.finish()
        }
        try await backend.write(remotePath: "/home/example/a.bin", chunks: chunks, progress: { _ in })
        let writes = await recorder.writes
        XCTAssertEqual(writes, ["/home/example/a.bin:3"])
        let left = try await backend.remove(remotePaths: ["/home/example/a.bin"])
        XCTAssertEqual(left, [])
        let removes = await recorder.removes
        XCTAssertEqual(removes, [["/home/example/a.bin"]])
    }

    func testSFTPAttachmentBackendExpandsHomeOnWriteAndRemove() async throws {
        let recorder = AttachmentRecorder()
        let homeCalls = LockedBox<Int>(0)
        func chunks() -> AsyncThrowingStream<Data, Error> {
            AsyncThrowingStream { continuation in
                continuation.yield(Data([1, 2]))
                continuation.finish()
            }
        }
        let backend = SFTPAttachmentBackend(
            write: { path, stream, progress in
                var total = 0
                for try await chunk in stream { total += chunk.count; progress(total) }
                await recorder.recordWrite(path: path, bytes: total)
            },
            remove: { paths in
                await recorder.recordRemove(paths: paths)
                return []
            },
            resolveHome: {
                homeCalls.update { $0 += 1 }
                return "/Users/u"
            })

        try await backend.write(remotePath: "~/shinphony-1.jpg", chunks: chunks(), progress: { _ in })
        try await backend.write(remotePath: "~/sub/a.png", chunks: chunks(), progress: { _ in })
        try await backend.write(remotePath: "/tmp/x", chunks: chunks(), progress: { _ in })
        let leftover = try await backend.remove(remotePaths: ["~/shinphony-1.jpg", "/tmp/x"])

        XCTAssertEqual(leftover, [])
        let writes = await recorder.writes
        XCTAssertEqual(writes, [
            "/Users/u/shinphony-1.jpg:2",
            "/Users/u/sub/a.png:2",
            "/tmp/x:2",
        ])
        let removes = await recorder.removes
        XCTAssertEqual(removes, [["/Users/u/shinphony-1.jpg", "/tmp/x"]])
        XCTAssertEqual(homeCalls.value, 1, "realPath(\".\") resolves at most once per backend instance")

        // An absolute-only backend must never ask for the home directory.
        let absoluteCalls = LockedBox<Int>(0)
        let absoluteOnly = SFTPAttachmentBackend(
            write: { _, stream, _ in for try await _ in stream {} },
            remove: { _ in [] },
            resolveHome: {
                absoluteCalls.update { $0 += 1 }
                return "/Users/u"
            })
        try await absoluteOnly.write(remotePath: "/tmp/x", chunks: chunks(), progress: { _ in })
        _ = try await absoluteOnly.remove(remotePaths: ["/abs/y"])
        XCTAssertEqual(absoluteCalls.value, 0, "absolute paths must not resolve the home directory")
    }

    func testSFTPFileBackendCreateFileAndDirectoryExpandHomeDirectory() async throws {
        let fake = FakeRemoteFileSystem()
        fake.realPaths["."] = "/Users/u"
        let created = LockedBox<[String]>([])
        let backend = SFTPFileBackend(
            backend: fake,
            read: { _, _ in Data() },
            write: { _, _ in },
            create: { _ in },
            rename: { _, _ in },
            delete: { _ in },
            createFileEntry: { name, directory in
                created.update { $0.append("file:\(directory)/\(name)") }
                return RemoteEntry(name: name, path: "\(directory)/\(name)", kind: .file)
            },
            createDirectoryEntry: { name, directory in
                created.update { $0.append("dir:\(directory)/\(name)") }
                return RemoteEntry(name: name, path: "\(directory)/\(name)", kind: .directory)
            })

        _ = try await backend.createFile(named: "a.txt", inDirectory: "~")
        _ = try await backend.createFile(named: "b.txt", inDirectory: "~/sub")
        _ = try await backend.createDirectory(named: "docs", inDirectory: "~")
        _ = try await backend.createDirectory(named: "nested", inDirectory: "~/sub")

        XCTAssertEqual(created.value, [
            "file:/Users/u/a.txt",
            "file:/Users/u/sub/b.txt",
            "dir:/Users/u/docs",
            "dir:/Users/u/sub/nested",
        ])
    }

    // MARK: Git and workspace tools

    func testGitWorkspaceIsFreeAndUsesHandoffRoot() async {
        let service = FakeGitService()
        let free = M5GitWiring.model(
            service: service, root: M5RootHistory.gitRoot(forFilesRoot: "/srv/app", isWindows: false))
        XCTAssertEqual(free.root, "/srv/app")
        await free.loadWorkspace()
        XCTAssertEqual(service.statusCalls, 1)

        let allowed = M5GitWiring.model(
            service: service, root: M5RootHistory.gitRoot(forFilesRoot: #"C:\Users\Example\repo"#, isWindows: true))
        XCTAssertEqual(allowed.root, #"C:\Users\Example\repo"#)
        await allowed.loadWorkspace()
        XCTAssertEqual(service.statusCalls, 2)
    }

    func testPersistentShellChannelRunsGitOverOneSidebandRunner() async throws {
        let channel = FakeSidebandByteChannel()
        let opens = LockedBox<Int>(0)
        let runner = PersistentCommandRunner(open: {
            opens.update { $0 += 1 }
            return ChainPersistentShellChannel(channel: channel)
        }, defaultTimeout: 3)
        let client = GitClient(channel: runner)
        let first = try await client.status(root: "/repo")
        let second = try await client.status(root: "/repo")
        XCTAssertEqual(first.map { $0.path }, ["README.md"])
        XCTAssertEqual(second.map { $0.path }, ["README.md"])
        XCTAssertEqual(opens.value, 1, "one persistent sideband channel serves repeated git commands")
        await runner.close()
    }

    func testFilesGitCoordinatorRoutesFromActiveWorkspace() async {
        let (defaults, receipt, _) = await makeDefaults()
        let history = FilesRootHistory().recording(serverId: "s1", rootPath: "/home/example/app")
        try? await defaults.write(history, to: DefaultsKeys.filesRootHistory, receipt: receipt)
        let server = ServerProfile(
            id: "s1", name: "Studio", host: "studio.example", port: 22, username: "me",
            workspacePath: "/home/example/fallback")
        let session = OpenSession(id: "tab-1", serverID: "s1", title: "shell", status: .connected)
        let coordinator = M5ToolCoordinator(
            frontSession: { session }, servers: { [server] }, defaults: defaults)
        let files = await coordinator.destination(for: .files)
        XCTAssertEqual(files, .files(serverID: "s1", startPath: "/home/example/app"))
        let git = await coordinator.destination(for: .git)
        XCTAssertEqual(git, .git(serverID: "s1", root: "/home/example/app"))
        let terminalDestination = await coordinator.destination(for: .terminal)
        XCTAssertEqual(terminalDestination, .terminal)

        let empty = M5ToolCoordinator(frontSession: { nil }, servers: { [server] }, defaults: defaults)
        let emptyDestination = await empty.destination(for: .files)
        XCTAssertEqual(emptyDestination, .unavailable)
    }

    // MARK: Support diagnostics and server info

    func testSupportDiagnosticsSharesTapTraceAndExports() async throws {
        let diagnostics = SupportDiagnostics(platform: "ios", buildMode: "debug")
        let trace = TapTrace(clock: { Date(timeIntervalSince1970: 1_800_000_000) })
        let wiring = M5SupportWiring(diagnostics: diagnostics, trace: trace)
        wiring.record(.ssh, .connected)
        trace.record(.tapRow, event: "ab12ab12ab12ab12ab12ab12ab12ab12ab12ab12ab12ab12ab12ab12ab12ab12")
        let summary = wiring.summary(window: .all)
        XCTAssertTrue(summary.contains("shinphony-support-v1"))
        XCTAssertTrue(summary.contains("ssh"))
        XCTAssertTrue(summary.contains("connected"))
        XCTAssertTrue(summary.contains("\"steps\" : 1") || summary.contains("\"steps\":1") || summary.contains("\"steps\": 1"))
        let export = try wiring.exportTrace(window: .all)
        XCTAssertTrue(export.contains("ab12ab12ab12ab12ab12ab12ab12ab12ab12ab12ab12ab12ab12ab12ab12ab12"))
        XCTAssertTrue(export.contains("\"layer\""))
    }

    func testServerInfoWiringBuildsTargetAndCollectorParsesMetrics() async throws {
        let deviceKey = "se-p256:0123abcd-0000-4000-8000-00000000beef"
        let server = ServerProfile(
            id: "s1", name: "Studio", host: "studio.example", port: 22, username: "me",
            authMethod: .sshKey, identityKeyId: deviceKey)
        let target = M5ServerInfoWiring.target(for: server)
        XCTAssertEqual(target.id, "s1")
        XCTAssertEqual(target.name, "Studio")
        XCTAssertEqual(target.keyKind, .hardware)
        XCTAssertEqual(target.address, "me@studio.example")

        let output = """
        __SHINTERM_HOST__
        example-host
        __SHINTERM_OS__
        Linux 6.8
        __SHINTERM_UPTIME__
        up 2 days
        __SHINTERM_WORKDIR__
        /home/example
        """
        var calls = 0
        let collector = M5ServerStatusCollector { _, allowAuthorization in
            calls += 1
            XCTAssertTrue(allowAuthorization)
            return output
        }
        let model = M5ServerInfoWiring.model(server: server, collector: collector)
        await model.refreshExplicit()
        XCTAssertEqual(model.status.kind, .online)
        XCTAssertEqual(model.snapshot?.hostname, "example-host")
        XCTAssertEqual(calls, 1)
    }

    // MARK: Overlay lifetime

    func testOverlaysReleaseOwnersAndFlowsOnSessionClose() {
        final class Owner {}
        final class Overlay {
            let action: () -> Void
            init(owner: Owner) {
                action = { [weak owner] in _ = owner }
            }
        }
        var owner: Owner? = Owner()
        weak var weakOwner = owner
        var overlay: Overlay? = Overlay(owner: owner!)
        weak var weakOverlay = overlay
        let store = M5SessionOverlayStore<Overlay>()
        store.put(overlay!, for: "s1")
        owner = nil
        overlay = nil
        XCTAssertNil(weakOwner, "closure keeps its owner weakly")
        XCTAssertNotNil(weakOverlay, "store keeps the active overlay until close")
        store.remove("s1")
        XCTAssertNil(weakOverlay, "closing the session releases its overlay")
        XCTAssertNil(store.overlay(for: "s1"))
    }
}

// MARK: - Fakes

private final class FakeRemoteFileSystem: RemoteDirectoryBackend, TransferBackend, @unchecked Sendable {
    var realPaths: [String: String] = [:]
    var directories: [String: [RawDirectoryEntry]] = [:]
    var files: [String: Data] = [:]

    func realPath(_ path: String) async throws -> String { realPaths[path] ?? path }
    func listRaw(_ path: String) async throws -> [RawDirectoryEntry] { directories[path] ?? [] }
    func remoteFileExists(_ path: String) async throws -> Bool { files[path] != nil }
    func uploadChunks(to path: String, chunks: AsyncThrowingStream<Data, Error>, replaceExisting: Bool,
                      progress: @escaping @Sendable (Int) -> Void) async throws {
        var total = 0
        for try await chunk in chunks { total += chunk.count; progress(total) }
    }
    func downloadChunks(from path: String) async throws -> AsyncThrowingStream<Data, Error> {
        AsyncThrowingStream { continuation in
            if let data = files[path] { continuation.yield(data) }
            continuation.finish()
        }
    }
}

private final class FakeGitService: GitServicing, @unchecked Sendable {
    private let lock = NSLock()
    private var calls = 0
    var statusCalls: Int { lock.withLock { calls } }
    func status(root: String) async throws -> [GitFileChange] {
        lock.withLock { calls += 1 }
        return [GitFileChange(path: "README.md", index: " ", worktree: "M")]
    }
    func diff(root: String, path: String) async throws -> String { "" }
    func history(root: String, page: Int, pageSize: Int) async throws -> [GitCommit] { [] }
    func showCommit(root: String, hash: String) async throws -> String { "" }
    func stage(root: String, path: String) async throws {}
    func unstage(root: String, path: String) async throws {}
}

private actor AttachmentRecorder {
    private(set) var writes: [String] = []
    private(set) var removes: [[String]] = []
    func recordWrite(path: String, bytes: Int) { writes.append("\(path):\(bytes)") }
    func recordRemove(paths: [String]) { removes.append(paths) }
}

private final class FakeSidebandByteChannel: ByteChannel, @unchecked Sendable {
    private let outputStream: AsyncThrowingStream<Data, any Error>
    private let outputContinuation: AsyncThrowingStream<Data, any Error>.Continuation
    private let errorsStream: AsyncThrowingStream<Data, any Error>
    private let errorsContinuation: AsyncThrowingStream<Data, any Error>.Continuation
    private var statusContinuation: CheckedContinuation<Int32?, Never>?
    private let lock = NSLock()

    init() {
        (outputStream, outputContinuation) = AsyncThrowingStream.makeStream(of: Data.self)
        (errorsStream, errorsContinuation) = AsyncThrowingStream.makeStream(of: Data.self)
    }

    var output: AsyncThrowingStream<Data, any Error> { outputStream }
    var errors: AsyncThrowingStream<Data, any Error> { errorsStream }
    func write(_ data: Data) async throws {
        let text = String(decoding: data, as: UTF8.self)
        guard let start = text.range(of: "\\036")?.upperBound,
              let end = text[start...].firstIndex(of: ":") else { return }
        let token = String(text[start..<end])
        outputContinuation.yield(Data(" M README.md\u{0}\n\u{1e}\(token):0\u{1f}\n".utf8))
    }
    func resize(columns: Int, rows: Int) async throws {}
    func closeInput() async {}
    func exitStatus() async -> Int32? {
        await withCheckedContinuation { continuation in
            lock.withLock { statusContinuation = continuation }
        }
    }
    func close() async {
        outputContinuation.finish()
        errorsContinuation.finish()
        let waiter = lock.withLock { () -> CheckedContinuation<Int32?, Never>? in
            let value = statusContinuation
            statusContinuation = nil
            return value
        }
        waiter?.resume(returning: 0)
    }
}

private final class LockedBox<Value>: @unchecked Sendable {
    private let lock = NSLock()
    private var storage: Value
    init(_ value: Value) { storage = value }
    var value: Value { lock.withLock { storage } }
    func update(_ body: (inout Value) -> Void) { lock.withLock { body(&storage) } }
}
