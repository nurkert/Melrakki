import AuthenticationServices
import Flutter
import UIKit

/// Signs in on a page in the system's own window, see `SessionGate` in the app.
/// The window belongs to the browser: this app sees only the last address, and
/// only one that begins with its own scheme.
final class BrowserSession: NSObject, ASWebAuthenticationPresentationContextProviding {
  static let shared = BrowserSession()

  private var channel: FlutterMethodChannel?
  private var session: ASWebAuthenticationSession?

  func connect(_ messenger: FlutterBinaryMessenger) {
    channel = FlutterMethodChannel(name: "app/browser", binaryMessenger: messenger)
    channel?.setMethodCallHandler { [weak self] call, result in
      switch call.method {
      case "open": self?.open(call.arguments, result)
      case "close":
        self?.close()
        result(nil)
      default: result(FlutterMethodNotImplemented)
      }
    }
  }

  private func close() {
    session?.cancel()
    session = nil
  }

  /// Answers with the last address, or with nothing if the person closed it.
  private func open(_ arguments: Any?, _ result: @escaping FlutterResult) {
    guard let values = arguments as? [String: String], let scheme = values["scheme"],
      let page = values["page"].flatMap(URL.init(string:))
    else { return result(FlutterError(code: "invalid", message: nil, details: nil)) }
    close()
    let next = ASWebAuthenticationSession(url: page, callbackURLScheme: scheme) {
      address, _ in
      DispatchQueue.main.async { result(address?.absoluteString) }
    }
    next.presentationContextProvider = self
    session = next
    // The end is told above only for one that has begun.
    if !next.start() {
      session = nil
      result(FlutterError(code: "not opened", message: nil, details: nil))
    }
  }

  func presentationAnchor(for session: ASWebAuthenticationSession) -> ASPresentationAnchor {
    UIApplication.shared.connectedScenes
      .compactMap { ($0 as? UIWindowScene)?.keyWindow }.first ?? ASPresentationAnchor()
  }
}
