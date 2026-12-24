import Cocoa
import FlutterMacOS

class MainFlutterWindow: NSWindow {
  private let systemLock = SystemLock()
  private var controls: WindowFrame?
  private var drops: FileDrops?

  override func awakeFromNib() {
    let flutterViewController = FlutterViewController()
    self.contentViewController = flutterViewController

    RegisterGeneratedPlugins(registry: flutterViewController)
    FlutterEventChannel(
      name: "app/system_lock",
      binaryMessenger: flutterViewController.engine.binaryMessenger
    ).setStreamHandler(systemLock)
    SystemLinks.shared.connect(flutterViewController.engine.binaryMessenger)
    BrowserSession.shared.connect(flutterViewController.engine.binaryMessenger)
    SystemNotices.shared.connect(flutterViewController.engine.binaryMessenger)
    controls = WindowFrame(window: self, content: flutterViewController)
    drops = FileDrops(window: self, messenger: flutterViewController.engine.binaryMessenger)
    setUpFrame()

    super.awakeFromNib()
  }

  /// Large enough for list and conversation at first, afterwards as it was left.
  private func setUpFrame() {
    if !setFrameUsingName("main") {
      setContentSize(NSSize(width: 1100, height: 760))
      center()
    }
    setFrameAutosaveName("main")
  }

  override func sendEvent(_ event: NSEvent) {
    if controls?.take(event) != true { super.sendEvent(event) }
  }
}

/// The view of the app takes no files itself, so they come to its window.
extension MainFlutterWindow: NSDraggingDestination {
  func draggingEntered(_ sender: NSDraggingInfo) -> NSDragOperation {
    drops?.entered(sender) ?? []
  }

  func draggingExited(_ sender: NSDraggingInfo?) {
    drops?.left()
  }

  func performDragOperation(_ sender: NSDraggingInfo) -> Bool {
    drops?.dropped(sender) ?? false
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
