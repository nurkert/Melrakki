import Flutter
import UIKit

@main
@objc class AppDelegate: FlutterAppDelegate, FlutterImplicitEngineDelegate {
  override func application(
    _ application: UIApplication,
    didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]?
  ) -> Bool {
    SystemNotices.shared.start()
    return super.application(application, didFinishLaunchingWithOptions: launchOptions)
  }

  func didInitializeImplicitFlutterEngine(_ engineBridge: FlutterImplicitEngineBridge) {
    GeneratedPluginRegistrant.register(with: engineBridge.pluginRegistry)
  }
}

/// Hands Matrix links from other apps to the app, see `SystemLinks` there. One
/// that opened the app waits here until somebody asks for it.
final class SystemLinks {
  static let shared = SystemLinks()

  private var channel: FlutterMethodChannel?
  private var waiting: String?
  private var isHeard = false

  func connect(_ messenger: FlutterBinaryMessenger) {
    channel = FlutterMethodChannel(name: "app/links", binaryMessenger: messenger)
    channel?.setMethodCallHandler { [weak self] call, result in
      guard let self, call.method == "take" else {
        return result(FlutterMethodNotImplemented)
      }
      self.isHeard = true
      result(self.waiting)
      self.waiting = nil
    }
  }

  func open(_ url: URL) {
    guard url.scheme?.lowercased() == "matrix" else { return }
    if isHeard {
      channel?.invokeMethod("open", arguments: url.absoluteString)
    } else {
      waiting = url.absoluteString
    }
  }
}
