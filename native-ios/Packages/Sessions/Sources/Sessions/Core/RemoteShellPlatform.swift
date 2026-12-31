import Foundation

public struct RemotePlatformCommandResult: Sendable {
    public var exitCode: Int
    public var stdout: String
    public init(exitCode: Int, stdout: String) {
        self.exitCode = exitCode
        self.stdout = stdout
    }
}

public struct RemoteShellCapabilities: Equatable, Sendable {
    public var usesPowerShell: Bool
    public var supportsPosix: Bool
    public var platform: String?

    public init(usesPowerShell: Bool, supportsPosix: Bool, platform: String? = nil) {
        self.usesPowerShell = usesPowerShell
        self.supportsPosix = supportsPosix
        self.platform = platform
    }

    public var nativeWindows: Bool { usesPowerShell }

    public static let posixMarker = "__SHINPHONY_POSIX_SHELL__"
    public static let windowsMarker = "__SHINPHONY_NATIVE_WINDOWS__"
    public static let posixProbeCommand =
        "if [ \"$(printf %s shinphony)\" = shinphony ]; then printf '%s\\n' '\(posixMarker)'; fi"
    public static var windowsProbeCommand: String {
        HcProvider.powerShell(
            "if ([Environment]::OSVersion.Platform -eq [PlatformID]::Win32NT) { [Console]::WriteLine('\(windowsMarker)') }")
    }
}

public struct RemoteShellCapabilitiesDetection: Equatable, Sendable {
    public var capabilities: RemoteShellCapabilities
    public var isDefinite: Bool

    public init(capabilities: RemoteShellCapabilities, isDefinite: Bool) {
        self.capabilities = capabilities
        self.isDefinite = isDefinite
    }
}

public extension RemoteShellCapabilities {
    static func detectWithCertainty(
        run: @Sendable (String) async throws -> RemotePlatformCommandResult
    ) async -> RemoteShellCapabilitiesDetection {
        @Sendable func probe(_ command: String) async -> RemotePlatformCommandResult? {
            try? await run(command)
        }
        async let unameProbe = probe("uname -s")
        async let posixProbe = probe(posixProbeCommand)
        let uname = await unameProbe
        let posixResult = await posixProbe
        let posix = hasMarker(posixResult, posixMarker)
        let platform = uname?.stdout.trimmingCharacters(in: .whitespacesAndNewlines)
        if posix, uname?.exitCode == 0, platform == "Darwin" || platform == "Linux" {
            return RemoteShellCapabilitiesDetection(
                capabilities: RemoteShellCapabilities(
                    usesPowerShell: false, supportsPosix: true, platform: platform),
                isDefinite: true)
        }
        let windowsResult = await probe(windowsProbeCommand)
        let windows = hasMarker(windowsResult, windowsMarker)
        let unixPlatform = uname?.exitCode == 0 && (platform == "Darwin" || platform == "Linux") ? platform : nil
        if posixResult == nil && windowsResult == nil {
            return RemoteShellCapabilitiesDetection(
                capabilities: RemoteShellCapabilities(usesPowerShell: false, supportsPosix: true, platform: unixPlatform),
                isDefinite: unixPlatform != nil)
        }
        let definite = posixResult != nil && windowsResult != nil
        return RemoteShellCapabilitiesDetection(
            capabilities: RemoteShellCapabilities(
                usesPowerShell: windows,
                supportsPosix: posix,
                platform: windows ? "Windows" : unixPlatform),
            isDefinite: definite || unixPlatform != nil)
    }

    static func detect(
        run: @Sendable (String) async throws -> RemotePlatformCommandResult
    ) async -> RemoteShellCapabilities {
        await detectWithCertainty(run: run).capabilities
    }

    static func hasMarker(_ result: RemotePlatformCommandResult?, _ marker: String) -> Bool {
        guard let result, result.exitCode == 0 else { return false }
        return result.stdout
            .components(separatedBy: "\n")
            .map { $0.replacingOccurrences(of: "\r", with: "") }
            .contains { $0.trimmingCharacters(in: .whitespaces) == marker }
    }
}

public actor RemoteShellCapabilitiesCache<Generation: Hashable & Sendable> {
    private struct Entry {
        let generation: Generation
        let capabilities: RemoteShellCapabilities
    }

    private var entries: [String: Entry] = [:]

    public init() {}

    public func capabilities(
        for key: String,
        generation: Generation,
        run: @Sendable (String) async throws -> RemotePlatformCommandResult
    ) async -> RemoteShellCapabilities {
        if let entry = entries[key], entry.generation == generation {
            return entry.capabilities
        }
        let detected = await RemoteShellCapabilities.detectWithCertainty(run: run)
        if detected.isDefinite {
            entries[key] = Entry(generation: generation, capabilities: detected.capabilities)
        }
        return detected.capabilities
    }

    public func cached(for key: String, generation: Generation) -> RemoteShellCapabilities? {
        guard let entry = entries[key], entry.generation == generation else { return nil }
        return entry.capabilities
    }

    public func invalidate(for key: String) {
        entries.removeValue(forKey: key)
    }

    public func keep(only keys: Set<String>) {
        entries = entries.filter { keys.contains($0.key) }
    }
}
