import Flutter
import UIKit

class SceneDelegate: FlutterSceneDelegate {
  override func scene(
    _ scene: UIScene,
    willConnectTo session: UISceneSession,
    options connectionOptions: UIScene.ConnectionOptions
  ) {
    for entry in connectionOptions.urlContexts {
      Self.quickAction(entry.url)
    }
    super.scene(scene, willConnectTo: session, options: connectionOptions)
  }

  override func scene(_ scene: UIScene, openURLContexts contexts: Set<UIOpenURLContext>) {
    let remaining = Set(contexts.filter { !Self.quickAction($0.url) })
    if !remaining.isEmpty { super.scene(scene, openURLContexts: remaining) }
  }

  @discardableResult
  private static func quickAction(_ url: URL) -> Bool {
    guard url.scheme == "snap", url.host == "quick" else { return false }
    let kind = url.path.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
    guard ["income", "expense", "menu"].contains(kind) else { return false }
    UserDefaults.standard.set(kind, forKey: "snapQuickAction")
    NotificationCenter.default.post(name: Notification.Name("SnapQuickAction"), object: nil)
    return true
  }
}
