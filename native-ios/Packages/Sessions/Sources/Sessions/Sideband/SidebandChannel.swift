import Foundation

/// How a persistent sideband shell ended.
public enum SidebandChannelClose: Equatable, Sendable {
    case ended
    case failed(String)

    public var describe: String {
        switch self {
        case .ended: return "ended"
        case .failed(let message): return message
        }
    }
}

/// One long-lived shell channel (port of the Dart `SSHSession` behind
/// `PersistentSshCommandRunner`). Production wraps one SSH `exec /bin/sh`
/// channel; tests use a scripted fake. Callbacks fire on whatever thread
/// the transport delivers on.
public protocol PersistentShellChannel: AnyObject, Sendable {
    func installHandlers(onData: @escaping @Sendable (Data) -> Void,
                         onStderr: @escaping @Sendable (Data) -> Void,
                         onClose: @escaping @Sendable (SidebandChannelClose) -> Void)
    func send(_ data: Data) throws
    func close()
}

/// Typed failures of `PersistentCommandRunner`.
public enum SidebandError: Error, Equatable, Sendable {
    case closed
    case timeout
    case channelDied(String)
    case openFailed(String)
    case writeFailed(String)
    case commandFailed(status: Int, output: String, stderr: String)
    case outputTooLarge(limit: Int)
}

public struct SidebandCommandResult: Equatable, Sendable {
    public var output: String
    public var status: Int
    public var stderr: String

    public init(output: String, status: Int, stderr: String) {
        self.output = output
        self.status = status
        self.stderr = stderr
    }
}

/// The end-of-command frame. Each command runs as
/// `( cmd ) </dev/null; shinphony_status=$?; printf '\n\036<token>:%s\037\n' "$shinphony_status"`;
/// stdin is /dev/null so a command reading stdin cannot block the shell
/// or consume bytes meant for it (stdout/stderr pass through).
/// the token is random per command, and only a whole line exactly
/// `\036<token>:<digits>\037` ends the wait — output that contains a
/// previous token, or the current token inline, cannot forge it.
public enum SidebandMarker {
    public static func framed(command: String, token: String) -> String {
        "( \(command) ) </dev/null; shinphony_status=$?; "
            + "printf '\\n\\036\(token):%s\\037\\n' \"$shinphony_status\"\n"
    }

    public struct Parsed: Equatable {
        /// Byte offset of the `\036` starting the marker line.
        public var lineStart: Int
        public var status: Int
    }

    /// Find the first whole-line `\036token:<digits>\037` at or after `from`.
    /// A match must start at a line boundary (previous byte `\n`, or offset
    /// 0) and end at a line boundary (`\n` or end of buffer).
    public static func parse(bytes: [UInt8], token: String, from: Int) -> Parsed? {
        var needle: [UInt8] = [0x1e]
        needle.append(contentsOf: token.utf8)
        needle.append(0x3a)
        var i = max(from, 0)
        while i < bytes.count {
            defer { i += 1 }
            guard bytes[i] == 0x1e else { continue }
            guard i == 0 || bytes[i - 1] == 0x0a else { continue }
            guard i + needle.count <= bytes.count,
                  Array(bytes[i..<(i + needle.count)]) == needle else { continue }
            var j = i + needle.count
            var status = 0
            var digits = 0
            var negative = false
            if j < bytes.count, bytes[j] == 0x2d { negative = true; j += 1 }
            while j < bytes.count, bytes[j] >= 0x30, bytes[j] <= 0x39 {
                digits += 1
                if digits > 10 { break }
                status = status * 10 + Int(bytes[j] - 0x30)
                j += 1
            }
            guard digits >= 1, digits <= 10, j < bytes.count, bytes[j] == 0x1f else { continue }
            let after = j + 1
            guard after == bytes.count || bytes[after] == 0x0a else { continue }
            return Parsed(lineStart: i, status: negative ? -status : status)
        }
        return nil
    }
}
