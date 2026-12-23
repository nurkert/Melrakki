import Cocoa
import FlutterMacOS

class MainFlutterWindow: NSWindow {
  private let systemLock = SystemLock()
  private var controls: WindowFrame?

  override func awakeFromNib() {
    let flutterViewController = FlutterViewController()
    let windowFrame = self.frame
    self.contentViewController = flutterViewController
    self.setFrame(windowFrame, display: true)

    RegisterGeneratedPlugins(registry: flutterViewController)
    FlutterEventChannel(
      name: "app/system_lock",
      binaryMessenger: flutterViewController.engine.binaryMessenger
    ).setStreamHandler(systemLock)
    controls = WindowFrame(window: self, content: flutterViewController)

    super.awakeFromNib()
  }

  override func sendEvent(_ event: NSEvent) {
    if controls?.take(event) != true { super.sendEvent(event) }
  }
}

/// Reports that the screen locks, the Mac sleeps or another user takes over.
/// Heard by `SystemLockEvents` in `app_vault`.
class SystemLock: NSObject, FlutterStreamHandler {
  private var sink: FlutterEventSink?

  func onListen(withArguments arguments: Any?, eventSink: @escaping FlutterEventSink) -> FlutterError? {
    sink = eventSink
    // Not documented by Apple, but the only sign of a locked screen on macOS.
    DistributedNotificationCenter.default().addObserver(
      self, selector: #selector(report), name: Notification.Name("com.apple.screenIsLocked"), object: nil,
      suspensionBehavior: .deliverImmediately)
    let workspace = NSWorkspace.shared.notificationCenter
    for name in [NSWorkspace.willSleepNotification, NSWorkspace.sessionDidResignActiveNotification] {
      workspace.addObserver(self, selector: #selector(report), name: name, object: nil)
    }
    return nil
  }

  func onCancel(withArguments arguments: Any?) -> FlutterError? {
    DistributedNotificationCenter.default().removeObserver(self)
    NSWorkspace.shared.notificationCenter.removeObserver(self)
    sink = nil
    return nil
  }

  @objc private func report() {
    sink?(nil)
  }
}
