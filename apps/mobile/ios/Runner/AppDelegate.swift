import Flutter
import UIKit
import UserNotifications
import WatchConnectivity
import WidgetKit

@main
@objc class AppDelegate: FlutterAppDelegate, FlutterImplicitEngineDelegate {
  private var platformChannel: FlutterMethodChannel?
  private var widgetObserver: NSObjectProtocol?
  private let watchBridge = SnapWatchBridge()

  override func application(
    _ application: UIApplication,
    didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]?
  ) -> Bool {
    UNUserNotificationCenter.current().delegate = self
    return super.application(application, didFinishLaunchingWithOptions: launchOptions)
  }

  func didInitializeImplicitFlutterEngine(_ engineBridge: FlutterImplicitEngineBridge) {
    GeneratedPluginRegistrant.register(with: engineBridge.pluginRegistry)
    guard let registrar = engineBridge.pluginRegistry.registrar(forPlugin: "SnapPlatform")
    else { return }
    let channel = FlutterMethodChannel(name: "snap/platform", binaryMessenger: registrar.messenger())
    platformChannel = channel
    watchBridge.onChange = { [weak self] in
      self?.platformChannel?.invokeMethod("companionAvailable", arguments: nil)
    }
    watchBridge.start()
    if let observer = widgetObserver { NotificationCenter.default.removeObserver(observer) }
    widgetObserver = NotificationCenter.default.addObserver(
      forName: Notification.Name("SnapQuickAction"), object: nil, queue: .main
    ) { [weak self] _ in
      self?.platformChannel?.invokeMethod("quickActionAvailable", arguments: nil)
    }
    channel.setMethodCallHandler { call, result in
        let center = UNUserNotificationCenter.current()
        switch call.method {
        case "takeQuickAction":
          let action = UserDefaults.standard.string(forKey: "snapQuickAction")
          UserDefaults.standard.removeObject(forKey: "snapQuickAction")
          result(action)
        case "publishCompanion":
          let payload = call.arguments as? [String: Any] ?? [:]
          self.watchBridge.publish(payload)
          self.publishWidgetSummary(payload)
          result(nil)
        case "watchDrafts":
          result(self.watchBridge.drafts())
        case "ackWatchDraft":
          if let id = call.arguments as? String { self.watchBridge.acknowledge(id) }
          result(nil)
        case "reminderPermission":
          center.requestAuthorization(options: [.alert, .sound]) { granted, _ in
            DispatchQueue.main.async { result(granted) }
          }
        case "postGoalMilestone":
          guard let row = call.arguments as? [String: Any],
                let id = row["id"] as? String, let title = row["title"] as? String,
                let body = row["body"] as? String else {
            result(false)
            return
          }
          let content = UNMutableNotificationContent()
          content.title = title
          content.body = body
          if row["quiet"] as? Bool != true { content.sound = .default }
          center.add(UNNotificationRequest(identifier: id, content: content, trigger: nil)) { error in
            DispatchQueue.main.async { result(error == nil) }
          }
        case "replaceReminders":
          let rows = call.arguments as? [[String: Any]] ?? []
          center.getPendingNotificationRequests { existing in
            center.removePendingNotificationRequests(
              withIdentifiers: existing.map(\.identifier).filter { $0.hasPrefix("snap.") }
            )
            let operations = DispatchGroup()
            for row in rows {
              guard let id = row["id"] as? String, let value = row["when"] as? NSNumber,
                    let title = row["title"] as? String, let body = row["body"] as? String
              else { continue }
              let interval = Date(timeIntervalSince1970: value.doubleValue / 1000).timeIntervalSinceNow
              guard interval > 0 else { continue }
              let content = UNMutableNotificationContent()
              content.title = title
              content.body = body
              if row["quiet"] as? Bool != true { content.sound = .default }
              let trigger = UNTimeIntervalNotificationTrigger(timeInterval: interval, repeats: false)
              operations.enter()
              center.add(UNNotificationRequest(identifier: id, content: content, trigger: trigger)) { _ in
                operations.leave()
              }
            }
            operations.notify(queue: .main) { result(nil) }
          }
        default:
          result(FlutterMethodNotImplemented)
        }
      }
  }
  override func userNotificationCenter(
    _ center: UNUserNotificationCenter,
    willPresent notification: UNNotification,
    withCompletionHandler completionHandler: @escaping (UNNotificationPresentationOptions) -> Void
  ) {
    let request = notification.request
    if request.identifier.hasPrefix("goal.milestone.") || request.identifier.hasPrefix("snap.") {
      completionHandler(request.content.sound == nil ? [.banner, .list] : [.banner, .list, .sound])
      return
    }
    super.userNotificationCenter(center, willPresent: notification, withCompletionHandler: completionHandler)
  }

  private func publishWidgetSummary(_ payload: [String: Any]) {
    guard let group = UserDefaults(suiteName: "group.com.yeahhha31.snapMobile.widgets") else { return }
    let fields = ["labels", "balance", "budget", "goals", "widgetAccessUntil"]
    let summary = payload.filter { fields.contains($0.key) }
    let previous = group.dictionary(forKey: "summary") ?? [:]
    group.set(summary, forKey: "summary")
    let priorExpiry = (previous["widgetAccessUntil"] as? NSNumber)?.doubleValue ?? 0
    let refreshed = priorExpiry < Date().addingTimeInterval(3600).timeIntervalSince1970 * 1000
    let changed = !NSDictionary(dictionary: previous.filter { $0.key != "widgetAccessUntil" })
      .isEqual(to: summary.filter { $0.key != "widgetAccessUntil" })
    if changed || (refreshed && !summary.isEmpty) {
      WidgetCenter.shared.reloadTimelines(ofKind: "snap.finance")
    }
  }
}


private final class SnapWatchBridge: NSObject, WCSessionDelegate {
  var onChange: (() -> Void)?
  private var latest: [String: Any] = [:]
  private let storage = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
    .appendingPathComponent("snap-watch-drafts.plist")

  func start() {
    guard WCSession.isSupported() else { return }
    WCSession.default.delegate = self
    WCSession.default.activate()
  }

  func publish(_ payload: [String: Any]) {
    latest = payload
    guard WCSession.isSupported() else { return }
    let session = WCSession.default
    guard session.activationState == .activated, session.isPaired, session.isWatchAppInstalled
      else { return }
    try? session.updateApplicationContext(payload)
  }

  func drafts() -> [[String: Any]] {
    guard let data = try? Data(contentsOf: storage),
          let rows = try? PropertyListSerialization.propertyList(from: data, format: nil)
    else { return [] }
    return rows as? [[String: Any]] ?? []
  }

  private func write(_ drafts: [[String: Any]]) {
    do {
      try FileManager.default.createDirectory(at: storage.deletingLastPathComponent(), withIntermediateDirectories: true)
      let data = try PropertyListSerialization.data(fromPropertyList: drafts, format: .binary, options: 0)
      try data.write(to: storage, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
    } catch {
      NSLog("Unable to persist the Snap Watch queue")
    }
  }

  func acknowledge(_ id: String) {
    write(drafts().filter { ($0["id"] as? String) != id })
  }

  func session(_ session: WCSession, activationDidCompleteWith activationState: WCSessionActivationState, error: Error?) {
    DispatchQueue.main.async {
      self.publish(self.latest)
      self.onChange?()
    }
  }

  func sessionDidBecomeInactive(_ session: WCSession) {}

  func sessionDidDeactivate(_ session: WCSession) { session.activate() }

  func session(_ session: WCSession, didReceiveUserInfo userInfo: [String: Any]) {
    DispatchQueue.main.async {
      guard let id = userInfo["id"] as? String, UUID(uuidString: id) != nil,
            let owner = userInfo["owner"] as? String, !owner.isEmpty else { return }
      var queue = self.drafts()
      guard !queue.contains(where: { ($0["id"] as? String) == id }) else { return }
      queue.append(userInfo)
      self.write(queue)
      self.onChange?()
    }
  }
}
