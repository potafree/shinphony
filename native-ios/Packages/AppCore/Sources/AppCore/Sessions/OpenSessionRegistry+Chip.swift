import Foundation
import ShinModels

extension OpenSessionRegistry {
    /// One chip is on screen at a time: a new one replaces the old one and starts its time again. It goes away by
    /// itself after `SessionPolicy.helperChipLifetime`, or as soon as the person types into the session.
    public func showHelperChip(on id: String, helper: RemoteSessionTarget) async {
        let chip = helper.withoutNotification()
        guard let index = index(id), chip.isValid else { return }
        for other in entries.indices { entries[other].session.helperChip = nil }
        entries[index].session.helperChip = chip
        publish()
        chipCount += 1
        let number = chipCount
        let clock = services.clock
        let lifetime = policy.helperChipLifetime
        chipTimer?.cancel()
        chipTimer = Task { [weak self] in
            guard (try? await clock.sleep(for: lifetime)) != nil else { return }
            await self?.chipExpired(number)
        }
        await entries[index].live.notifyNextInput { [weak self] in
            await self?.chipTyped(id, number)
        }
    }

    /// The helper is a target like any other: when it is already open its session comes to the front (D13).
    public func openHelperChip(of id: String) async -> OpenSession? {
        guard let index = index(id), let chip = entries[index].session.helperChip else { return nil }
        let serverID = entries[index].session.serverID
        clearChips()
        return await open(OpenRequest(serverID: serverID, target: chip, entry: .tap))
    }

    public func dismissHelperChip(of id: String) {
        guard let index = index(id), entries[index].session.helperChip != nil else { return }
        clearChips()
    }

    private func chipExpired(_ number: Int) {
        guard number == chipCount else { return }
        clearChips()
    }

    private func chipTyped(_ id: String, _ number: Int) {
        guard number == chipCount else { return }
        dismissHelperChip(of: id)
    }

    private func clearChips() {
        chipTimer?.cancel()
        chipTimer = nil
        var cleared = false
        for index in entries.indices where entries[index].session.helperChip != nil {
            entries[index].session.helperChip = nil
            cleared = true
        }
        if cleared { publish() }
    }
}
