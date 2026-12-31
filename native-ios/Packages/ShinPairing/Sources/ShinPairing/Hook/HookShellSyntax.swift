import Foundation
import ShinModels

/// Quoting and command builders shared by the Hook checks and the installer (notification_installer.dart,
/// notification_hook.dart, windows_private_acl.dart). Every builder is byte-for-byte the Flutter one.
public enum HookShellSyntax {
    /// POSIX single-quote word.
    public static func quote(_ value: String) -> String {
        "'" + value.replacingOccurrences(of: "'", with: "'\\''") + "'"
    }

    /// PowerShell single-quote word (`PowerShellQuote`, all five quote characters).
    public static func psQuote(_ value: String) -> String {
        PowerShellQuote.quote(value)
    }

    /// `powershell.exe … -EncodedCommand <base64 UTF-16LE>` with strict errors and UTF-8 output.
    public static func powerShell(_ script: String) -> String {
        let full = #"$env:PSModulePath="$PSHOME\Modules"; $ErrorActionPreference='Stop'; $ProgressPreference='SilentlyContinue'; "#
            + "[Console]::OutputEncoding=[Text.UTF8Encoding]::new($false); " + script
        var bytes = Data(capacity: full.utf16.count * 2)
        for unit in full.utf16 {
            bytes.append(UInt8(unit & 0xff))
            bytes.append(UInt8(unit >> 8))
        }
        return "powershell.exe -NoLogo -NoProfile -NonInteractive -EncodedCommand " + bytes.base64EncodedString()
    }

    /// The script inside an `-EncodedCommand`, or the command itself.
    public static func decodePowerShell(_ command: String) -> String {
        guard command.contains("-EncodedCommand "), let last = command.split(separator: " ").last,
              let data = Data(base64Encoded: String(last)) else { return command }
        let units = stride(from: 0, to: data.count - 1, by: 2).map { UInt16(data[$0]) | UInt16(data[$0 + 1]) << 8 }
        return String(decoding: units, as: UTF16.self)
    }

    /// Shared by installation and independent checks; tested in a real shell.
    public static let posixPlatformProbe = #"uname -s && uname -m && printf '%s\n' "$HOME""#
    public static let windowsPlatformProbe = powerShell(
        #"'Windows'; [System.Runtime.InteropServices.RuntimeInformation]::OSArchitecture.ToString(); $HOME"#
    )

    /// `curl` of the signed manifest on the host (bounded size and time).
    static func manifestDownload(windows: Bool) -> String {
        let url = HookRelease.origin + HookRelease.manifestPath
        let curl = "--fail --silent --show-error --proto '=https' --connect-timeout 10 --max-time 15 --max-filesize 60000 '\(url)'"
        return windows ? powerShell("curl.exe \(curl); exit $LASTEXITCODE") : "curl \(curl)"
    }
}

/// The installed Hook binary on a host (`~/.shinphony-agent/shinphony-hook-<sha>` or the older `agent-<sha>`).
public enum HookBinary {
    /// Selects the existing immutable file before running it; a failing command is never retried with the other name
    /// (setup and stdin requests have effects). Throws for anything but a 64-hex hash.
    public static func command(_ binary: String, _ arguments: String, windows: Bool = false) throws -> String {
        guard HookRelease.isHash(binary) else { throw HookCommandError.invalidIdentity }
        if windows {
            let root = "$env:USERPROFILE/.shinphony-agent"
            let current = "\(root)/shinphony-hook-\(binary).exe"
            let legacy = "\(root)/agent-\(binary).exe"
            return "& $(if (Test-Path -LiteralPath \"\(current)\" -PathType Leaf) { \"\(current)\" } else { \"\(legacy)\" }) \(arguments)"
        }
        let root = "$HOME/.shinphony-agent"
        let current = "\(root)/shinphony-hook-\(binary)"
        let legacy = "\(root)/agent-\(binary)"
        return "\"$(if test -x \"\(current)\"; then printf %s \"\(current)\"; else printf %s \"\(legacy)\"; fi)\" \(arguments)"
    }

    /// The newest helper a POSIX host has on disk, as a bare hash; `ls -t` is the only ordering and no path is printed
    /// (TF 159: an older pairing left no registry row).
    public static let discoveryCommand = #"ls -1t "$HOME/.shinphony-agent" 2>/dev/null"#
        + #" | grep -E "^(shinphony-hook-|agent-)[0-9a-f]{64}(\.exe)?$""#
        + #" | head -n 1"#
        + #" | sed -e "s/^shinphony-hook-//" -e "s/^agent-//" -e "s/\.exe$//""#

    /// The hash in an absolute `.shinphony-agent` path `status.executable` reports, or nil for any other shape.
    public static func binary(fromPath value: JSONValueLike?) -> String? {
        guard let path = value?.hookString?.replacingOccurrences(of: "\\", with: "/") else { return nil }
        guard path.hasPrefix("/") || path.range(of: "^[A-Za-z]:/", options: .regularExpression) != nil else { return nil }
        guard let regex = try? NSRegularExpression(pattern: #"/\.shinphony-agent/(?:shinphony-hook-|agent-)([a-f0-9]{64})(?:\.exe)?$"#),
              let match = regex.firstMatch(in: path, range: NSRange(path.startIndex..., in: path)),
              let range = Range(match.range(at: 1), in: path)
        else { return nil }
        return String(path[range])
    }
}

/// A value that may be a string (a `JSONValue` or a plain `String`).
public protocol JSONValueLike {
    var hookString: String? { get }
}

extension String: JSONValueLike {
    public var hookString: String? { self }
}

extension JSONValue: JSONValueLike {
    public var hookString: String? {
        if case let .string(text) = self { return text }
        return nil
    }
}

public enum HookCommandError: Error, Equatable, Sendable {
    case invalidIdentity
}

/// The host's platform from the probe (`uname -s`, `uname -m`, `$HOME`).
public struct HookPlatform: Equatable, Sendable {
    public let os: String
    public let arch: String
    public let home: String

    public init(os: String, arch: String, home: String) {
        self.os = os
        self.arch = arch
        self.home = home
    }

    public var windows: Bool { os == "windows" }
    public var target: String { "\(os)-\(arch)" }
    var unixHome: String { home.replacingOccurrences(of: "\\", with: "/") }
    /// Credentials and the setup journal.
    public var directory: String { unixHome + "/.shinphony-notify" }
    /// The Hook's own state and binaries.
    public var stateDirectory: String { unixHome + "/.shinphony-agent" }

    public static func parse(_ raw: String) throws -> HookPlatform {
        let lines = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            .replacingOccurrences(of: "\r\n", with: "\n").split(separator: "\n", omittingEmptySubsequences: false)
        guard lines.count == 3 else { throw HookInstallError("unsupported_platform") }
        let os: String
        switch lines[0].lowercased() {
        case "darwin": os = "darwin"
        case "linux": os = "linux"
        case "windows": os = "windows"
        default: throw HookInstallError("unsupported_platform")
        }
        let arch: String
        switch lines[1].lowercased() {
        case "x86_64", "amd64", "x64": arch = "amd64"
        case "aarch64", "arm64": arch = "arm64"
        default: throw HookInstallError("unsupported_platform")
        }
        let home = String(lines[2])
        guard !home.contains("\u{0}"),
              home.hasPrefix("/") || home.range(of: #"^[A-Za-z]:[\\/]"#, options: .regularExpression) != nil
        else { throw HookInstallError("unsupported_platform") }
        return HookPlatform(os: os, arch: arch, home: home)
    }
}

/// A Hook install or check failure with a fixed code; never remote text.
public struct HookInstallError: Error, Equatable, Sendable, CustomStringConvertible {
    public let code: String
    public init(_ code: String) { self.code = code }
    public var description: String { "Notification installation failed (\(code))" }
}

/// Private Windows folders and files (windows_private_acl.dart).
enum WindowsPrivateACL {
    static let identity = """
    $shI=[Security.Principal.WindowsIdentity]::GetCurrent();$shU=$shI.User.Value;$shA=[bool]($shI.Claims|?{$_.Value -eq 'S-1-5-32-544'})
    function shD($d){if($d){"D:P(A;OICI;FA;;;$shU)"}else{"D:P(A;;FA;;;$shU)"}}

    """
    static let repair = """
    function shR($p){for($q=$p;$q;$q=[IO.Path]::GetDirectoryName($q)){if((Test-Path -LiteralPath $q) -and ([IO.File]::GetAttributes($q) -band 1024)){return 1}};0}
    function shT($p,$d){if(shR $p){return 'reparse'};$i=if($d){[IO.DirectoryInfo]$p}else{[IO.FileInfo]$p};if(!$i.Exists){return 'type'};$a=$i.GetAccessControl('Owner,Access');$o=$a.GetOwner([Security.Principal.SecurityIdentifier]).Value;if($o -ne $shU -and !($shA -and $o -eq 'S-1-5-32-544')){return 'owner'};$x=$a.AreAccessRulesProtected;if($d -and !$x){return 'acl'};$r=@($a.GetAccessRules(1,1,[Security.Principal.SecurityIdentifier]));if(!$r){return 'acl'};foreach($e in $r){if($e.AccessControlType -ne 'Allow' -or $e.IdentityReference.Value -ne $shU){return 'acl'}};if($o -ne $shU -or !$x -or $r.Count -ne 1 -or $r[0].IsInherited -or $r[0].FileSystemRights -ne 'FullControl' -or [int]$r[0].InheritanceFlags -ne 3*[int][bool]$d -or [int]$r[0].PropagationFlags){return 'form'};'ok'}
    function shS($p,$d){$i=if($d){[IO.DirectoryInfo]$p}else{[IO.FileInfo]$p};$c=if($d){'Directory'}else{'File'};$s=New-Object "Security.AccessControl.${c}Security";$s.SetSecurityDescriptorSddlForm((shD $d));$i.SetAccessControl($s);$t=New-Object "Security.AccessControl.${c}Security";$t.SetOwner([Security.Principal.SecurityIdentifier]$shU);try{$i.SetAccessControl($t)}catch{}}
    function shF($p,$d){$r=shT $p $d;if($r -eq 'acl' -or $r -eq 'form'){shS $p $d;$r=shT $p $d};if($r -ne 'ok' -and $r -ne 'form'){[Console]::Error.WriteLine("unsafe_remote_path_$r");exit 1}}

    """
    static let create = """
    function shN($p){$s=New-Object Security.AccessControl.FileSecurity;$s.SetSecurityDescriptorSddlForm("O:$shU"+(shD 0));try{New-Object IO.FileStream($p,'CreateNew','Write,Synchronize','None',4096,'None',$s)}catch{exit 73}}

    """

    static func prelude(repair: Bool = false, create: Bool = false) -> String {
        identity + (repair ? Self.repair : "") + (create ? Self.create : "")
    }

    static func directory(_ dir: String) -> String {
        prelude(repair: true) + "$p=\(HookShellSyntax.psQuote(dir))\n"
            + "if(shR $p){[Console]::Error.WriteLine('unsafe_remote_path_reparse');exit 1}\n"
            + #"if(!(Test-Path -LiteralPath $p)){$s=New-Object Security.AccessControl.DirectorySecurity;$s.SetSecurityDescriptorSddlForm("O:$shU"+(shD 1));$null=[IO.Directory]::CreateDirectory($p,$s)}"# + "\n"
            + "shF $p 1\n"
    }

    static func sealFile(_ path: String) -> String {
        prelude(repair: true) + "shF \(HookShellSyntax.psQuote(path)) 0\n"
    }

    static func createFile(_ path: String) -> String {
        prelude(create: true) + "(shN \(HookShellSyntax.psQuote(path))).Dispose()\n"
    }
}

/// A helper this phone verified before, run from disk without the release server only after the host proves the
/// file is the pinned one: a private (700, own uid) real directory, a private regular file that is not a link and
/// has one hard link, and the pinned SHA-256 (ssh_key_installer.dart, NR-58 offline path).
public enum HookPinnedHelper {
    public static func path(_ platform: HookPlatform, hash: String) -> String {
        "\(platform.stateDirectory)/shinphony-hook-\(hash)"
    }

    /// Exits 0 only for the pinned file; never executes it.
    public static func validationCommand(_ platform: HookPlatform, hash: String) throws -> String {
        guard HookRelease.isHash(hash), !platform.windows else { throw HookCommandError.invalidIdentity }
        let darwin = platform.os == "darwin"
        let stat = darwin ? "stat -f" : "stat -c", mode = darwin ? "%Lp" : "%a", links = darwin ? "%l" : "%h"
        let digest = darwin ? "shasum -a 256" : "sha256sum"
        let q = HookShellSyntax.quote
        return "d=\(q(platform.stateDirectory)); b=\(q(path(platform, hash: hash))); "
            + "test -d \"$d\" && test ! -L \"$d\" && test \"$(\(stat) \(mode) \"$d\")\" = 700 && test \"$(\(stat) %u \"$d\")\" = \"$(id -u)\" && "
            + "test -f \"$b\" && test ! -L \"$b\" && test \"$(\(stat) \(mode) \"$b\")\" = 700 && test \"$(\(stat) %u \"$b\")\" = \"$(id -u)\" && "
            + "test \"$(\(stat) \(links) \"$b\")\" = 1 && test \"$(\(digest) \"$b\" | cut -d \" \" -f 1)\" = \"\(hash)\""
    }

    /// The pinned binary's path when the host proves it safe, else nil (the caller falls back to the signed release).
    public static func verify(_ shell: any HookShell, platform: HookPlatform, hash: String) async throws -> String? {
        let result = try await shell.run(try validationCommand(platform, hash: hash), input: nil)
        return result.code == 0 ? path(platform, hash: hash) : nil
    }
}
