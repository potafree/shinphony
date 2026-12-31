import Foundation

func tmuxBoundedMessage(_ text: String) -> String {
    let firstLine = text.components(separatedBy: "\n").first ?? ""
    let cleaned = firstLine
        .map { ($0.unicodeScalars.contains { $0.value < 0x20 || $0.value == 0x7f })
            ? " " : String($0) }
        .joined()
        .trimmingCharacters(in: .whitespaces)
    guard cleaned.count > 160 else { return cleaned }
    return "\(cleaned.prefix(159))\u{2026}"
}

public enum TmuxRefusedReason: Equatable, Sendable {
    case notInstalled
    case nested
    case permissionDenied
    case other(String)
}

public enum TmuxAttachOutcome: Equatable, Sendable {
    case attached
    case noServer
    case sessionMissing
    case refused(TmuxRefusedReason)

    public static func classify(exitCode: Int32, stderr: String) -> TmuxAttachOutcome {
        if exitCode == 0 { return .attached }
        let message = stderr.lowercased()
        if message.contains("no server running") {
            return .noServer
        }
        if message.contains("can't find session")
            || message.contains("session not found")
            || message.contains("no such session")
            || message.contains("no current session") {
            return .sessionMissing
        }
        if message.contains("nested") || message.contains("$tmux") {
            return .refused(.nested)
        }
        if message.contains("permission denied") || message.contains("operation not permitted") {
            return .refused(.permissionDenied)
        }
        if message.contains("command not found")
            || (message.contains("tmux") && message.contains("not found"))
            || (message.contains("tmux") && message.contains("no such file or directory")) {
            return .refused(.notInstalled)
        }
        return .refused(.other(tmuxBoundedMessage(stderr)))
    }
}

public final class TmuxAttachOutcomeObserver {
    private static let pendingLimit = 4096

    public private(set) var refusal: String?
    public private(set) var gone = false
    public private(set) var attached = false
    private var pending = ""

    public var settled: Bool { gone || attached }

    public var result: TmuxAttachOutcome? {
        if attached { return .attached }
        if gone { return .sessionMissing }
        if let refusal { return .refused(.other(refusal)) }
        return nil
    }

    public init() {}

    public func observe(_ data: String) {
        if settled { return }
        var text = pending + data
        text = scanMarkers(text)
        if gone { return }
        text = removingOSC9(text)
        let open = text.range(of: "\u{1b}]", options: .backwards)?.lowerBound
        let rest = open.map { text[..<$0] } ?? text[...]
        if rest.contains("\u{1b}[") {
            attached = true
            return
        }
        pending = open.map { String(text[$0...]) } ?? ""
        if pending.count > Self.pendingLimit { pending = "" }
    }

    private func scanMarkers(_ text: String) -> String {
        var searchStart = text.startIndex
        while let marker = text.range(of: "\u{1b}]9;", range: searchStart..<text.endIndex),
              let bell = text[marker.upperBound...].firstIndex(of: "\u{7}") {
            let osc = String(text[marker.lowerBound...bell])
            if osc == TmuxProvider.attachGoneMarker {
                gone = true
            } else if osc.hasPrefix(TmuxProvider.attachRefusedPrefix), refusal == nil {
                let reason = String(
                    osc.dropFirst(TmuxProvider.attachRefusedPrefix.count).dropLast())
                if matchesPattern(reason, "^[a-z0-9_]{1,40}$") {
                    refusal = reason
                }
            }
            searchStart = text.index(after: bell)
        }
        return text
    }

    private func removingOSC9(_ text: String) -> String {
        var result = ""
        var cursor = text.startIndex
        while cursor < text.endIndex {
            if let marker = text.range(of: "\u{1b}]9;", range: cursor..<text.endIndex) {
                if let bell = text[marker.upperBound...].firstIndex(of: "\u{7}") {
                    result += text[cursor..<marker.lowerBound]
                    cursor = text.index(after: bell)
                } else {
                    result += text[cursor...]
                    cursor = text.endIndex
                }
            } else {
                result += text[cursor...]
                break
            }
        }
        return result
    }
}
