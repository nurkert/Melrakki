// SPDX-License-Identifier: AGPL-3.0-or-later
import Cocoa
import FlutterMacOS

/// Files from the Finder that are let go over the window. Spoken to by
/// `FileDrops` in the app, which says when there is somebody to take them.
///
/// Only files that exist are taken: nothing is written to a folder for them.
class FileDrops {
  private static let onlyFiles: [NSPasteboard.ReadingOptionKey: Any] = [
    .urlReadingFileURLsOnly: true
  ]

  private unowned let window: NSWindow
  private let channel: FlutterMethodChannel

  init(window: NSWindow, messenger: FlutterBinaryMessenger) {
    self.window = window
    channel = FlutterMethodChannel(name: "app/files", binaryMessenger: messenger)
    channel.setMethodCallHandler { [weak self] call, result in
      guard call.method == "accept" else { return result(FlutterMethodNotImplemented) }
      self?.accept(call.arguments as? Bool == true)
      result(nil)
    }
  }

  private func accept(_ accepts: Bool) {
    if accepts {
      window.registerForDraggedTypes([.fileURL])
    } else {
      window.unregisterDraggedTypes()
    }
  }

  func entered(_ info: NSDraggingInfo) -> NSDragOperation {
    guard
      window.attachedSheet == nil,
      info.draggingPasteboard.canReadObject(forClasses: [NSURL.self], options: Self.onlyFiles)
    else { return [] }
    channel.invokeMethod("over", arguments: nil)
    return .copy
  }

  func left() {
    channel.invokeMethod("leave", arguments: nil)
  }

  /// Reading them here also lets the sandbox open them.
  func dropped(_ info: NSDraggingInfo) -> Bool {
    let files =
      info.draggingPasteboard.readObjects(forClasses: [NSURL.self], options: Self.onlyFiles) as? [URL] ?? []
    channel.invokeMethod("drop", arguments: files.map(\.path))
    if !files.isEmpty { NSApp.activate(ignoringOtherApps: true) }
    return !files.isEmpty
  }
}
