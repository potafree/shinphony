import Foundation
import ShinL10n

/// The website guide for `slug` (`/docs/<slug>/` on shinphony.app).
public func shinphonyDocs(_ slug: String) -> URL {
    URL(string: "https://shinphony.app/docs/\(slug)/")!
}

/// D5: the compact post-pair Next Step pill — progress `done/total` and the one current action.
public struct NextStepPill: Equatable, Sendable {
    public let stepID: String
    public let title: String
    public let actionTitle: String
    public let done: Int
    public let total: Int

    public init(stepID: String, title: String, actionTitle: String, done: Int, total: Int) {
        self.stepID = stepID
        self.title = title
        self.actionTitle = actionTitle
        self.done = done
        self.total = total
    }

    public var progressText: String { "\(done)/\(total)" }
}

/// One onboarding step. A step once reached stays done (saved per install), so disconnecting later
/// does not undo the list (ON14).
public struct GettingStartedStep: Equatable, Sendable {
    public let id: String
    public let title: String
    public let body: String
    public let action: String
    public let docs: String
}

public enum GettingStarted {
    public static var steps: [GettingStartedStep] {
        [
            GettingStartedStep(id: "server", title: L10n.Onboarding.gsServerTitle,
                               body: L10n.Onboarding.gsServerBody,
                               action: L10n.Onboarding.gsServerAction, docs: "install-hook"),
            GettingStartedStep(id: "connect", title: L10n.Common.connect,
                               body: L10n.Onboarding.gsConnectBody,
                               action: L10n.Common.connect, docs: "first-connection"),
            GettingStartedStep(id: "secure", title: L10n.Onboarding.gsSecureTitle,
                               body: L10n.Onboarding.gsSecureBody,
                               action: L10n.Onboarding.gsSecureAction, docs: "first-connection"),
            GettingStartedStep(id: "session", title: L10n.Onboarding.gsSessionTitle,
                               body: L10n.Onboarding.gsSessionBody,
                               action: L10n.Onboarding.gsSessionTitle, docs: "workspaces"),
            GettingStartedStep(id: "notifications", title: L10n.Onboarding.gsNotificationsTitle,
                               body: L10n.Onboarding.gsNotificationsBody,
                               action: L10n.Onboarding.gsSetUp, docs: "notifications"),
            GettingStartedStep(id: "live", title: L10n.Onboarding.gsLiveTitle,
                               body: L10n.Onboarding.gsLiveBody,
                               action: L10n.Onboarding.gsSetUp, docs: "live-activities")
        ]
    }

    /// The Hook state that means this phone is paired for notifications (not just a running daemon).
    public static let pairedNotificationState = "Daemon running · phone paired"

    /// The notifications step is done once some computer's Hook reports this phone as paired.
    public static func notificationsReady(hostStates: [String]) -> Bool {
        hostStates.contains(pairedNotificationState)
    }

    /// Pure: which steps the app state completes now.
    public static func reached(hasServer: Bool, connected: Bool, hasSession: Bool,
                               notificationsReady: Bool, following: Bool,
                               secureLogin: Bool = false) -> Set<String> {
        var out = Set<String>()
        if hasServer { out.insert("server") }
        if connected { out.insert("connect") }
        if secureLogin { out.insert("secure") }
        if hasSession { out.insert("session") }
        if notificationsReady { out.insert("notifications") }
        if following { out.insert("live") }
        return out
    }
}

/// Saved Getting started progress on this install: ticks, Hide, and the skipped secure step.
public final class GettingStartedProgress {
    public static let dismissedKey = "gettingStarted.dismissed"
    public static let donePrefix = "gettingStarted.done."
    public static let skipSecureKey = "gettingStarted.skipSecure"

    public let prefs: OnboardingPrefs
    public private(set) var saved: Set<String>
    public private(set) var dismissed: Bool
    public private(set) var skipSecure: Bool

    public init(prefs: OnboardingPrefs) {
        self.prefs = prefs
        dismissed = prefs.bool(Self.dismissedKey) ?? false
        skipSecure = prefs.bool(Self.skipSecureKey) ?? false
        saved = Set(GettingStarted.steps.map(\.id).filter { prefs.bool(Self.donePrefix + $0) == true })
    }

    /// Ticks off `reached`; a tick is never undone. Returns the newly ticked ids.
    @discardableResult
    public func record(_ reached: Set<String>) -> Set<String> {
        let new = reached.subtracting(saved)
        for id in new { prefs.set(true, for: Self.donePrefix + id) }
        saved.formUnion(new)
        return new
    }

    public func hide() {
        dismissed = true
        prefs.set(true, for: Self.dismissedKey)
    }

    public func skipSecureLogin() {
        skipSecure = true
        prefs.set(true, for: Self.skipSecureKey)
    }

    /// The steps this phone lists: Live Activity only where supported; secure login only when the
    /// app offers it and a computer still logs in with a password or a device key.
    public func steps(liveSupported: Bool, secureAvailable: Bool) -> [GettingStartedStep] {
        GettingStarted.steps.filter { step in
            switch step.id {
            case "live": liveSupported
            case "secure": secureAvailable && !skipSecure
            default: true
            }
        }
    }

    public func next(in steps: [GettingStartedStep]) -> GettingStartedStep? {
        steps.first { !saved.contains($0.id) }
    }

    public func doneCount(in steps: [GettingStartedStep]) -> Int {
        steps.filter { saved.contains($0.id) }.count
    }

    /// The card shows until hidden or every listed step is done.
    public func isVisible(in steps: [GettingStartedStep]) -> Bool {
        !dismissed && next(in: steps) != nil
    }
}
