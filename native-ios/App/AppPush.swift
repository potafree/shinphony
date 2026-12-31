import AppWiring
import Foundation
import NotifyUI
import ShinNotify
import ShinRouting
import ShinStore
import UIKit
import UserNotifications

/// APNs permission and registration through UIKit and UserNotifications (NR-64 `PushPlatform`).
struct SystemPushPlatform: PushPlatform {
    func authorization() async -> PushAuthorization {
        switch await UNUserNotificationCenter.current().notificationSettings().authorizationStatus {
        case .notDetermined: return .notDetermined
        case .denied: return .denied
        case .authorized: return .authorized
        case .provisional: return .provisional
        case .ephemeral: return .ephemeral
        @unknown default: return .unknown
        }
    }

    func requestAuthorization() async throws -> Bool {
        try await UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound, .badge])
    }

    func registerForRemoteNotifications() async {
        await MainActor.run { UIApplication.shared.registerForRemoteNotifications() }
    }
}

/// The process's one push wiring, made before any scene so the app delegate's token callbacks have a target.
/// Its bundle id and lane come from Info.plist (`ShinNotificationLane`); a bad lane value leaves push off (fail
/// closed) rather than talking to the wrong relay lane.
enum AppPush {
    static let shared: AppPushWiring? = {
        let info = Bundle.main.infoDictionary ?? [:]
#if DEBUG
        let debug = true
#else
        let debug = false
#endif
        guard let config = try? AppNotifyConfig.fromInfo(
            bundleIdentifier: Bundle.main.bundleIdentifier, laneValue: info[NotificationLane.infoKey], isDebug: debug),
              let relay = try? RelayConfiguration.fromInfo(info["ShinNotifyRelayURL"], lane: config.lane)
        else { return nil }
        let keychain = KeychainStore(backend: SecurityKeychainBackend(groups: AppKeychain.groups()))
        return AppPushWiring(
            config: config, platform: SystemPushPlatform(),
            store: KeychainNotificationCredentialStore(keychain: keychain, lane: config.lane),
            transport: URLSessionRelayTransport(configuration: relay), hasPro: { false },
            purchaseProof: { throw RelayError("proof_unavailable") })
    }()
}

/// The notification-center delegate: foreground banners follow NR-67 (`decideForegroundPresentation`); a tap
/// is parsed once, with the question it carries, and queued until the coordinator is ready to route it.
@MainActor
final class AppNotificationCenterDelegate: NSObject, UNUserNotificationCenterDelegate {
    struct Tap {
        let tap: PushTap
        let question: TaskQuestion?
        var note: String?
    }

    private var pending: [Tap] = []
    var viewedSession: (() -> ViewedSession?)?
    /// NR-99c: a push shown while the app is in front goes to the Home rows (queued until the coordinator is ready).
    var onPresent: ((Tap) -> Void)? {
        didSet {
            guard let onPresent else { return }
            let queued = presented
            presented = []
            queued.forEach(onPresent)
        }
    }
    private var presented: [Tap] = []
    var onTap: ((Tap) -> Void)? {
        didSet {
            guard let onTap else { return }
            let queued = pending
            pending = []
            queued.forEach(onTap)
        }
    }

    nonisolated func userNotificationCenter(
        _ center: UNUserNotificationCenter, willPresent notification: UNNotification,
        withCompletionHandler completionHandler: @escaping (UNNotificationPresentationOptions) -> Void
    ) {
        let parsed = NotificationTapPayload.parse(
            notification.request.content.userInfo, deliveredAt: notification.date)
        let note = AppPushStatus.noteLine(notification.request.content.userInfo)
        let done = UncheckedCompletion(completionHandler)
        let box = UncheckedCompletion(parsed)
        Task { @MainActor in
            guard let parsed = box.value else { return done.value([]) }
            let tap = parsed.tap
            let seen = Tap(tap: tap, question: parsed.question, note: note)
            if let onPresent = self.onPresent { onPresent(seen) } else { self.presented.append(seen) }
            let decision = decideForegroundPresentation(tap: tap, viewed: self.viewedSession?())
            done.value(decision.showsBanner ? [.banner] : [])
        }
    }

    nonisolated func userNotificationCenter(
        _ center: UNUserNotificationCenter, didReceive response: UNNotificationResponse,
        withCompletionHandler completionHandler: @escaping () -> Void
    ) {
        let parsed = NotificationTapPayload.parse(
            response.notification.request.content.userInfo, deliveredAt: response.notification.date)
        let note = AppPushStatus.noteLine(response.notification.request.content.userInfo)
        let done = UncheckedCompletion(completionHandler)
        Task { @MainActor in
            if let parsed { self.deliver(Tap(tap: parsed.tap, question: parsed.question, note: note)) }
            done.value()
        }
    }

    func deliver(_ tap: Tap) {
        if let onTap { onTap(tap) } else { pending.append(tap) }
    }
}

private struct UncheckedPayload: @unchecked Sendable {
    let value: [String: Any]
    init(_ info: [AnyHashable: Any]) {
        var map: [String: Any] = [:]
        for (key, value) in info { if let key = key as? String { map[key] = value } }
        value = map
    }
}

private struct UncheckedCompletion<T>: @unchecked Sendable {
    let value: T
    init(_ value: T) { self.value = value }
}
