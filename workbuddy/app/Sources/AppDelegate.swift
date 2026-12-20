import UIKit

@main
@MainActor
final class AppDelegate: UIResponder, UIApplicationDelegate {
    func application(_ application: UIApplication,
                     didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]?) -> Bool {
        let manager = BackgroundKeepAliveManager.shared
        manager.launch()
        Gateway.shared.onChange = {
            manager.serviceChanged()
            NotificationCenter.default.post(name: .gatewayDidChange, object: nil)
        }
        Gateway.shared.start()
        return true
    }

    func applicationWillTerminate(_ application: UIApplication) {
        Gateway.shared.stopOnTermination()
    }
}

extension Notification.Name {
    static let gatewayDidChange = Notification.Name("WB2API.gatewayDidChange")
}

@MainActor
final class SceneDelegate: UIResponder, UIWindowSceneDelegate {
    var window: UIWindow?

    func scene(_ scene: UIScene, willConnectTo session: UISceneSession,
               options connectionOptions: UIScene.ConnectionOptions) {
        guard let windowScene = scene as? UIWindowScene else { return }
        let window = UIWindow(windowScene: windowScene)
        let panel = PanelViewController()
        window.rootViewController = panel
        self.window = window
        window.makeKeyAndVisible()
        BackgroundKeepAliveManager.shared.attach(to: panel.view)
    }

    func sceneDidBecomeActive(_ scene: UIScene) { BackgroundKeepAliveManager.shared.foreground() }
    func sceneDidEnterBackground(_ scene: UIScene) { BackgroundKeepAliveManager.shared.background() }
}
