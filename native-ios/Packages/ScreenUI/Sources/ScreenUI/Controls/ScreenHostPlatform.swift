import Foundation
import ShinL10n
import ShinphonyRemoteScreen

/// The desktop OS on the far side of a Remote screen session (`uname -s` as stored by `M5RootHistory`).
/// Copy, permission names and setup steps differ per platform; a Linux or unknown host is never a Mac.
public enum ScreenHostPlatform: String, CaseIterable, Sendable, Equatable {
    case macOS
    case windows
    case linux
    case unknown

    public init(uname: String?) {
        let value = (uname ?? "").trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if value == "darwin" || value == "macos" {
            self = .macOS
        } else if value == "windows" || value.hasPrefix("mingw") || value.hasPrefix("msys") || value.hasPrefix("cygwin") {
            self = .windows
        } else if value == "linux" {
            self = .linux
        } else {
            self = .unknown
        }
    }

    /// What the Hook App runs on, in plain words ("the Mac", "this Linux computer").
    var computerPhrase: String {
        switch self {
        case .macOS: L10n.Screen.phraseMac
        case .windows: L10n.Screen.phraseWindows
        case .linux: L10n.Screen.phraseLinux
        case .unknown: L10n.Screen.phraseUnknown
        }
    }

    /// Shown when a computer has no desktop session to share (headless Linux, an SSH-only server).
    public static var headlessGuidance: String { L10n.Screen.headlessGuidance }
    /// `InputBlocked(true)` banner: the host refuses injected input for now.
    public var inputBlockedMessage: String {
        switch self {
        case .macOS: L10n.Screen.blockedMac
        case .windows: L10n.Screen.blockedWindows
        case .linux: L10n.Screen.blockedLinux
        case .unknown: L10n.Screen.blockedUnknown
        }
    }

    /// Permission summary row on the status sheet.
    func permissionSummary(screen: Bool, input: Bool) -> String {
        switch self {
        case .macOS:
            if screen && input { return L10n.Screen.permMacAll }
            return screen ? L10n.Screen.permMacInput : L10n.Screen.permMacScreen
        case .linux:
            if screen && input { return L10n.Screen.permLinuxAll }
            return screen ? L10n.Screen.permLinuxInput : L10n.Screen.permLinuxScreen
        case .windows, .unknown:
            if screen && input { return L10n.Screen.permAll }
            return screen ? L10n.Screen.permInput : L10n.Screen.permScreen
        }
    }

    /// A host Bye text, made accurate for the platform (the protocol's own texts were written for the Mac host).
    public static func byeMessage(
        for reason: ScreenHostByeReason,
        hostMessage: String?,
        platform: ScreenHostPlatform
    ) -> String {
        let fallback = (hostMessage?.isEmpty == false) ? hostMessage! : L10n.Screen.disconnected
        guard platform != .macOS, reason == .permissionMissing else { return fallback }
        switch platform {
        case .linux:
            return L10n.Screen.byeLinux
        case .windows:
            return L10n.Screen.byeWindows
        case .macOS, .unknown:
            return L10n.Screen.byeOther
        }
    }
}
