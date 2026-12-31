import Foundation
import TerminalCore

public enum TerminalLinkActivation: Equatable {
    case openExternally(URL)
    case showInFiles(String)
}

/// A line anchor printed with a path: `:42`, `:42:5`, `#L10-L20` (1-based).
public struct TerminalLineRange: Equatable, Sendable {
    public var start: Int
    public var end: Int?
    public var column: Int?

    public init(start: Int, end: Int? = nil, column: Int? = nil) {
        self.start = start
        self.end = end
        self.column = column
    }
}

/// A file link as the app needs it (#958 PR C): the path as printed (anchor stripped; relative paths stay relative
/// for the app's tap-time `cwd`), its line range, whether it names a directory, and how sure the grammar is.
public struct TerminalFileLinkTarget: Equatable, Sendable {
    public var path: String
    public var lineRange: TerminalLineRange?
    public var isDirectoryHint: Bool
    public var confidence: TerminalLink.Confidence

    public init(path: String, lineRange: TerminalLineRange?, isDirectoryHint: Bool,
                confidence: TerminalLink.Confidence) {
        self.path = path
        self.lineRange = lineRange
        self.isDirectoryHint = isDirectoryHint
        self.confidence = confidence
    }

    /// True unless the path is absolute (`/`, a drive, a UNC share) or home-relative (`~`, `~/`).
    public var isRelative: Bool {
        !(path.hasPrefix("/") || path == "~" || path.hasPrefix("~/") || path.hasPrefix("\\\\")
            || TerminalFileGrammar.hasDrivePrefix(Array(path)))
    }
}

/// What a file link asks the app to do: open (preview) it, or show it in Files.
public enum TerminalFileLinkRequest: Equatable, Sendable {
    case open(TerminalFileLinkTarget)
    case showInFiles(TerminalFileLinkTarget)
}

public struct TerminalLink: Equatable {
    public enum Kind: Equatable {
        case url
        case osc8
        case filePath
    }

    /// `.high` opens on a single tap; `.low` only from the long-press menu (F6).
    public enum Confidence: Equatable, Sendable {
        case high
        case low
    }

    public var text: String
    public var uri: URL?
    public var filePath: String?
    public var kind: Kind
    public var start: Int
    public var end: Int
    public var bufferStart: CellPos?
    public var bufferEnd: CellPos?
    public var confidence: Confidence
    public var lineRange: TerminalLineRange?
    public var isDirectoryHint: Bool

    public init(text: String, uri: URL?, filePath: String? = nil, kind: Kind,
                start: Int, end: Int, bufferStart: CellPos? = nil, bufferEnd: CellPos? = nil,
                confidence: Confidence = .high, lineRange: TerminalLineRange? = nil, isDirectoryHint: Bool = false) {
        self.text = text
        self.uri = uri
        self.filePath = filePath
        self.kind = kind
        self.start = start
        self.end = end
        self.bufferStart = bufferStart
        self.bufferEnd = bufferEnd
        self.confidence = confidence
        self.lineRange = lineRange
        self.isDirectoryHint = isDirectoryHint
    }

    public var copyText: String {
        switch kind {
        case .osc8:
            return uri?.absoluteString ?? filePath ?? text
        case .filePath:
            return filePath ?? text
        case .url:
            return text
        }
    }

    public var isFileLink: Bool {
        kind == .filePath || filePath != nil || uri?.scheme?.lowercased() == "file"
    }

    /// Whether a single tap opens the link; a `.low` file link is reached through the long-press menu only.
    public var opensOnSingleTap: Bool { confidence == .high }

    public var showInFilesPath: String? {
        if let filePath { return filePath }
        guard let uri, uri.scheme?.lowercased() == "file" else { return nil }
        return TerminalFileGrammar.fileURIPath(uri)?.path ?? uri.path(percentEncoded: false)
    }

    /// The structured file target, or nil for a web link.
    public var fileTarget: TerminalFileLinkTarget? {
        guard isFileLink, let path = showInFilesPath, !path.isEmpty else { return nil }
        return TerminalFileLinkTarget(path: path, lineRange: lineRange, isDirectoryHint: isDirectoryHint,
                                      confidence: confidence)
    }

    public var activation: TerminalLinkActivation? {
        if let path = showInFilesPath { return .showInFiles(path) }
        guard let uri else { return nil }
        return .openExternally(uri)
    }
}

public enum TerminalLinkDetector {
    public static func link(in line: String, column: Int) -> TerminalLink? {
        let chars = Array(line)
        guard column >= 0, column < chars.count else { return nil }
        return links(in: line).first { column >= $0.start && column < $0.end }
    }

    /// Every link in a line: URLs and file paths (the tap and long-press path: one logical line per gesture).
    public static func links(in line: String) -> [TerminalLink] {
        let chars = Array(line)
        var result = urlMatches(in: line, chars: chars, includeFileURIs: true)
        result.append(contentsOf: TerminalFileGrammar.links(in: chars, excluding: result))
        return result.sorted { $0.start < $1.start }
    }

    /// Web links only (`http(s)://`, `ssh://`, `mailto:`, `www.`): the underline scan, which never runs the file
    /// grammar (NR-HITCH, #590).
    public static func urlLinks(in line: String) -> [TerminalLink] {
        urlMatches(in: line, chars: Array(line), includeFileURIs: false)
    }

    /// Times the file grammar ran since the last reset (the scan-split tests).
    public static var fileGrammarScans: Int { TerminalFileGrammar.counter.value }

    public static func resetFileGrammarScans() { TerminalFileGrammar.counter.reset() }

    /// The link an OSC 8 hyperlink target makes: a web URI, a `file://` URI, or a scheme-less (relative) path,
    /// which the program chose deliberately and so is high confidence. Nil for an unusable target, or (with
    /// `urlOnly`) for any file target.
    static func osc8Link(target: String, text: String, start: Int, end: Int, urlOnly: Bool) -> TerminalLink? {
        guard !target.isEmpty else { return nil }
        if let uri = URL(string: target), let scheme = uri.scheme?.lowercased(), !scheme.isEmpty,
           !TerminalFileGrammar.hasDrivePrefix(Array(target)) {
            guard scheme == "file" else {
                return TerminalLink(text: text, uri: uri, kind: .osc8, start: start, end: end)
            }
            guard !urlOnly, let file = TerminalFileGrammar.fileURIPath(uri) else { return nil }
            return TerminalLink(text: text, uri: uri, filePath: file.path, kind: .osc8, start: start, end: end,
                                lineRange: file.lineRange, isDirectoryHint: file.isDirectoryHint)
        }
        guard !urlOnly, let file = TerminalFileGrammar.classify(Array(target), quoted: false, trusted: true) else {
            return nil
        }
        return TerminalLink(text: text, uri: nil, filePath: file.path, kind: .osc8, start: start, end: end,
                            confidence: file.confidence, lineRange: file.lineRange,
                            isDirectoryHint: file.isDirectoryHint)
    }

    private static func urlMatches(in line: String, chars: [Character], includeFileURIs: Bool) -> [TerminalLink] {
        guard let regex = urlRegex else { return [] }
        var result: [TerminalLink] = []
        let nsLine = line as NSString
        for match in regex.matches(in: line, range: NSRange(location: 0, length: nsLine.length)) {
            let raw = nsLine.substring(with: match.range)
            let index = characterIndex(utf16Offset: match.range.location, in: chars, line: line)
            guard let index else { continue }
            let trimmed = trimmedURL(raw)
            guard !trimmed.isEmpty else { continue }
            let uriText = trimmed.lowercased().hasPrefix("www.") ? "https://\(trimmed)" : trimmed
            guard let components = URLComponents(string: uriText),
                  let scheme = components.scheme?.lowercased(), !scheme.isEmpty else { continue }
            if scheme == "http" || scheme == "https" {
                guard let host = components.host, !host.isEmpty else { continue }
            }
            guard let uri = URL(string: uriText) else { continue }
            let end = index + Array(trimmed).count
            if scheme == "file" {
                guard includeFileURIs, let file = TerminalFileGrammar.fileURIPath(uri) else { continue }
                result.append(TerminalLink(text: trimmed, uri: uri, filePath: file.path, kind: .url,
                                           start: index, end: end, lineRange: file.lineRange,
                                           isDirectoryHint: file.isDirectoryHint))
            } else {
                result.append(TerminalLink(text: trimmed, uri: uri, kind: .url, start: index, end: end))
            }
        }
        return result
    }

    static func trimmedURL(_ value: String) -> String {
        var result = value
        while !result.isEmpty {
            var stripped = result
            while let last = stripped.last, ".,;:!?".contains(last) {
                stripped.removeLast()
            }
            if stripped != result {
                result = stripped
                continue
            }
            guard let last = result.last else { break }
            let opening: Character?
            switch last {
            case ")": opening = "("
            case "]": opening = "["
            case "}": opening = "{"
            default: opening = nil
            }
            guard let opening else { break }
            let trailingCount = result.filter { $0 == last }.count
            let openingCount = result.filter { $0 == opening }.count
            if trailingCount <= openingCount { break }
            result.removeLast()
        }
        return result
    }

    static func hasURLPrefix(_ value: String) -> Bool {
        guard let regex = urlPrefixRegex else { return false }
        let nsValue = value as NSString
        return regex.firstMatch(in: value, range: NSRange(location: 0, length: nsValue.length)) != nil
    }

    static func firstURLMatch(in value: String) -> (raw: String, endCharacter: Int)? {
        guard let regex = urlRegex else { return nil }
        let nsValue = value as NSString
        guard let match = regex.firstMatch(in: value, range: NSRange(location: 0, length: nsValue.length)) else { return nil }
        let raw = nsValue.substring(with: match.range)
        return (raw, Array(raw).count)
    }

    private static func characterIndex(utf16Offset: Int, in chars: [Character], line: String) -> Int? {
        var offset = 0
        for (position, character) in chars.enumerated() {
            if offset == utf16Offset { return position }
            offset += String(character).utf16.count
            if offset > utf16Offset { return nil }
        }
        return offset == utf16Offset ? chars.count : nil
    }

    private static let urlRegex = try? NSRegularExpression(
        pattern: "(?:(?:https?|ssh|file)://|mailto:|www\\.)[^\\s<>\"']+",
        options: [.caseInsensitive])
    private static let urlPrefixRegex = try? NSRegularExpression(
        pattern: "^(?:(?:https?|ssh|file)://|mailto:|www\\.)[^\\s<>\"']+",
        options: [.caseInsensitive])
}

/// The file-path grammar (F6), run only on the logical line a gesture touched. A path is `.high` when it is
/// explicit (`/ ~/ ./ ../ .\ ..\ C:\`), carries a line anchor, comes from a trusted context (OSC 8, a Markdown
/// link, a `diff --git` header), or ends in an allowlisted extension or well-known file name. Extensionless
/// multi-segment paths, trailing-slash directories and quoted single names are `.low`. Prose shapes (`s/a/b/g`,
/// `host:port/…`, `domain.tld/…`, `user@host:…`, numbers, ratios, git refs, globs) are no link at all.
enum TerminalFileGrammar {
    struct Classified: Equatable {
        var path: String
        var lineRange: TerminalLineRange?
        var confidence: TerminalLink.Confidence
        var isDirectoryHint: Bool
    }

    final class Counter: @unchecked Sendable {
        private let lock = NSLock()
        private var count = 0
        var value: Int { lock.withLock { count } }
        func increment() { lock.withLock { count += 1 } }
        func reset() { lock.withLock { count = 0 } }
    }

    static let counter = Counter()

    static let extensions: Set<String> = [
        "swift", "m", "mm", "c", "cc", "cpp", "h", "hpp", "rs", "go", "py", "js", "jsx", "ts", "tsx", "mjs", "cjs",
        "dart", "kt", "java", "rb", "php", "sh", "bash", "zsh", "fish", "ps1", "md", "mdx", "txt", "rst", "adoc",
        "json", "jsonl", "jsonc", "yaml", "yml", "toml", "xml", "plist", "strings", "xcstrings", "csv", "tsv", "sql",
        "graphql", "proto", "html", "css", "scss", "vue", "svelte", "png", "jpg", "jpeg", "webp", "gif", "heic",
        "svg", "pdf", "lock", "env", "gitignore", "dockerignore", "editorconfig", "log",
    ]

    static let wellKnownNames: Set<String> = [
        "Makefile", "Dockerfile", "Podfile", "Gemfile", "Rakefile", "Justfile", "Cargo.toml", "Cargo.lock",
        "Package.swift", "CMakeLists.txt", "BUILD", "WORKSPACE", "AGENTS.md", "CLAUDE.md", "DESIGN.md", "README",
        "LICENSE",
    ]

    /// `owner/<name>.js` is usually a package (`vercel/next.js`), not a file: such a path is only `.low`.
    static let javaScriptPackageStems: Set<String> = [
        "next", "node", "vue", "nuxt", "d3", "three", "express", "chart", "react", "angular", "ember", "backbone",
        "p5", "pixi", "anime", "moment", "day", "alpine", "solid", "svelte", "deno", "bun", "preact", "knockout",
        "socket", "video", "hls", "pdf", "mathjax", "highlight", "marked", "leaflet", "tone", "matter", "paper",
    ]

    /// First segments of git refs (`origin/main`, `refs/heads/x`): never a path.
    static let gitRefRoots: Set<String> = ["origin", "upstream", "refs", "heads", "remotes", "tags"]

    /// First path segments that mark `file://host/<root>/…` as a hosted absolute path rather than a mistyped
    /// relative one (`file://docs/foo.md`).
    static let systemRoots: Set<String> = [
        "Users", "home", "root", "tmp", "var", "etc", "opt", "srv", "private", "Volumes", "mnt", "usr", "nix",
        "workspace", "workspaces", "data", "media", "Library", "Applications", "System", "run", "proc", "sys",
        "dev", "bin", "sbin", "lib", "snap", "cygdrive",
    ]

    private static let separators: Set<Character> = ["(", "[", "{", "<", ">", "\"", "'", "`"]
    private static let trailingPunctuation: Set<Character> = [
        ".", ",", ";", ":", "!", "?", "$", "。", "，", "、", "；", "：", "！", "？", "）", "】", "》", "」", "』",
    ]
    private static let quotePairs: [Character: Character] = ["`": "`", "'": "'", "\"": "\"", "(": ")"]

    static func hasDrivePrefix(_ chars: [Character]) -> Bool {
        chars.count >= 3 && chars[0].isASCII && chars[0].isLetter && chars[1] == ":" && (chars[2] == "\\" || chars[2] == "/")
    }

    /// The path a `file://` URI names. `file://host/<system root>/…` keeps the absolute path; a two-slash
    /// `file://docs/foo.md` (a relative path mistyped as a URI) becomes `docs/foo.md`. `#L10-L20` is the range.
    static func fileURIPath(_ uri: URL) -> (path: String, lineRange: TerminalLineRange?, isDirectoryHint: Bool)? {
        guard let components = URLComponents(url: uri, resolvingAgainstBaseURL: false),
              components.scheme?.lowercased() == "file" else { return nil }
        var path = components.percentEncodedPath.removingPercentEncoding ?? components.path
        if let host = components.host, !host.isEmpty, host.lowercased() != "localhost" {
            let first = path.split(separator: "/").first.map(String.init) ?? ""
            let isDrive = hasDrivePrefix(Array(first + "/"))
            if !systemRoots.contains(first) && !isDrive {
                path = host + path
            }
        }
        let range = components.fragment.flatMap { lineRange(fromFragment: $0) }
        let isDirectory = path.count > 1 && path.hasSuffix("/")
        while path.count > 1, path.hasSuffix("/") { path.removeLast() }
        guard !path.isEmpty else { return nil }
        return (path, range, isDirectory)
    }

    static func lineRange(fromFragment fragment: String) -> TerminalLineRange? {
        let chars = Array(fragment)
        guard chars.first == "L" else { return nil }
        var index = 1
        guard let start = number(chars, &index), start > 0 else { return nil }
        var end: Int?
        if index < chars.count, chars[index] == "-" {
            index += 1
            if index < chars.count, chars[index] == "L" { index += 1 }
            guard let value = number(chars, &index) else { return nil }
            end = value
        }
        guard index == chars.count else { return nil }
        return TerminalLineRange(start: start, end: end, column: nil)
    }

    private static func number(_ chars: [Character], _ index: inout Int) -> Int? {
        let start = index
        while index < chars.count, chars[index].isASCII, chars[index].isNumber { index += 1 }
        guard index > start, index - start <= 9 else { return nil }
        return Int(String(chars[start ..< index]))
    }

    // MARK: Line scan

    static func links(in chars: [Character], excluding urls: [TerminalLink]) -> [TerminalLink] {
        counter.increment()
        var occupied: [(Int, Int)] = urls.map { ($0.start, $0.end) }
        func free(_ start: Int, _ end: Int) -> Bool { !occupied.contains { start < $0.1 && end > $0.0 } }
        var result: [TerminalLink] = []
        for markdown in markdownLinks(in: chars) where free(markdown.start, markdown.end) {
            occupied.append((markdown.start, markdown.end))
            result.append(markdown)
        }
        let diffHeader = isDiffHeader(chars)
        for (rawStart, rawEnd) in tokenSpans(in: chars) where free(rawStart, rawEnd) {
            guard let (start, end) = trimmed(chars, rawStart, rawEnd) else { continue }
            let token = Array(chars[start ..< end])
            let quoted = start > 0 && end < chars.count && quotePairs[chars[start - 1]] == chars[end]
            if diffHeader, token.count > 2, token[0] == "a" || token[0] == "b", token[1] == "/",
               let file = classify(Array(token[2...]), quoted: false, trusted: true) {
                result.append(link(chars, start + 2, end, file))
                continue
            }
            if let file = classify(token, quoted: quoted, trusted: false) {
                result.append(link(chars, start, end, file))
            } else if let offset = embeddedPathStart(token),
                      let file = classify(Array(token[offset...]), quoted: false, trusted: false),
                      file.confidence == .high {
                result.append(link(chars, start + offset, end, file))
            }
        }
        return result
    }

    private static func link(_ chars: [Character], _ start: Int, _ end: Int, _ file: Classified) -> TerminalLink {
        TerminalLink(text: String(chars[start ..< end]), uri: nil, filePath: file.path, kind: .filePath,
                     start: start, end: end, confidence: file.confidence, lineRange: file.lineRange,
                     isDirectoryHint: file.isDirectoryHint)
    }

    private static func isDiffHeader(_ chars: [Character]) -> Bool {
        let head = String(chars.prefix(11))
        return head.hasPrefix("diff --git ") || head.hasPrefix("--- a/") || head.hasPrefix("+++ b/")
            || head.hasPrefix("--- b/") || head.hasPrefix("+++ a/")
    }

    private static func tokenSpans(in chars: [Character]) -> [(Int, Int)] {
        var spans: [(Int, Int)] = []
        var index = 0
        while index < chars.count {
            while index < chars.count, chars[index].isWhitespace || separators.contains(chars[index]) { index += 1 }
            let start = index
            while index < chars.count, !chars[index].isWhitespace, !separators.contains(chars[index]) { index += 1 }
            if index > start { spans.append((start, index)) }
        }
        return spans
    }

    private static func trimmed(_ chars: [Character], _ start: Int, _ rawEnd: Int) -> (Int, Int)? {
        var end = rawEnd
        while end > start {
            let last = chars[end - 1]
            if trailingPunctuation.contains(last) {
                end -= 1
                continue
            }
            let opening: Character?
            switch last {
            case ")": opening = "("
            case "]": opening = "["
            case "}": opening = "{"
            default: opening = nil
            }
            if let opening {
                let segment = chars[start ..< end]
                if segment.filter({ $0 == last }).count > segment.filter({ $0 == opening }).count {
                    end -= 1
                    continue
                }
            }
            break
        }
        return end > start ? (start, end) : nil
    }

    /// `--out=/tmp/x.log`, `path:/srv/a`, `user@host:~/repo`: where an explicit path starts inside a token.
    private static func embeddedPathStart(_ token: [Character]) -> Int? {
        var index = 1
        while index < token.count {
            if token[index - 1] == "=" || token[index - 1] == ":",
               token[index] == "/" || (token[index] == "~" && index + 1 < token.count && token[index + 1] == "/") {
                return index
            }
            index += 1
        }
        return nil
    }

    private static func markdownLinks(in chars: [Character]) -> [TerminalLink] {
        var result: [TerminalLink] = []
        var index = 0
        while index < chars.count {
            guard chars[index] == "[" else {
                index += 1
                continue
            }
            var close = index + 1
            while close < chars.count, chars[close] != "]", chars[close] != "[" { close += 1 }
            guard close + 1 < chars.count, chars[close] == "]", chars[close + 1] == "(" else {
                index += 1
                continue
            }
            var paren = close + 2
            var depth = 0
            while paren < chars.count {
                if chars[paren] == "(" { depth += 1 }
                if chars[paren] == ")" {
                    if depth == 0 { break }
                    depth -= 1
                }
                paren += 1
            }
            guard paren < chars.count else {
                index = close + 1
                continue
            }
            var destination = String(chars[(close + 2) ..< paren]).trimmingCharacters(in: .whitespaces)
            if destination.hasPrefix("<"), let end = destination.firstIndex(of: ">") {
                destination = String(destination[destination.index(after: destination.startIndex) ..< end])
            } else if let space = destination.firstIndex(where: \.isWhitespace) {
                destination = String(destination[..<space])
            }
            let start = index > 0 && chars[index - 1] == "!" ? index - 1 : index
            if !destination.contains("://"), !destination.lowercased().hasPrefix("mailto:"),
               !destination.hasPrefix("#"),
               let file = classify(Array(destination), quoted: false, trusted: true) {
                result.append(link(chars, start, paren + 1, file))
            }
            index = paren + 1
        }
        return result
    }

    // MARK: Classification

    /// Splits `:42`, `:42:5`, `#L10`, `#L10-L20` off the end.
    static func splitAnchor(_ chars: [Character]) -> (path: [Character], range: TerminalLineRange?) {
        if let hash = chars.lastIndex(of: "#"), hash > 0,
           let range = lineRange(fromFragment: String(chars[(hash + 1)...])) {
            return (Array(chars[..<hash]), range)
        }
        var numbers: [Int] = []
        var end = chars.count
        while numbers.count < 2, let colon = chars[..<end].lastIndex(of: ":"), colon > 0 {
            let digits = chars[(colon + 1) ..< end]
            guard !digits.isEmpty, digits.count <= 9, digits.allSatisfy({ $0.isASCII && $0.isNumber }),
                  let value = Int(String(digits)), value > 0 else { break }
            numbers.insert(value, at: 0)
            end = colon
        }
        guard let line = numbers.first else { return (chars, nil) }
        return (Array(chars[..<end]), TerminalLineRange(start: line, end: nil, column: numbers.count > 1 ? numbers[1] : nil))
    }

    static func classify(_ token: [Character], quoted: Bool, trusted: Bool) -> Classified? {
        guard !token.isEmpty, token.count <= 4096 else { return nil }
        let text = String(token)
        let lower = text.lowercased()
        if text.contains("://") || lower.hasPrefix("mailto:") || lower.hasPrefix("www.") { return nil }
        let (pathChars, range) = splitAnchor(token)
        guard !pathChars.isEmpty else { return nil }
        if let at = pathChars.firstIndex(of: "@"), let colon = pathChars.firstIndex(of: ":"), at < colon { return nil }

        if let explicit = explicitPath(pathChars, range: range) { return explicit }
        if pathChars.first == "/" || pathChars.contains("\\") { return nil }

        let isDirectory = pathChars.last == "/"
        var core = pathChars
        while core.last == "/" { core.removeLast() }
        guard !core.isEmpty else { return nil }
        let segments = core.split(separator: "/", omittingEmptySubsequences: false).map { String($0) }
        guard segments.allSatisfy({ !$0.isEmpty && isPathSegment($0) }) else { return nil }
        let path = String(core)

        if trusted {
            return Classified(path: path, lineRange: range, confidence: .high, isDirectoryHint: isDirectory)
        }
        let last = segments[segments.count - 1]
        if segments.count == 1 {
            if isDirectory { return quoted ? Classified(path: path, lineRange: nil, confidence: .low, isDirectoryHint: true) : nil }
            if range != nil {
                guard isKnownFile(last) else { return nil }
                return Classified(path: path, lineRange: range, confidence: .high, isDirectoryHint: false)
            }
            guard quoted, hasExtension(last) || wellKnownNames.contains(last) else { return nil }
            return Classified(path: path, lineRange: nil, confidence: .low, isDirectoryHint: false)
        }
        let first = segments[0]
        if first.contains("."), !first.hasPrefix(".") { return nil }
        if gitRefRoots.contains(first.lowercased()) { return nil }
        if segments.count >= 3, first == "s" || first == "y" { return nil }
        if segments.allSatisfy({ $0.allSatisfy { ($0.isASCII && $0.isNumber) || $0 == "." } }) { return nil }
        if segments.allSatisfy({ $0.count <= 2 }) { return nil }
        if isDirectory { return Classified(path: path, lineRange: nil, confidence: .low, isDirectoryHint: true) }
        if range != nil { return Classified(path: path, lineRange: range, confidence: .high, isDirectoryHint: false) }
        if isKnownFile(last) {
            let package = segments.count == 2 && isJavaScriptPackage(last)
            return Classified(path: path, lineRange: nil, confidence: package ? .low : .high, isDirectoryHint: false)
        }
        return Classified(path: path, lineRange: nil, confidence: .low, isDirectoryHint: false)
    }

    private static func explicitPath(_ chars: [Character], range: TerminalLineRange?) -> Classified? {
        let prefixLength: Int
        let text = String(chars)
        if text.hasPrefix("//") || text.hasPrefix("\\\\") {
            return nil
        } else if text.hasPrefix("/") {
            prefixLength = 1
        } else if text.hasPrefix("~/") || text.hasPrefix("./") || text.hasPrefix(".\\") {
            prefixLength = 2
        } else if text.hasPrefix("../") || text.hasPrefix("..\\") || hasDrivePrefix(chars) {
            prefixLength = 3
        } else {
            return nil
        }
        let body = Array(chars[prefixLength...])
        guard body.contains(where: { $0 != "/" && $0 != "\\" }) else { return nil }
        guard body.allSatisfy({ isPathCharacter($0) || $0 == "/" || $0 == "\\" }) else { return nil }
        let isDirectory = chars.last == "/" || chars.last == "\\"
        var path = chars
        while path.count > prefixLength, path.last == "/" || path.last == "\\" { path.removeLast() }
        if text.hasPrefix("/") {
            let parts = String(path).split(separator: "/")
            guard parts.count >= 2 || range != nil || isKnownFile(String(parts.last ?? "")) else { return nil }
        }
        return Classified(path: String(path), lineRange: range, confidence: .high, isDirectoryHint: isDirectory)
    }

    private static func isPathCharacter(_ character: Character) -> Bool {
        if character.isLetter || character.isNumber { return true }
        return "._-+@~,=%".contains(character)
    }

    private static func isPathSegment(_ segment: String) -> Bool {
        segment.allSatisfy(isPathCharacter)
    }

    private static func fileExtension(_ name: String) -> String? {
        guard let dot = name.lastIndex(of: "."), dot != name.startIndex || name.count > 1 else { return nil }
        let ext = String(name[name.index(after: dot)...])
        guard !ext.isEmpty, ext.count <= 12, ext.first?.isLetter == true,
              ext.allSatisfy({ $0.isASCII && ($0.isLetter || $0.isNumber) }) else { return nil }
        return ext
    }

    private static func hasExtension(_ name: String) -> Bool {
        guard let dot = name.lastIndex(of: "."), dot != name.startIndex else { return false }
        return fileExtension(name) != nil
    }

    private static func isKnownFile(_ name: String) -> Bool {
        if wellKnownNames.contains(name) { return true }
        guard let ext = fileExtension(name)?.lowercased() else { return false }
        return extensions.contains(ext)
    }

    private static func isJavaScriptPackage(_ name: String) -> Bool {
        let lower = name.lowercased()
        guard lower.hasSuffix(".js") else { return false }
        return javaScriptPackageStems.contains(String(lower.dropLast(3)))
    }
}
