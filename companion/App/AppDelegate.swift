// The companion as an app of its own, as the overlay brings it: its start.
import UIKit

private func makeWindow(_ window: UIWindow) -> UIWindow {
    let window = companionWindow(window, StatusController())
    window.makeKeyAndVisible()
    return window
}

/// iOS 13 and later: the window comes from the scene (current iOS requires it).
@available(iOS 13, *)
@objc(SceneDelegate)
final class SceneDelegate: UIResponder, UIWindowSceneDelegate {
    var window: UIWindow?
    func scene(_ scene: UIScene, willConnectTo session: UISceneSession, options: UIScene.ConnectionOptions) {
        guard let scene = scene as? UIWindowScene else { return }
        window = makeWindow(UIWindow(windowScene: scene))
    }
}

@UIApplicationMain
final class AppDelegate: UIResponder, UIApplicationDelegate {
    var window: UIWindow?

    func application(_ application: UIApplication, didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]?) -> Bool {
        application.isIdleTimerDisabled = true
        // iOS 12 has no scenes: the window is the app's own.
        if #available(iOS 13, *) {} else { window = makeWindow(UIWindow(frame: UIScreen.main.bounds)) }
        return true
    }
}
