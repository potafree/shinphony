import AppWiring
import HomeUI
import NotifyUI
import Inventory
import ShinRouting
import UIKit
import UserNotifications

/// NR-99c: pushes into the Home rows (Working, Done, Approval, Failed, a note line, Needs you), the session-list line
/// of a tap that fell back to a computer's sessions, and the delivered-notification sweep on launch and resume.
extension AppCoordinator {
    func startPushStatus() {
        guard m4.pushStatus == nil else { return }
        let status = AppPushStatus(center: UNUserNotificationCenter.current())
        status.onChange = { [weak self] in self?.renderPushStatus() }
        m4.pushStatus = status
        // A push shown in front reaches the rows; a tap is recorded by `handleTap`.
        m4.notifications?.onPresent = { [weak self] seen in
            self?.recordPush(seen.tap, note: seen.note, question: seen.question)
        }
        let ids = Set(servers.map(\.id))
        Task { await status.serversLoaded(ids) }
    }

    func recordPush(_ tap: PushTap, note: String?, question: TaskQuestion?) {
        m4.pushStatus?.record(tap, body: note, question: question?.text)
    }

    func withPushStatus(_ tree: ConversationTree) -> HomePushStatusResult {
        let result = m4.pushStatus.map { HomePushStatus.apply(tree, views: $0.views(servers.map(\.id))) }
            ?? HomePushStatusResult(tree: tree, needsYou: [])
        syncWidgetPulse(tree: result.tree, needsYou: result.needsYou)
        return result
    }

    /// The store learned something: Home re-renders with the same inputs.
    private func renderPushStatus() {
        render()
    }

    /// A tap that fell back to a computer's sessions: Home is that list; it says why, once, under the computer.
    func showListNote(_ spec: ServerListSpec) {
        m4.listNote = HomeListNote(hostId: spec.hostId, text: spec.note, prefer: spec.prefer)
        render()
        showList()
    }

    /// A Home row that only a push knows ("From notifications" or Needs you): its route opens like a tap, a
    /// route-less one stays on Home (it names nothing to open; D12).
    func selectPushRow(_ id: String) -> Bool {
        m4.listNote = nil
        guard let status = m4.pushStatus else { return false }
        let views = status.views(servers.map(\.id))
        let found = HomePushStatus.row(forTreeId: id, in: views)
            ?? views.lazy.compactMap { host, view in
                view.conversations.first { $0.id == id }.map { (hostId: host, row: $0) }
            }.first
        guard let found else { return false }
        guard let route = found.row.route, !route.route.isEmpty else { return true }
        let tap = PushTap(hostId: found.hostId, eventId: route.route, status: found.row.needsYou ? "attention" : "completed",
                          context: route, agent: found.row.agent, session: found.row.agentSession)
        // Not `handleTap`: the row is what the app already knows; opening it records nothing new.
        Task { await self.m4.taps?.handle(tap) }
        return true
    }
}
