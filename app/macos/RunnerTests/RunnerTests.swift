import Cocoa
import FlutterMacOS
import XCTest

@testable import app

/// Run with: xcodebuild test -workspace Runner.xcworkspace -scheme Runner
class WindowFrameTests: XCTestCase {
  private var window: TestWindow!
  private var content: TestContent!
  private var frame: WindowFrame!

  override func setUp() {
    content = TestContent()
    window = TestWindow(
      contentRect: NSRect(x: 0, y: 0, width: 800, height: 600),
      styleMask: [.titled, .closable, .miniaturizable, .resizable], backing: .buffered, defer: false)
    window.isReleasedWhenClosed = false
    window.title = "A name"
    window.contentViewController = content
    window.setContentSize(NSSize(width: 800, height: 600))
    frame = WindowFrame(window: window, content: content)
    window.layoutIfNeeded()
  }

  override func tearDown() {
    window.close()
    UserDefaults.standard.removeObject(forKey: "AppleActionOnDoubleClick")
  }

  private var controls: [Double]? { state["systemControls"] as? [Double] }

  private var state: [String: Any] {
    var answer: Any?
    call("state") { answer = $0 }
    return answer as? [String: Any] ?? [:]
  }

  private func call(_ method: String, _ arguments: Any? = nil, _ result: @escaping FlutterResult = { _ in }) {
    frame.handle(FlutterMethodCall(methodName: method, arguments: arguments), result)
  }

  private func event(_ type: NSEvent.EventType, x: CGFloat, fromTop: CGFloat) -> NSEvent {
    NSEvent.mouseEvent(
      with: type, location: NSPoint(x: x, y: window.frame.height - fromTop), modifierFlags: [], timestamp: 0,
      windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1)!
  }

  func testContentReachesTheTopAndTheNameIsOnlyHidden() {
    XCTAssertEqual(content.view.frame.height, window.frame.height)
    XCTAssertEqual(window.titleVisibility, .hidden)
    XCTAssertEqual(window.title, "A name")
    XCTAssertEqual(window.accessibilityTitle(), "A name")
  }

  func testSystemControlsStayInPlace() throws {
    let before = try XCTUnwrap(controls)
    XCTAssertGreaterThan(before[0], 10)
    XCTAssertLessThan(before[3], 52)
    window.setContentSize(NSSize(width: 500, height: 700))
    window.layoutIfNeeded()
    XCTAssertEqual(controls, before)
    call("paint", ["background": 0xFF0C_0C0D as Int64, "radius": 18.0, "dark": true])
    window.layoutIfNeeded()
    XCTAssertEqual(controls, before)
    XCTAssertEqual(window.effectiveAppearance.name, .darkAqua)
  }

  func testMouseInTheBarBelongsToTheContentExceptOnTheControls() throws {
    let area = try XCTUnwrap(controls)
    XCTAssertTrue(frame.take(event(.leftMouseDown, x: 300, fromTop: 26)))
    XCTAssertTrue(frame.take(event(.leftMouseDragged, x: 301, fromTop: 200)))
    XCTAssertTrue(frame.take(event(.leftMouseUp, x: 301, fromTop: 200)))
    XCTAssertEqual(content.seen, ["down", "dragged", "up"])
    XCTAssertFalse(frame.take(event(.leftMouseDown, x: area[0] + 4, fromTop: area[1] + 4)))
    XCTAssertFalse(frame.take(event(.leftMouseUp, x: area[0] + 4, fromTop: area[1] + 4)))
    XCTAssertFalse(frame.take(event(.leftMouseDown, x: 300, fromTop: 1)), "the edge resizes")
    XCTAssertFalse(frame.take(event(.leftMouseDown, x: 300, fromTop: 300)), "the system delivers it")
    XCTAssertEqual(content.seen.count, 3)
  }

  func testAReleaseBelongsToWhoGotThePress() {
    XCTAssertTrue(frame.take(event(.rightMouseDown, x: 300, fromTop: 26)))
    XCTAssertTrue(frame.take(event(.rightMouseDragged, x: 300, fromTop: 200)))
    XCTAssertTrue(frame.take(event(.rightMouseUp, x: 300, fromTop: 200)))
    XCTAssertEqual(content.seen, ["right down", "right dragged", "right up"])
    XCTAssertFalse(frame.take(event(.rightMouseDown, x: 300, fromTop: 200)))
    XCTAssertFalse(frame.take(event(.rightMouseUp, x: 300, fromTop: 26)), "the system delivers both")
  }

  func testASheetBlocksTheBarToo() {
    _ = frame.take(event(.leftMouseDown, x: 300, fromTop: 26))
    let sheet = NSWindow(
      contentRect: NSRect(x: 0, y: 0, width: 200, height: 100), styleMask: [.titled], backing: .buffered,
      defer: false)
    window.shownSheet = sheet
    XCTAssertTrue(frame.take(event(.leftMouseUp, x: 300, fromTop: 26)), "the press began before")
    XCTAssertFalse(frame.take(event(.leftMouseDown, x: 300, fromTop: 26)))
    XCTAssertFalse(frame.take(event(.rightMouseDown, x: 300, fromTop: 26)))
    XCTAssertEqual(content.seen, ["down", "up"])
  }

  func testRefusedFullScreenLeavesANormalWindow() throws {
    let before = try XCTUnwrap(controls)
    NotificationCenter.default.post(name: NSWindow.willEnterFullScreenNotification, object: window)
    XCTAssertNil(controls)
    window.delegate?.windowDidFailToEnterFullScreen?(window)
    XCTAssertEqual(state["fullScreen"] as? Bool, false)
    XCTAssertEqual(controls, before)
  }

  func testDragHandsThePressToTheSystemAndEndsItForTheContent() {
    call("drag")
    XCTAssertEqual(window.drags, 0, "nothing is pressed")
    _ = frame.take(event(.leftMouseDown, x: 300, fromTop: 26))
    call("drag")
    XCTAssertEqual(window.drags, 1)
    XCTAssertEqual(content.seen, ["down", "up"])
    _ = frame.take(event(.leftMouseDown, x: 300, fromTop: 26))
    _ = frame.take(event(.leftMouseUp, x: 300, fromTop: 26))
    call("drag")
    XCTAssertEqual(window.drags, 1, "released before the app answered")
  }

  func testDoubleClickFollowsTheSystemSettings() {
    call("click", "twice")
    XCTAssertEqual(window.zooms, 1)
    UserDefaults.standard.set("None", forKey: "AppleActionOnDoubleClick")
    call("click", "twice")
    XCTAssertEqual([window.zooms, window.miniaturizations], [1, 0])
    UserDefaults.standard.set("Minimize", forKey: "AppleActionOnDoubleClick")
    call("click", "twice")
    XCTAssertEqual([window.zooms, window.miniaturizations], [1, 1])
    call("click", "right")
    XCTAssertEqual([window.zooms, window.miniaturizations], [1, 1])
  }

  func testIsInvisibleUntilThereIsSomethingToShow() {
    XCTAssertEqual(window.alphaValue, 0)
    call("ready")
    XCTAssertEqual(window.alphaValue, 1)
  }

  func testSmallestSize() {
    XCTAssertEqual(window.contentMinSize, NSSize(width: 420, height: 520))
  }
}

private class TestWindow: NSWindow {
  var shownSheet: NSWindow?
  override var attachedSheet: NSWindow? { shownSheet }
  var drags = 0
  var zooms = 0
  var miniaturizations = 0
  override func performDrag(with event: NSEvent) { drags += 1 }
  override func performZoom(_ sender: Any?) { zooms += 1 }
  override func performMiniaturize(_ sender: Any?) { miniaturizations += 1 }
}

private class TestContent: FlutterViewController {
  var seen: [String] = []
  override func mouseDown(with event: NSEvent) { seen.append("down") }
  override func mouseDragged(with event: NSEvent) { seen.append("dragged") }
  override func mouseUp(with event: NSEvent) { seen.append("up") }
  override func rightMouseDown(with event: NSEvent) { seen.append("right down") }
  override func rightMouseDragged(with event: NSEvent) { seen.append("right dragged") }
  override func rightMouseUp(with event: NSEvent) { seen.append("right up") }
}
