import Foundation
import ShinL10n

/// The quiet "Connection" row of the status sheet (#939 PR-A3, spec §6.3, OD-7). Every value is neutral
/// (`theme.textSecondary`): an SSH tunnel is secure and healthy, never a warning.
public struct ScreenTransportDisclosure: Sendable, Equatable {
    public var mode: ScreenTransportMode
    /// The SSH round trip the host reports (0 = not known yet).
    public var sshRttMs: Int

    public init(mode: ScreenTransportMode, sshRttMs: Int) {
        self.mode = mode
        self.sshRttMs = sshRttMs
    }

    /// "Direct (UDP) · 18 ms", "SSH · Checking UDP…" or "SSH tunnel · 42 ms".
    public var text: String {
        switch mode {
        case let .udpActive(rttMs):
            return L10n.Screen.transportUDP(rttMs)
        case .probingUDP, .roamingReprobe:
            return L10n.Screen.transportCheckingUDP
        case .sshOnly, .fallbackSSH:
            return sshRttMs > 0 ? L10n.Screen.transportSSH(sshRttMs) : L10n.Screen.transportSSHPlain
        }
    }
}

@MainActor
public extension ScreenSessionController {
    /// The status sheet's Connection row while connected (nil otherwise: the row is hidden).
    var transportDisclosure: ScreenTransportDisclosure? {
        guard state == .connected || state == .paused else { return nil }
        return ScreenTransportDisclosure(mode: transportMode, sshRttMs: sshRttMs)
    }
}
