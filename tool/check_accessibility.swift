// SPDX-License-Identifier: AGPL-3.0-or-later
//
// Watches the app of tool/test_real_app.sh as VoiceOver would, from its start
// to its end, also while it locks and dialogs open. Every text field needs a
// name, of its own or of a group around it, and the names in the arguments must
// all have been seen before a file appears that says the test is over:
//   check_accessibility <folder of the app> <file> <name>...
//
// A field with the name below says that the test is done with the app. Whoever
// reads has to switch the tree off then, see app/integration_test/app_test.dart.
//
// Widget tests cannot find this: the framework names the fields, and the part
// of Flutter for macOS drops it.
import ApplicationServices
import Cocoa

let folder = CommandLine.arguments[1]
let over = CommandLine.arguments[2]
let last = "The test is over"
var missing = Set(CommandLine.arguments.dropFirst(3))

/// Switches the tree on or off, for this one app and not in the system.
func read(_ pid: pid_t, _ on: Bool) -> AXUIElement {
  let app = AXUIElementCreateApplication(pid)
  AXUIElementSetAttributeValue(app, "AXEnhancedUserInterface" as CFString, on as CFBoolean)
  return app
}

func value(_ element: AXUIElement, _ name: String) -> AnyObject? {
  var value: AnyObject?
  AXUIElementCopyAttributeValue(element, name as CFString, &value)
  return value
}

func name(_ element: AXUIElement) -> String? {
  for attribute in [kAXDescriptionAttribute, kAXTitleAttribute] {
    if let name = value(element, attribute) as? String, !name.isEmpty { return name }
  }
  return nil
}

/// The names of all text fields below, nil for one without. While the screen
/// changes, an element can appear below itself, hence the limit.
func fields(_ element: AXUIElement, group: String?, depth: Int = 0) -> [String?] {
  if depth > 100 { return [] }
  let role = value(element, kAXRoleAttribute) as? String
  if role == kAXTextFieldRole || role == kAXTextAreaRole { return [name(element) ?? group] }
  let group = role == kAXGroupRole ? name(element) ?? group : nil
  let children = value(element, kAXChildrenAttribute) as? [AXUIElement] ?? []
  return children.flatMap { fields($0, group: group, depth: depth + 1) }
}

guard AXIsProcessTrusted() else {
  print("accessibility tree: NOT CHECKED, the terminal may not control the computer")
  exit(0)
}

/// Asked anew each time: the app of the run before may still be ending.
func running() -> [pid_t] {
  RunLoop.main.run(until: Date() + 0.1)
  return NSWorkspace.shared.runningApplications
    .filter { $0.executableURL?.path.hasPrefix(folder) == true }.map(\.processIdentifier)
}

/// Whether the app has a window on another space, as when somebody works with an
/// app in full screen. The system does not tell of such a window.
func isElsewhere(_ pid: pid_t) -> Bool {
  let all = CGWindowListCopyWindowInfo(.optionAll, kCGNullWindowID) as? [[String: Any]] ?? []
  let own = all.filter {
    let bounds = $0[kCGWindowBounds as String] as? [String: Double]
    // Bars of the system belong to the app as well.
    return $0[kCGWindowOwnerPID as String] as? pid_t == pid && bounds?["Height"] ?? 0 > 200
  }
  return !own.isEmpty && !own.contains { $0[kCGWindowIsOnscreen as String] as? Bool == true }
}

var unnamed = 0
var elsewhere = 0
while !FileManager.default.fileExists(atPath: over) {
  var names: [String?] = []
  var isAway = false
  for pid in running() {
    let windows = value(read(pid, true), kAXWindowsAttribute) as? [AXUIElement] ?? []
    if windows.isEmpty, isElsewhere(pid) { isAway = true }
    names += windows.flatMap { fields($0, group: nil) }
  }
  missing.subtract(names.compactMap { $0 })
  // Not only while the window opens or closes. Stays once it was so.
  if elsewhere < 3 { elsewhere = isAway ? elsewhere + 1 : 0 }
  if names.contains(last) {
    for pid in running() { _ = read(pid, false) }
    break
  }
  // Once can be a moment in which the screen changes.
  unnamed = names.contains(nil) ? unnamed + 1 : 0
  if unnamed == 3 {
    print("accessibility tree: a text field has no name; the others: \(names.compactMap { $0 })")
    exit(1)
  }
}
let session = CGSessionCopyCurrentDictionary() as? [String: Any]
if !missing.isEmpty, session?["CGSSessionScreenIsLocked"] as? Bool == true {
  print("accessibility tree: NOT CHECKED, the screen is locked and shows no windows")
  exit(0)
}
if !missing.isEmpty, elsewhere == 3 {
  print("accessibility tree: NOT CHECKED, the window was on another space; not seen: \(missing.sorted())")
  exit(0)
}
if !missing.isEmpty {
  print("accessibility tree: no text field with the name \(missing.sorted())")
  exit(1)
}
print("accessibility tree: every text field has a name")
