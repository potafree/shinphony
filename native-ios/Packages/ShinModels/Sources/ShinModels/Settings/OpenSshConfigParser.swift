import Foundation

public struct OpenSshJumpHost: Equatable, Sendable {
    public var host: String
    public var port: Int
    public var username: String?

    public init(host: String, port: Int = 22, username: String? = nil) {
        self.host = host
        self.port = port
        self.username = username
    }

    public func normalized() -> OpenSshJumpHost {
        return OpenSshJumpHost(
            host: host.trimmingCharacters(in: .whitespacesAndNewlines),
            port: min(max(port, 1), 65535),
            username: Self.blankToNull(username)
        )
    }

    public var displayAddress: String {
        let normalized = normalized()
        let userPrefix = normalized.username.map { "\($0)@" } ?? ""
        let formattedHost = Self.formatHost(normalized.host)
        return normalized.port == 22 ? "\(userPrefix)\(formattedHost)" : "\(userPrefix)\(formattedHost):\(normalized.port)"
    }

    static func blankToNull(_ value: String?) -> String? {
        guard let value else { return nil }
        let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? nil : trimmed
    }

    static func formatHost(_ host: String) -> String {
        if host.contains(":") && !host.hasPrefix("[") {
            return "[\(host)]"
        }
        return host
    }
}

public struct OpenSshHostConfig: Equatable, Sendable {
    public var name: String
    public var host: String
    public var username: String
    public var port: Int
    public var identityFile: String?
    public var workspacePath: String?
    public var jumpChain: [OpenSshJumpHost]
    public var usesIdentityFile: Bool

    public init(
        name: String,
        host: String,
        username: String,
        port: Int = 22,
        identityFile: String? = nil,
        workspacePath: String? = nil,
        jumpChain: [OpenSshJumpHost] = [],
        usesIdentityFile: Bool = false
    ) {
        self.name = name
        self.host = host
        self.username = username
        self.port = port
        self.identityFile = identityFile
        self.workspacePath = workspacePath
        self.jumpChain = jumpChain
        self.usesIdentityFile = usesIdentityFile
    }
}

public enum OpenSshConfigParser {
    public static func parse(_ text: String, defaultUsername: String? = nil) -> [OpenSshHostConfig] {
        let localUser = defaultUsername ?? defaultSshUsername()
        var servers: [OpenSshHostConfig] = []
        var current: ServerDraft?

        for rawLine in text.components(separatedBy: CharacterSet(charactersIn: "\n")) {
            let line = rawLine.hasSuffix("\r") ? String(rawLine.dropLast()) : rawLine
            let tokens = parseTokens(line)
            if tokens.isEmpty { continue }
            let (rawKey, valueTokens) = splitKeywordValue(tokens)
            let key = rawKey.lowercased()
            let value = valueTokens.joined(separator: " ").trimmingCharacters(in: .whitespacesAndNewlines)

            if key == "host" {
                if let current {
                    servers.append(contentsOf: current.toProfiles(defaultUsername: localUser))
                }
                let aliases = concreteHostAliases(valueTokens)
                current = aliases.isEmpty ? nil : ServerDraft(aliases: aliases, username: localUser)
                continue
            }

            guard var draft = current else { continue }
            switch key {
            case "hostname":
                draft.host = value
                draft.hostNameExplicit = true
            case "user":
                draft.username = value
            case "port":
                draft.port = Int(value) ?? draft.port
            case "identityfile":
                draft.identityFile = value
                draft.usesIdentityFile = true
            case "proxyjump":
                draft.jumpChain = parseProxyJump(value)
            case "remotecommand":
                draft.workspacePath = workspacePathFromRemoteCommand(valueTokens) ?? draft.workspacePath
            default:
                break
            }
            current = draft
        }

        if let current {
            servers.append(contentsOf: current.toProfiles(defaultUsername: localUser))
        }
        return servers
    }

    public static func parseProxyJump(_ value: String) -> [OpenSshJumpHost] {
        let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty || trimmed.lowercased() == "none" { return [] }
        return trimmed.split(separator: ",", omittingEmptySubsequences: false).compactMap { parseJump(String($0)) }
    }

    public static func formatProxyJump(_ jumpChain: [OpenSshJumpHost]) -> String {
        return jumpChain.map { $0.normalized().displayAddress }.joined(separator: ", ")
    }

    public static func resolveLocalIdentityFilePath(
        _ path: String,
        environment: [String: String],
        isWindows: Bool,
        host: String? = nil,
        port: Int? = nil,
        username: String? = nil,
        hostAlias: String? = nil
    ) -> String {
        let trimmed = unquote(path.trimmingCharacters(in: .whitespacesAndNewlines))
        if trimmed.isEmpty { return trimmed }
        let home = homeDirectory(environment, isWindows: isWindows)
        let expanded = expandIdentityTokens(
            trimmed,
            environment: environment,
            home: home,
            host: host,
            port: port,
            username: username,
            hostAlias: hostAlias
        )
        guard let home, !home.isEmpty else { return expanded }
        if expanded == "~" { return home }
        if expanded.hasPrefix("~/") || expanded.hasPrefix("~\\") {
            return joinHome(home, String(expanded.dropFirst(2)), isWindows: isWindows)
        }
        if expanded.hasPrefix("${HOME}/") || expanded.hasPrefix("${HOME}\\") {
            return joinHome(home, String(expanded.dropFirst(8)), isWindows: isWindows)
        }
        if expanded.hasPrefix("$HOME/") || expanded.hasPrefix("$HOME\\") {
            return joinHome(home, String(expanded.dropFirst(6)), isWindows: isWindows)
        }
        if isWindows {
            let userProfile = environment["USERPROFILE"]?.trimmingCharacters(in: .whitespacesAndNewlines)
            let lower = expanded.lowercased()
            let token = "%userprofile%"
            if let userProfile, !userProfile.isEmpty, lower.hasPrefix(token) {
                let rest = String(expanded.dropFirst(token.count))
                if rest.isEmpty { return userProfile }
                if rest.hasPrefix("/") || rest.hasPrefix("\\") {
                    return joinHome(userProfile, String(rest.dropFirst()), isWindows: true)
                }
            }
        }
        return expanded
    }

    static func defaultSshUsername() -> String {
        let environment = ProcessInfo.processInfo.environment
        let raw = environment["USER"] ?? environment["USERNAME"] ?? ""
        return raw.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private struct ServerDraft {
        var aliases: [String]
        var host: String
        var hostNameExplicit: Bool = false
        var port: Int = 22
        var username: String
        var usesIdentityFile: Bool = false
        var identityFile: String?
        var workspacePath: String?
        var jumpChain: [OpenSshJumpHost] = []

        init(aliases: [String], username: String) {
            self.aliases = aliases
            self.host = aliases.first ?? ""
            self.username = username
        }

        func toProfiles(defaultUsername: String) -> [OpenSshHostConfig] {
            let effectiveUsername = username.trimmingCharacters(in: .whitespacesAndNewlines)
            if aliases.isEmpty
                || host.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                || effectiveUsername.isEmpty
                || port < 1 || port > 65535 {
                return []
            }
            return aliases.compactMap { alias in
                let trimmedAlias = alias.trimmingCharacters(in: .whitespacesAndNewlines)
                if trimmedAlias.isEmpty { return nil }
                return OpenSshHostConfig(
                    name: trimmedAlias,
                    host: hostNameExplicit ? host.trimmingCharacters(in: .whitespacesAndNewlines) : trimmedAlias,
                    username: effectiveUsername,
                    port: port,
                    identityFile: OpenSshJumpHost.blankToNull(identityFile),
                    workspacePath: OpenSshJumpHost.blankToNull(workspacePath),
                    jumpChain: jumpChain.map { $0.normalized() }.filter { !$0.host.isEmpty },
                    usesIdentityFile: usesIdentityFile
                )
            }
        }
    }

    private static func concreteHostAliases(_ tokens: [String]) -> [String] {
        return tokens.filter { token in
            !token.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                && !token.hasPrefix("!")
                && !token.contains("*")
                && !token.contains("?")
        }
    }

    private static func parseJump(_ value: String) -> OpenSshJumpHost? {
        let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty { return nil }
        let userSeparator = trimmed.lastIndex(of: "@")
        let username: String?
        let hostPort: String
        if let userSeparator, trimmed.distance(from: trimmed.startIndex, to: userSeparator) > 0 {
            username = OpenSshJumpHost.blankToNull(String(trimmed[..<userSeparator]))
            hostPort = String(trimmed[trimmed.index(after: userSeparator)...])
        } else {
            username = nil
            hostPort = trimmed
        }
        let (host, port) = parseJumpHostPort(hostPort)
        if host.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { return nil }
        return OpenSshJumpHost(host: host, port: port, username: username)
    }

    private static func parseJumpHostPort(_ value: String) -> (String, Int) {
        let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.hasPrefix("[") {
            if let closingBracket = trimmed.firstIndex(of: "]"), closingBracket > trimmed.startIndex {
                let host = String(trimmed[trimmed.index(after: trimmed.startIndex)..<closingBracket])
                let suffix = String(trimmed[trimmed.index(after: closingBracket)...])
                let port = suffix.hasPrefix(":") ? (Int(String(suffix.dropFirst())) ?? 22) : 22
                return (host, port)
            }
        }
        if trimmed.filter({ $0 == ":" }).count == 1, let separator = trimmed.lastIndex(of: ":") {
            if let port = Int(String(trimmed[trimmed.index(after: separator)...])) {
                return (String(trimmed[..<separator]), port)
            }
        }
        return (trimmed, 22)
    }

    static func parseTokens(_ rawLine: String) -> [String] {
        let line = rawLine.trimmingCharacters(in: .whitespacesAndNewlines)
        if line.isEmpty || line.hasPrefix("#") { return [] }
        var tokens: [String] = []
        var buffer = ""
        var tokenStarted = false
        var quote: Character?

        func flush() {
            if !tokenStarted && buffer.isEmpty { return }
            tokens.append(buffer)
            buffer = ""
            tokenStarted = false
        }

        let chars = Array(line)
        var index = 0
        while index < chars.count {
            let char = chars[index]
            if let activeQuote = quote {
                if char == activeQuote {
                    quote = nil
                    index += 1
                    continue
                }
                if activeQuote == "\"" && char == "\\" && index + 1 < chars.count {
                    let next = chars[index + 1]
                    if next == "\"" || next == "\\" || next == "$" || next == "`" {
                        buffer.append(next)
                        index += 2
                        tokenStarted = true
                        continue
                    }
                }
                buffer.append(char)
                tokenStarted = true
                index += 1
                continue
            }
            if char == "#" && !tokenStarted && buffer.isEmpty { break }
            if char.isWhitespace {
                flush()
                index += 1
                continue
            }
            if char == "\"" || char == "'" {
                quote = char
                tokenStarted = true
                index += 1
                continue
            }
            buffer.append(char)
            tokenStarted = true
            index += 1
        }
        flush()
        return tokens
    }

    private static func splitKeywordValue(_ tokens: [String]) -> (String, [String]) {
        guard let first = tokens.first else { return ("", []) }
        if let equalsIndex = first.firstIndex(of: "="), first.distance(from: first.startIndex, to: equalsIndex) > 0 {
            let firstValue = String(first[first.index(after: equalsIndex)...])
            var rest = tokens.dropFirst().map { $0 }
            if !firstValue.isEmpty { rest.insert(firstValue, at: 0) }
            return (String(first[..<equalsIndex]), rest)
        }
        let rest = Array(tokens.dropFirst())
        if rest.first == "=" {
            return (first, Array(rest.dropFirst()))
        }
        return (first, rest)
    }

    private static func workspacePathFromRemoteCommand(_ tokens: [String]) -> String? {
        if tokens.isEmpty { return nil }
        return workspacePathFromCdCommand(tokens) ?? workspacePathFromPowerShellCommand(tokens)
    }

    private static func workspacePathFromCdCommand(_ tokens: [String]) -> String? {
        if tokens.isEmpty || tokens[0].lowercased() != "cd" { return nil }
        var pathTokens = Array(tokens.dropFirst())
        if pathTokens.first == "--" { pathTokens.removeFirst() }
        if pathTokens.first?.lowercased() == "/d" { pathTokens.removeFirst() }
        return takeCommandPath(pathTokens)
    }

    private static func workspacePathFromPowerShellCommand(_ tokens: [String]) -> String? {
        var commandTokens = tokens
        let executable = commandTokens.first?.lowercased()
        if executable == "powershell" || executable == "powershell.exe" || executable == "pwsh" || executable == "pwsh.exe" {
            if let encoded = powerShellEncodedCommandArgument(commandTokens),
               let decoded = decodePowerShellEncodedCommand(encoded),
               let path = workspacePathFromPowerShellScript(decoded) {
                return path
            }
            guard let command = powerShellCommandArgument(commandTokens) else { return nil }
            commandTokens = parseTokens(command)
        }
        return workspacePathFromPowerShellScript(commandTokens.joined(separator: " "))
    }

    private static func workspacePathFromPowerShellScript(_ script: String) -> String? {
        let tokens = parseTokens(script)
        guard let first = tokens.first else { return nil }
        let command = first.lowercased()
        if command != "set-location" && command != "sl" { return nil }
        var pathTokens = Array(tokens.dropFirst())
        while pathTokens.first?.hasPrefix("-") == true {
            pathTokens.removeFirst()
        }
        return takeCommandPath(pathTokens)
    }

    private static func takeCommandPath(_ pathTokens: [String]) -> String? {
        var selected: [String] = []
        for token in pathTokens {
            if token == "&&" || token == "||" || token == ";" { break }
            if token.hasSuffix(";") {
                let pathPart = String(token.dropLast()).trimmingCharacters(in: .whitespacesAndNewlines)
                if !pathPart.isEmpty { selected.append(pathPart) }
                break
            }
            selected.append(token)
        }
        let path = selected.joined(separator: " ").trimmingCharacters(in: .whitespacesAndNewlines)
        return path.isEmpty ? nil : path
    }

    private static func powerShellCommandArgument(_ tokens: [String]) -> String? {
        for index in 1..<tokens.count {
            let token = tokens[index].lowercased()
            if token == "-command" || token == "-c" {
                let rest = tokens[(index + 1)...].joined(separator: " ").trimmingCharacters(in: .whitespacesAndNewlines)
                return rest.isEmpty ? nil : rest
            }
        }
        return nil
    }

    private static func powerShellEncodedCommandArgument(_ tokens: [String]) -> String? {
        for index in 1..<tokens.count {
            let token = tokens[index].lowercased()
            if token == "-encodedcommand" || token == "-enc" || token == "-e" {
                return index + 1 < tokens.count ? tokens[index + 1] : nil
            }
        }
        return nil
    }

    private static func decodePowerShellEncodedCommand(_ encoded: String) -> String? {
        guard let bytes = Data(base64Encoded: encoded) else { return nil }
        var units: [UInt16] = []
        var index = 0
        while index + 1 < bytes.count {
            let low = UInt16(bytes[bytes.startIndex + index])
            let high = UInt16(bytes[bytes.startIndex + index + 1])
            units.append(low | (high << 8))
            index += 2
        }
        return String(decoding: units, as: UTF16.self)
    }

    private static func unquote(_ value: String) -> String {
        let chars = Array(value)
        if chars.count < 2 { return value }
        let first = chars[0]
        let last = chars[chars.count - 1]
        if (first == "\"" && last == "\"") || (first == "'" && last == "'") {
            return String(chars[1..<(chars.count - 1)])
        }
        return value
    }

    private static func homeDirectory(_ environment: [String: String], isWindows: Bool) -> String? {
        if isWindows {
            if let userProfile = environment["USERPROFILE"]?.trimmingCharacters(in: .whitespacesAndNewlines),
               !userProfile.isEmpty {
                return userProfile
            }
            let drive = environment["HOMEDRIVE"]?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            let path = environment["HOMEPATH"]?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            if !drive.isEmpty && !path.isEmpty {
                return drive + path
            }
        }
        if let home = environment["HOME"]?.trimmingCharacters(in: .whitespacesAndNewlines), !home.isEmpty {
            return home
        }
        return nil
    }

    private static func joinHome(_ home: String, _ relative: String, isWindows: Bool) -> String {
        if relative.isEmpty { return home }
        let separator: Character = isWindows ? "\\" : "/"
        var cleanHome = home
        while cleanHome.last == "/" || cleanHome.last == "\\" {
            cleanHome.removeLast()
        }
        return cleanHome + String(separator) + relative
    }

    private static func expandIdentityTokens(
        _ path: String,
        environment: [String: String],
        home: String?,
        host: String?,
        port: Int?,
        username: String?,
        hostAlias: String?
    ) -> String {
        if !path.contains("%") { return path }
        let localUsername = (environment["USER"] ?? environment["USERNAME"] ?? "")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        let chars = Array(path)
        var result = ""
        var index = 0
        while index < chars.count {
            let char = chars[index]
            if char != "%" || index + 1 >= chars.count {
                result.append(char)
                index += 1
                continue
            }
            let token = chars[index + 1]
            let replacement: String?
            switch token {
            case "%": replacement = "%"
            case "h": replacement = host
            case "n": replacement = hostAlias ?? host
            case "p": replacement = port.map { String($0) }
            case "r": replacement = username
            case "u": replacement = localUsername.isEmpty ? nil : localUsername
            case "d": replacement = home
            default: replacement = nil
            }
            if let replacement {
                result += replacement
            } else {
                result.append(char)
                result.append(token)
            }
            index += 2
        }
        return result
    }
}
