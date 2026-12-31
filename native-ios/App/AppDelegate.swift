import AppShell
import AppWiring
import ShinNotify
import UIKit
import UserNotifications

@main
final class AppDelegate: UIResponder, UIApplicationDelegate {
    let lifecycle = ShellLifecyclePhaseSource(.inactive)
    private var lifecycleObserver: ShellLifecycleObserver?
    /// NR-99: notification taps and foreground banners; set before launch finishes so a launching tap is kept.
    let notifications = AppNotificationCenterDelegate()
    /// NR-99: the process's ActivityKit side (one followed activity, its token registration, push-to-start).
    private(set) lazy var liveActivity = AppLiveActivityBridge()

    func application(
        _ application: UIApplication,
        didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]?
    ) -> Bool {
        LaunchTiming.mark("app.didFinishLaunching")
        lifecycle.set(ShellLifecycleObserver.phase(for: application.applicationState))
        lifecycleObserver = ShellLifecycleObserver(source: lifecycle)
        UNUserNotificationCenter.current().delegate = notifications
#if DEBUG
        // NR-HITCH B scene: main-thread frame gaps and stall stacks to Library/Caches (see AppFrameGapLog).
        AppFrameGapLog.startIfRequested()
        DebugKeychainInventoryRunner.dumpIfRequested()
        // B7 only (Debug builds): `simctl push` needs notifications allowed, and the app asks for that only together
        // with relay registration. The scene passes this argument and taps Allow; Release never contains it.
        if ProcessInfo.processInfo.arguments.contains("-ShinUITestAskNotifications") {
            Task { _ = try? await UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound, .badge]) }
        }
#endif
        _ = liveActivity
        // A device that already allowed notifications re-registers on every launch, so a rotated APNs token
        // reaches the relay (`PUT /v1/device`) without opening Settings.
        if let push = AppPush.shared {
            Task {
                let status = await push.registration.status()
                if [.authorized, .provisional, .ephemeral].contains(status.authorization) {
                    application.registerForRemoteNotifications()
                }
            }
        }
        return true
    }

    func application(_ application: UIApplication, didRegisterForRemoteNotificationsWithDeviceToken deviceToken: Data) {
        guard let push = AppPush.shared else { return }
        Task { await push.registration.didRegister(deviceToken: deviceToken) }
    }

    func application(_ application: UIApplication, didFailToRegisterForRemoteNotificationsWithError error: Error) {
        guard let push = AppPush.shared else { return }
        Task { await push.registration.didFailToRegister() }
    }

    func application(
        _ application: UIApplication,
        configurationForConnecting connectingSceneSession: UISceneSession,
        options: UIScene.ConnectionOptions
    ) -> UISceneConfiguration {
        UISceneConfiguration(name: "Default Configuration", sessionRole: connectingSceneSession.role)
    }
}
