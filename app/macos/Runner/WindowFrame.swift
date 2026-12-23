import Cocoa
import FlutterMacOS

/// Lets the content reach the top edge and keeps the system's own controls
/// there. Spoken to by `WindowChannel` in the app.
///
/// The controls are never moved by hand. An empty toolbar makes the system
/// place them as in every window with a tall top area, so they stay there after
/// resizing, full screen and a change of appearance.
class WindowFrame: NSObject, NSWindowDelegate {
  private static let minimumSize = NSSize(width: 420, height: 520)

  private unowned let window: NSWindow
  private unowned let content: FlutterViewController
  private let channel: FlutterMethodChannel
  private var isFullScreen = false
  /// The press that a drag of the window begins with, until it ends.
  private var press: NSEvent?
  private var isPressTaken = false
  private var isRightPressTaken = false

  init(window: NSWindow, content: FlutterViewController) {
    self.window = window
    self.content = content
    channel = FlutterMethodChannel(name: "app/window", binaryMessenger: content.engine.binaryMessenger)
    super.init()

    window.styleMask.insert(.fullSizeContentView)
    window.titlebarAppearsTransparent = true
    // Still the name in the Dock, the window menu and for VoiceOver.
    window.titleVisibility = .hidden
    window.titlebarSeparatorStyle = .none
    window.toolbarStyle = .unified
    window.contentMinSize = Self.minimumSize
    let toolbar = NSToolbar(identifier: "window")
    toolbar.allowsUserCustomization = false
    toolbar.showsBaselineSeparator = false
    window.toolbar = toolbar

    // Invisible until there is something to show. A window that never gets a
    // first frame must still appear, or nobody could close it.
    window.alphaValue = 0
    DispatchQueue.main.asyncAfter(deadline: .now() + 5) { [weak self] in self?.reveal() }

    channel.setMethodCallHandler { [weak self] call, result in
      self?.handle(call, result)
    }
    // Only the delegate hears of a full screen that the system refuses.
    window.delegate = self
    let center = NotificationCenter.default
    center.addObserver(
      self, selector: #selector(willEnterFullScreen), name: NSWindow.willEnterFullScreenNotification, object: window)
    center.addObserver(
      self, selector: #selector(didExitFullScreen), name: NSWindow.didExitFullScreenNotification, object: window)
    for name in [
      NSWindow.didBecomeKeyNotification, NSWindow.didResignKeyNotification,
      NSWindow.didResizeNotification,
    ] {
      center.addObserver(self, selector: #selector(report), name: name, object: window)
    }
  }

  // MARK: State

  @objc private func willEnterFullScreen() {
    isFullScreen = true
    // In full screen the system would draw it as a bar over the content.
    window.toolbar?.isVisible = false
    report()
  }

  /// Earlier than this the system forgets where the controls belong.
  @objc private func didExitFullScreen() {
    isFullScreen = false
    window.toolbar?.isVisible = true
    window.layoutIfNeeded()
    report()
  }

  func windowDidFailToEnterFullScreen(_ window: NSWindow) {
    didExitFullScreen()
  }

  /// The area of the system's controls, from the upper left corner.
  private var controls: NSRect? {
    let buttons = [NSWindow.ButtonType.closeButton, .miniaturizeButton, .zoomButton]
      .compactMap { window.standardWindowButton($0) }
      .filter { !$0.isHidden && $0.superview != nil }
    guard !isFullScreen, let first = buttons.first else { return nil }
    let area = buttons.dropFirst().reduce(first.convert(first.bounds, to: nil)) {
      $0.union($1.convert($1.bounds, to: nil))
    }
    return NSRect(
      x: area.minX, y: window.frame.height - area.maxY, width: area.width, height: area.height)
  }

  private var lastState: NSDictionary?

  private var state: [String: Any] {
    var state: [String: Any] = [
      "active": window.isKeyWindow,
      "fullScreen": isFullScreen,
      "maximized": window.isZoomed,
      "drag": true,
      "doubleClick": Int(NSEvent.doubleClickInterval * 1000),
    ]
    if let area = controls {
      state["systemControls"] = [area.minX, area.minY, area.maxX, area.maxY].map { Double($0) }
    }
    return state
  }

  @objc private func report() {
    let state = self.state
    guard lastState != state as NSDictionary else { return }
    lastState = state as NSDictionary
    channel.invokeMethod("state", arguments: state)
  }

  // MARK: Events

  /// The bar of the system lies over the content and would swallow the mouse.
  /// All but its controls and the edge of the window belong to the content.
  /// Who gets a press also gets its release, wherever the pointer is by then.
  func take(_ event: NSEvent) -> Bool {
    switch event.type {
    case .leftMouseDown:
      press = event
      isPressTaken = isOverContentInBar(event)
      if isPressTaken {
        if !window.isKeyWindow { window.makeKeyAndOrderFront(nil) }
        content.mouseDown(with: event)
      }
      return isPressTaken
    case .leftMouseDragged where isPressTaken: content.mouseDragged(with: event)
    case .leftMouseUp:
      press = nil
      guard isPressTaken else { return false }
      isPressTaken = false
      content.mouseUp(with: event)
    case .rightMouseDown:
      isRightPressTaken = isOverContentInBar(event)
      if isRightPressTaken { content.rightMouseDown(with: event) }
      return isRightPressTaken
    case .rightMouseDragged where isRightPressTaken: content.rightMouseDragged(with: event)
    case .rightMouseUp where isRightPressTaken:
      isRightPressTaken = false
      content.rightMouseUp(with: event)
    case .scrollWheel where isOverContentInBar(event): content.view.scrollWheel(with: event)
    default: return false
    }
    return true
  }

  private func isOverContentInBar(_ event: NSEvent) -> Bool {
    // A sheet blocks the window below it.
    guard window.attachedSheet == nil else { return false }
    let point = event.locationInWindow
    let size = window.frame.size
    let edge: CGFloat = 4
    let bar = size.height - window.contentLayoutRect.maxY
    let fromTop = size.height - point.y
    guard !isFullScreen, fromTop > edge, fromTop <= bar, point.x > edge, point.x < size.width - edge else {
      return false
    }
    let area = controls?.insetBy(dx: -edge, dy: -edge)
    return area?.contains(NSPoint(x: point.x, y: fromTop)) != true
  }

  // MARK: Commands

  func handle(_ call: FlutterMethodCall, _ result: FlutterResult) {
    switch call.method {
    case "state": result(state)
    case "paint":
      paint(call.arguments as? [String: Any] ?? [:])
      result(nil)
    case "ready":
      reveal()
      result(nil)
    case "drag":
      result(nil)
      drag()
    case "click":
      if call.arguments as? String == "twice" { doubleClick() }
      result(nil)
    case "minimize":
      window.miniaturize(nil)
      result(nil)
    case "maximize":
      window.zoom(nil)
      result(nil)
    case "fullScreen":
      window.toggleFullScreen(nil)
      result(nil)
    case "close":
      window.performClose(nil)
      result(nil)
    default: result(FlutterMethodNotImplemented)
    }
  }

  private func paint(_ values: [String: Any]) {
    guard let argb = (values["background"] as? NSNumber)?.uint32Value else { return }
    func part(_ shift: UInt32) -> CGFloat { CGFloat((argb >> shift) & 0xff) / 255 }
    let color = NSColor(srgbRed: part(16), green: part(8), blue: part(0), alpha: 1)
    window.backgroundColor = color
    content.backgroundColor = color
    // The controls must fit the app where it differs from the system.
    window.appearance = NSAppearance(named: values["dark"] as? Bool == true ? .darkAqua : .aqua)
  }

  private func reveal() {
    window.alphaValue = 1
  }

  private func drag() {
    guard let press = press else { return }
    self.press = nil
    isPressTaken = false
    window.performDrag(with: press)
    // The system has kept the release for itself.
    if let release = NSEvent.mouseEvent(
      with: .leftMouseUp, location: press.locationInWindow, modifierFlags: [],
      timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber, context: nil,
      eventNumber: press.eventNumber, clickCount: 1, pressure: 0)
    {
      content.mouseUp(with: release)
    }
  }

  /// What the person has chosen in the system settings. "Fill" and "Zoom" both
  /// end in the size the system finds right for the window.
  private func doubleClick() {
    switch UserDefaults.standard.string(forKey: "AppleActionOnDoubleClick") {
    case "None": break
    case "Minimize": window.performMiniaturize(nil)
    default: window.performZoom(nil)
    }
  }
}
