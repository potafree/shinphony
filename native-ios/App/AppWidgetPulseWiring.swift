import AppWiring
import Foundation
import Inventory
import ShinShared
import WidgetKit

/// All scenes share the same Keychain account and widget kind. Keep the gate
/// on the main actor so consecutive render and lifecycle events serialize.
@MainActor
private enum WidgetPulseSync {
    static var lastWrittenSnapshot: WidgetPulseSnapshot?
}

extension AppCoordinator {
    func syncWidgetPulse(tree: ConversationTree, needsYou: [AgentEntry], forceTimestampRefresh: Bool = false) {
        let now = Date()
        let isPrivate = (notificationPreviewSettings?.current == .none)
            || (PrivateNotificationShared.preview() == "none")
        let snapshot = WidgetPulseProjection.build(tree: tree, needsYou: needsYou,
                                                   privateMode: isPrivate, now: now)
        let pulsesByHost = LiveActivityLocalBoard.buildPulsesByHost(
            tree: tree,
            needsYou: needsYou,
            privateMode: isPrivate,
            now: now
        )
        m4.liveActivity?.syncLocalPulses(
            pulsesByHost,
            privateMode: isPrivate,
            now: now,
            force: forceTimestampRefresh
        )
        if let previous = WidgetPulseSync.lastWrittenSnapshot, previous.isContentEqual(to: snapshot) {
            guard forceTimestampRefresh, snapshot.updatedAt - previous.updatedAt >= 60 else { return }
        }
        guard WidgetPulseStore.save(snapshot) else { return }
        WidgetPulseSync.lastWrittenSnapshot = snapshot
        WidgetCenter.shared.reloadTimelines(ofKind: WidgetPulseConstants.widgetKind)
    }

    func flushWidgetPulseForBackground() {
        // railUrgentEntries is private to the coordinator. Reuse the same
        // push projection to recover its current urgent entries.
        let needsYou = m4.pushStatus.map { HomePushStatus.apply(tree, views: $0.views(servers.map(\.id))).needsYou } ?? []
        syncWidgetPulse(tree: tree, needsYou: needsYou, forceTimestampRefresh: true)
    }
}
