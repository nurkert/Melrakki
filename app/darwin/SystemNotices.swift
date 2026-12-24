// SPDX-License-Identifier: AGPL-3.0-or-later
import UserNotifications

#if os(iOS)
  import Flutter
  import UIKit
#else
  import Cocoa
  import FlutterMacOS
#endif

/// Shows and withdraws notices for `ChannelNotices` in the app. The same file
/// for iOS and macOS. It decides nothing, and it logs nothing.
final class SystemNotices: NSObject, UNUserNotificationCenterDelegate {
  static let shared = SystemNotices()

  private let center = UNUserNotificationCenter.current()
  private var channel: FlutterMethodChannel?
  private var waiting: String?
  private var isHeard = false

  /// Before the app has finished launching, or the click that has started it
  /// is lost.
  func start() {
    center.delegate = self
  }

  func connect(_ messenger: FlutterBinaryMessenger) {
    start()
    channel = FlutterMethodChannel(name: "app/notices", binaryMessenger: messenger)
    channel?.setMethodCallHandler { [weak self] call, result in
      guard let self else { return result(nil) }
      switch call.method {
      case "take":
        self.isHeard = true
        result(self.waiting)
        self.waiting = nil
      case "permission":
        self.readPermission(result)
      case "ask":
        self.center.requestAuthorization(options: [.alert, .sound]) { _, _ in
          self.readPermission(result)
        }
      case "settings":
        self.openSettings()
        result(nil)
      case "show":
        self.show(call.arguments as? [String: Any] ?? [:], result)
      case "withdraw":
        self.withdraw(call.arguments as? String ?? "")
        result(nil)
      case "withdrawAll":
        self.center.removeAllPendingNotificationRequests()
        self.center.removeAllDeliveredNotifications()
        result(nil)
      default:
        result(FlutterMethodNotImplemented)
      }
    }
  }

  private func readPermission(_ result: @escaping FlutterResult) {
    center.getNotificationSettings { settings in
      let name: String
      switch settings.authorizationStatus {
      case .notDetermined: name = "open"
      case .denied: name = "refused"
      default: name = "granted"
      }
      DispatchQueue.main.async { result(name) }
    }
  }

  private func show(_ notice: [String: Any], _ result: @escaping FlutterResult) {
    guard let id = notice["id"] as? String, let title = notice["title"] as? String
    else { return result(nil) }
    let isLoud = notice["alert"] as? String == "loud"
    let content = UNMutableNotificationContent()
    content.title = title
    content.body = notice["text"] as? String ?? ""
    content.threadIdentifier = id
    content.sound = isLoud ? .default : nil
    content.interruptionLevel = isLoud ? .active : .passive
    let add = { [center] in
      center.add(UNNotificationRequest(identifier: id, content: content, trigger: nil)) { _ in
        DispatchQueue.main.async { result(nil) }
      }
    }
    guard notice["alert"] as? String == "update" else { return add() }
    center.getDeliveredNotifications { [weak self] delivered in
      if delivered.contains(where: { $0.request.identifier == id }) { return add() }
      // It was put away. Or it is only just coming, with words that are wrong
      // by now, and then it must not stay.
      self?.withdraw(id)
      DispatchQueue.main.async { result(nil) }
    }
  }

  private func withdraw(_ id: String) {
    center.removePendingNotificationRequests(withIdentifiers: [id])
    center.removeDeliveredNotifications(withIdentifiers: [id])
  }

  private func openSettings() {
    #if os(iOS)
      let address: String
      if #available(iOS 16.0, *) {
        address = UIApplication.openNotificationSettingsURLString
      } else {
        address = UIApplication.openSettingsURLString
      }
      URL(string: address).map { UIApplication.shared.open($0) }
    #else
      let id = Bundle.main.bundleIdentifier ?? ""
      URL(string: "x-apple.systempreferences:com.apple.Notifications-Settings.extension?id=\(id)")
        .map { _ = NSWorkspace.shared.open($0) }
    #endif
  }

  /// The system asks only while the app is in front. It would show nothing
  /// then, although another chat may be open.
  func userNotificationCenter(
    _ center: UNUserNotificationCenter, willPresent notification: UNNotification,
    withCompletionHandler completionHandler: @escaping (UNNotificationPresentationOptions) -> Void
  ) {
    let isLoud = notification.request.content.sound != nil
    completionHandler(isLoud ? [.banner, .list, .sound] : [.list])
  }

  func userNotificationCenter(
    _ center: UNUserNotificationCenter, didReceive response: UNNotificationResponse,
    withCompletionHandler completionHandler: @escaping () -> Void
  ) {
    if response.actionIdentifier == UNNotificationDefaultActionIdentifier {
      let id = response.notification.request.identifier
      DispatchQueue.main.async { self.open(id) }
    }
    completionHandler()
  }

  private func open(_ id: String) {
    #if os(macOS)
      // The system brings the app to the front, but no window out of the Dock.
      NSApp.windows.first { $0.isMiniaturized }?.deminiaturize(nil)
    #endif
    if isHeard {
      channel?.invokeMethod("open", arguments: id)
    } else {
      waiting = id
    }
  }
}
