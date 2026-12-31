import AppShell
import ShinDesign
import ShinL10n
import ShinStore
import UIKit

final class SceneDelegate: UIResponder, UIWindowSceneDelegate {
    var window: UIWindow?
    private var coordinator: AppCoordinator?

    func scene(
        _ scene: UIScene,
        willConnectTo session: UISceneSession,
        options connectionOptions: UIScene.ConnectionOptions
    ) {
        guard let windowScene = scene as? UIWindowScene else { return }
        ShinL10n.setLanguage(AppLanguageBootstrap.bootstrapStartupLanguage(), notify: false)
        let window = AppWindow(windowScene: windowScene)
        ShellAppearance.applyTint(to: window) // R7d: sheets and alerts take the App accent, not system blue
        let dark = windowScene.traitCollection.userInterfaceStyle != .light
        let coordinator = AppCoordinator(
            theme: ShellAppearance.uiTheme(dark: dark),
            container: ShellLayout.container(
                for: ShellIdiom(windowScene.traitCollection.userInterfaceIdiom),
                screenSize: windowScene.screen.bounds.size))
        window.rootViewController = coordinator.shell
        window.coordinator = coordinator
        coordinator.window = window
        coordinator.shell.view.accessibilityIdentifier = AppIdentifiers.root
        window.makeKeyAndVisible()
        self.window = window
        self.coordinator = coordinator
        #if DEBUG
        // #891: `tool/ui_atlas.py` launches with `-ShinAtlasScene <id>`; mount the deterministic atlas scene.
        if let scene = DebugAtlasScenes.sceneID(),
           let atlas = DebugAtlasScenes.makeRoot(for: scene, windowScene: windowScene) {
            window.rootViewController = atlas
            updateFolds(in: windowScene)
            return
        }
        // #865 Wave 0B: `tool/store_capture_130.sh` launches with `-ShinStoreDemoScene <id>`; the demo router
        // mounts the real controllers over in-memory fixtures instead of starting the coordinator.
        if let scene = DebugStoreDemoScenes.sceneID(),
           let demo = DebugStoreDemoScenes.makeRoot(for: scene, windowScene: windowScene) {
            window.rootViewController = demo
            updateFolds(in: windowScene)
            return
        }
        #endif
        if let app = UIApplication.shared.delegate as? AppDelegate {
            coordinator.start(lifecycle: app.lifecycle, notifications: app.notifications, liveActivity: app.liveActivity)
        }
        updateFolds(in: windowScene)
        // NR-99: a pairing or Live Activity link that launched the app.
        for context in connectionOptions.urlContexts { coordinator.openURL(context.url) }
    }

    /// R2c/#811: the front connected session is kept as a Home card snapshot (one bounded sync capture, only when
    /// it is dirty since its last capture, #979 PW-C2) when the app leaves, so returning Home shows real terminal
    /// cards without a cold capture; the snapshot index is persisted once (#680).
    func sceneDidEnterBackground(_ scene: UIScene) {
        coordinator?.captureActiveSnapshotsForBackground()
        coordinator?.flushWidgetPulseForBackground()
    }

    func scene(_ scene: UIScene, openURLContexts URLContexts: Set<UIOpenURLContext>) {
        for context in URLContexts { coordinator?.openURL(context.url) }
    }

    func windowScene(
        _ windowScene: UIWindowScene,
        didUpdate previousCoordinateSpace: any UICoordinateSpace,
        interfaceOrientation previousInterfaceOrientation: UIInterfaceOrientation,
        traitCollection previousTraitCollection: UITraitCollection
    ) {
        updateFolds(in: windowScene)
    }

    private func updateFolds(in windowScene: UIWindowScene) {
        guard let window, let coordinator else { return }
        let frame = window.convert(window.bounds, to: windowScene.screen.coordinateSpace)
        let folds = ShellFold.local([], windowFrame: ShellRect(frame))
        coordinator.shell.updateFolds(folds)
        coordinator.updateScreenFolds(folds)
    }
}
