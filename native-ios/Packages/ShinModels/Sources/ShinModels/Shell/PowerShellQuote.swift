/// Quoting for PowerShell (5.1 and 7) command lines and scripts (lib/src/powershell_quote.dart).
///
/// PowerShell ends a single-quoted string at any of five characters: the ASCII apostrophe and U+2018–U+201B
/// (‘ ’ ‚ ‛). Inside such a string two adjacent quote characters stand for the second one, so doubling every one
/// of the five keeps a value one literal with its exact characters. Escaping only the ASCII apostrophe let a name
/// such as `a’; calc.exe; ‘.txt` run code (audit #604 F-P0-4). Every PowerShell call site uses this one function.
public enum PowerShellQuote {
    /// `value` as one single-quoted PowerShell literal.
    public static func quote(_ value: String) -> String {
        var out = String.UnicodeScalarView()
        out.append("'")
        for scalar in value.unicodeScalars {
            if isSingleQuote(scalar) { out.append(scalar) }
            out.append(scalar)
        }
        out.append("'")
        return String(out)
    }

    /// True for the characters PowerShell reads as a single quote.
    public static func isSingleQuote(_ scalar: Unicode.Scalar) -> Bool {
        scalar == "'" || (0x2018...0x201B).contains(scalar.value)
    }
}
