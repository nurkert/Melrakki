import Flutter
import UIKit

class SceneDelegate: FlutterSceneDelegate {
  private var controls: WindowControls?

  override func scene(
    _ scene: UIScene, willConnectTo session: UISceneSession,
    options connectionOptions: UIScene.ConnectionOptions
  ) {
    super.scene(scene, willConnectTo: session, options: connectionOptions)
    if let controller = window?.rootViewController as? FlutterViewController {
      controls = WindowControls(controller)
      SystemLinks.shared.connect(controller.binaryMessenger)
      BrowserSession.shared.connect(controller.binaryMessenger)
      SystemNotices.shared.connect(controller.binaryMessenger)
    }
    connectionOptions.urlContexts.first.map { SystemLinks.shared.open($0.url) }
  }

  override func scene(_ scene: UIScene, openURLContexts contexts: Set<UIOpenURLContext>) {
    super.scene(scene, openURLContexts: contexts)
    contexts.first.map { SystemLinks.shared.open($0.url) }
  }

  /// Lies over everything while the app is not in front. iOS keeps a picture of
  /// the screen for the app switcher and stores it unencrypted.
  private var cover: UIView?

  override func sceneWillResignActive(_ scene: UIScene) {
    if cover == nil, let window = window {
      let view = UIView(frame: window.bounds)
      view.backgroundColor = .systemBackground
      view.autoresizingMask = [.flexibleWidth, .flexibleHeight]
      window.addSubview(view)
      cover = view
    }
    super.sceneWillResignActive(scene)
  }

  override func sceneDidBecomeActive(_ scene: UIScene) {
    super.sceneDidBecomeActive(scene)
    cover?.removeFromSuperview()
    cover = nil
  }
}

/// Tells the app how much room the window controls of iPadOS take. The normal
/// safe area does not contain them. Older systems have none.
private final class WindowControls {
  private let channel: FlutterMethodChannel
  private let probe = Probe()

  init(_ controller: FlutterViewController) {
    channel = FlutterMethodChannel(
      name: "app/window", binaryMessenger: controller.binaryMessenger)
    let probe = self.probe
    channel.setMethodCallHandler { call, result in
      result(call.method == "state" ? probe.state : FlutterMethodNotImplemented)
    }
    probe.isUserInteractionEnabled = false
    probe.isAccessibilityElement = false
    probe.frame = controller.view.bounds
    probe.autoresizingMask = [.flexibleWidth, .flexibleHeight]
    probe.onChange = { [channel] state in
      channel.invokeMethod("state", arguments: state)
    }
    controller.view.addSubview(probe)
  }

  /// An empty view as large as the window, because views are told about their
  /// safe area.
  private final class Probe: UIView {
    var onChange: (([String: Any]) -> Void)?
    private var last: [Double]?

    /// The corner that the controls take: left, top, right, bottom.
    private var corner: [Double]? {
      guard #available(iOS 26.0, *) else { return nil }
      // Once the corner is avoided sideways and once downwards.
      let beside = edgeInsets(for: .safeArea(cornerAdaptation: .horizontal))
      let below = edgeInsets(for: .safeArea(cornerAdaptation: .vertical))
      guard beside.left > safeAreaInsets.left, below.top > safeAreaInsets.top
      else { return nil }
      return [0, 0, beside.left, below.top]
    }

    var state: [String: Any] {
      guard let corner else { return [:] }
      return ["systemControls": corner]
    }

    override func layoutSubviews() {
      super.layoutSubviews()
      report()
    }

    override func safeAreaInsetsDidChange() {
      super.safeAreaInsetsDidChange()
      setNeedsLayout()
    }

    private func report() {
      let corner = self.corner
      if corner == last { return }
      last = corner
      onChange?(state)
    }
  }
}
