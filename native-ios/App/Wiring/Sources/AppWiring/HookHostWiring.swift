import Foundation
import SettingsUI
import ShinModels
import ShinPairing

/// Read-only Hook status check and install-and-check operations returning structured `HookStatus` for `HookSetupModel`.
public protocol HookHostStatusOperating: Sendable {
    func checkHookStatus(hostId: String) async throws -> HookStatus
    func installHookStatus(hostId: String, progress: @escaping HookInstaller.Progress) async throws -> HookStatus
}

@MainActor
public enum HookHostWiring {
    public static func makeModel(
        hostId: String, operations: any HookHostStatusOperating, initialStatus: HookStatus = HookStatus(.unknown)
    ) -> HookSetupModel {
        HookSetupModel(
            prerequisite: false,
            initialStatus: initialStatus,
            check: { try await operations.checkHookStatus(hostId: hostId) },
            install: { progress in try await operations.installHookStatus(hostId: hostId, progress: progress) }
        )
    }

    public static func makeSecuritySummary(
        server: ServerProfile, supported: Bool, phaseRevoked: Bool = false
    ) -> TargetBoundSecuritySummary {
        let summary = TargetBoundSecuritySummary()
        let generation = summary.beginLoad(for: server.id)
        let hasDeviceKey = DeleteComputerWiring.deviceKeyID(of: server) != nil
        let bound = TargetBoundSecuritySummary.boundSummary(
            targetMatches: true,
            phaseRevoked: phaseRevoked,
            supported: supported && hasDeviceKey
        )
        summary.completeLoad(generation: generation, for: server.id, summary: bound)
        return summary
    }
}
