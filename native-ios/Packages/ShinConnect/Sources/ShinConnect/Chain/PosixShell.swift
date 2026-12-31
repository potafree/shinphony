/// POSIX shell quoting for every command that crosses a shell on a remote host.
public enum PosixShell {
    /// Single-quotes `value` so one shell reads it back unchanged.
    public static func quote(_ value: String) -> String {
        value.isEmpty ? "''" : "'" + value.replacingOccurrences(of: "'", with: #"'"'"'"#) + "'"
    }

    /// `value` as one shell word: unchanged when every character is safe, otherwise quoted.
    public static func word(_ value: String) -> String {
        guard !value.isEmpty, value.unicodeScalars.allSatisfy(isSafe) else { return quote(value) }
        return value
    }

    private static func isSafe(_ scalar: Unicode.Scalar) -> Bool {
        switch scalar {
        case "A"..."Z", "a"..."z", "0"..."9", "_", ".", ",", ":", "/", "@", "%", "+", "=", "-": true
        default: false
        }
    }
}
