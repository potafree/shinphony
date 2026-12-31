import Foundation

/// The working directory a shell reports with OSC 7 (`file://host/path`), as a path. Windows hosts send the drive
/// either as `/C:/dir` or percent-encoded with backslashes; both keep their drive and separators.
public enum TerminalDirectory {
    public static func path(fromOSC7 value: String) -> String? {
        guard let components = URLComponents(string: value), components.scheme?.lowercased() == "file" else {
            return value.hasPrefix("/") && !value.isEmpty ? value : nil
        }
        var path = components.percentEncodedPath.removingPercentEncoding ?? components.path
        let characters = Array(path)
        if characters.count >= 3, characters[0] == "/", characters[1].isLetter, characters[2] == ":" {
            path.removeFirst()
        }
        while path.count > 1, let last = path.last, last == "/" || last == "\\" {
            let trimmed = String(path.dropLast())
            if trimmed.count == 2, trimmed.last == ":" { break }
            path = trimmed
        }
        return path.isEmpty ? nil : path
    }

    /// The host an OSC 7 report names, lowercased; nil when it names none, or `localhost` (#958 PR C).
    public static func osc7Host(_ value: String) -> String? {
        guard let components = URLComponents(string: value), components.scheme?.lowercased() == "file",
              let host = components.host?.trimmingCharacters(in: .whitespaces).lowercased(),
              !host.isEmpty, host != "localhost" else { return nil }
        return host
    }
}
