import Foundation
import SettingsUI
import ShinL10n
import ShinPairing

/// NR-99b: Security ▸ Paired Devices over a computer's pairing list (NR-57 `HostPairingsSheetModel`). The last list a
/// Hook reach read is used when there is one; otherwise a read-only check asks the computer. Remove retires the chosen
/// pairings on the computer and keeps the board current.
@MainActor
public enum PairedDevicesWiring {
    public struct Page {
        /// nil = no other pairings (or the list could not be read; then `note` says why).
        public let model: HostPairingsSheetModel?
        public let note: String?
    }

    public static func page(
        hostId: String, hostName: String?, board: HostPairingsBoard,
        read: (@Sendable (String) async throws -> HostPairingsReport?)?,
        retire: (@Sendable (String, [String]) async throws -> HostPairingsReport)?,
        now: Date = Date()
    ) async -> Page {
        var report = board.report(hostId)
        var note: String?
        if report == nil {
            if let read {
                do {
                    report = try await read(hostId)
                    if let report { board.put(report) }
                } catch let error as NotificationInstallError {
                    note = L10n.Wiring.pairingListUnreadableCode(error.code)
                } catch {
                    note = L10n.Wiring.pairingListUnreadable
                }
            } else {
                note = L10n.Wiring.notificationsOffInBuild
            }
        }
        guard let report else { return Page(model: nil, note: note) }
        let model = HostPairingsSheetModel(report: report, hostName: hostName, now: now, onRetire: { profiles in
            guard let retire else { throw NotificationInstallError(code: "notifications_off_in_this_build") }
            let after = try await retire(hostId, profiles)
            board.put(after)
            return after
        })
        return Page(model: model, note: nil)
    }
}
