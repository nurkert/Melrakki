import Cocoa
import FlutterMacOS

class MainFlutterWindow: NSWindow {
  private let systemLock = SystemLock()

  override func awakeFromNib() {
    let flutterViewController = FlutterViewController()
    self.contentViewController = flutterViewController
    setUpFrame()

    RegisterGeneratedPlugins(registry: flutterViewController)
    FlutterEventChannel(
      name: "app/system_lock",
      binaryMessenger: flutterViewController.engine.binaryMessenger
    ).setStreamHandler(systemLock)
    FlutterMethodChannel(
      name: "app/window",
      binaryMessenger: flutterViewController.engine.binaryMessenger
    ).setMethodCallHandler { [weak self] call, result in
      guard call.method == "paint", let paint = call.arguments as? [String: Any] else {
        return result(FlutterMethodNotImplemented)
      }
      self?.paint(paint)
      result(nil)
    }

    super.awakeFromNib()
  }

  /// Large enough for list and conversation at first, afterwards as it was
  /// left. Smaller than the minimum nothing could be read.
  private func setUpFrame() {
    contentMinSize = NSSize(width: 420, height: 520)
    // The content already says which app this is. The title stays the name in
    // the window menu and for VoiceOver.
    titleVisibility = .hidden
    titlebarAppearsTransparent = true
    if !setFrameUsingName("main") {
      setContentSize(NSSize(width: 1100, height: 760))
      center()
    }
    setFrameAutosaveName("main")
  }

  /// The brightness of the app may differ from that of the system.
  private func paint(_ paint: [String: Any]) {
    if let argb = paint["background"] as? Int {
      func part(_ shift: Int) -> CGFloat { CGFloat((argb >> shift) & 0xFF) / 255 }
      backgroundColor = NSColor(srgbRed: part(16), green: part(8), blue: part(0), alpha: 1)
    }
    if let isDark = paint["dark"] as? Bool {
      appearance = NSAppearance(named: isDark ? .darkAqua : .aqua)
    }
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
