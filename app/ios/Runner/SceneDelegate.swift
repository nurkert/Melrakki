import Flutter
import UIKit

class SceneDelegate: FlutterSceneDelegate {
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
