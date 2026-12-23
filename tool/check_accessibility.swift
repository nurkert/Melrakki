// SPDX-License-Identifier: AGPL-3.0-or-later
//
// Watches the app of tool/test_real_app.sh as VoiceOver would, while the test
// runs. Every text field needs a name, of its own or of a group around it, and
// the names in the arguments must all have been seen:
//   check_accessibility <folder of the app> <name>...
//
// Widget tests cannot find this: the framework names the fields, and the part
// of Flutter for macOS drops it.
import ApplicationServices
import Cocoa

let folder = CommandLine.arguments[1]
var missing = Set(CommandLine.arguments.dropFirst(2))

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

/// The names of all text fields below, nil for one without.
func fields(_ element: AXUIElement, group: String?) -> [String?] {
  let role = value(element, kAXRoleAttribute) as? String
  if role == kAXTextFieldRole || role == kAXTextAreaRole { return [name(element) ?? group] }
  let group = role == kAXGroupRole ? name(element) ?? group : nil
  let children = value(element, kAXChildrenAttribute) as? [AXUIElement] ?? []
  return children.flatMap { fields($0, group: group) }
}

guard AXIsProcessTrusted() else {
  print("accessibility tree: NOT CHECKED, the terminal may not control the computer")
  exit(0)
}

func running() -> pid_t? {
  RunLoop.main.run(until: Date() + 0.2)
  return NSWorkspace.shared.runningApplications.first {
    $0.executableURL?.path.hasPrefix(folder) == true
  }?.processIdentifier
}

var found: pid_t?
let end = Date() + 600
while found == nil, Date() < end { found = running() }
guard let pid = found else {
  print("accessibility tree: the app did not start")
  exit(1)
}

let app = AXUIElementCreateApplication(pid)
var unnamed = 0
while kill(pid, 0) == 0 {
  AXUIElementSetAttributeValue(app, "AXEnhancedUserInterface" as CFString, kCFBooleanTrue)
  let names = (value(app, kAXWindowsAttribute) as? [AXUIElement] ?? []).flatMap { fields($0, group: nil) }
  missing.subtract(names.compactMap { $0 })
  // Once can be a moment in which the screen changes.
  unnamed = names.contains(nil) ? unnamed + 1 : 0
  if unnamed == 3 {
    print("accessibility tree: a text field has no name; the others: \(names.compactMap { $0 })")
    exit(1)
  }
  usleep(100_000)
}
if !missing.isEmpty {
  print("accessibility tree: no text field with the name \(missing.sorted())")
  exit(1)
}
print("accessibility tree: every text field has a name")
