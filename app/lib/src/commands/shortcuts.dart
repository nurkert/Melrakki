// SPDX-License-Identifier: AGPL-3.0-or-later
import 'package:app_core/app_core.dart';
import 'package:app_ui/app_ui.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:sqflite_common/sqlite_api.dart';

import '../start/shortcut_store.dart';

/// The shortcuts as they hold now, for the whole app. What a person changed is
/// in the vault, so while it is locked the first ones hold.
///
/// Everything reads them from here through `ActionScope`: tooltips, the menu
/// bar, the palette and the keys themselves. So a change holds at once.
final shortcutsProvider = Provider((ref) {
  final shortcuts = AppShortcuts();
  ref.onDispose(shortcuts.dispose);
  return shortcuts;
});

final class AppShortcuts extends ChangeNotifier {
  Keymap _keymap = _first;
  ShortcutStore? _store;
  Future<void> _writing = Future.value();
  bool _isKept = true;
  bool _isRecording = false;
  bool _hasKeyboard = false;

  static Keymap get _first =>
      isApplePlatform ? Keymap.appleDefaults : Keymap.defaults;

  Keymap get keymap => _keymap;

  /// Whether the last change could be written. Otherwise it holds until the
  /// app is locked.
  bool get isKept => _isKept;

  /// While somebody presses new keys, no command may run.
  bool get isRecording => _isRecording;
  set isRecording(bool value) {
    if (_isRecording == value) return;
    _isRecording = value;
    notifyListeners();
  }

  /// Whether there is a keyboard with modifiers. On a phone nobody knows
  /// before one of its keys was pressed.
  bool get hasKeyboard => _hasKeyboard || !isTouchPlatform;

  void onKey(KeyEvent event) {
    if (_hasKeyboard || !_onlyReal(event.logicalKey)) return;
    _hasKeyboard = true;
    notifyListeners();
  }

  /// The keyboard on the screen has none of these.
  static bool _onlyReal(LogicalKeyboardKey key) =>
      isModifierKey(key) ||
      key == LogicalKeyboardKey.tab ||
      key == LogicalKeyboardKey.escape ||
      key == LogicalKeyboardKey.arrowDown ||
      key == LogicalKeyboardKey.arrowUp;

  /// Reads what was changed. Never fails: without it the first ones hold.
  Future<void> open(Database database) async {
    try {
      final store = await ShortcutStore.open(database, keySystem);
      _keymap = await store.read();
      _store = store;
      _isKept = true;
    } on Object {
      _store = null;
      _isKept = false;
    }
    notifyListeners();
  }

  /// The vault locks.
  void close() {
    _store = null;
    _keymap = _first;
    _isRecording = false;
    _isKept = true;
    notifyListeners();
  }

  /// Completes when everything is written.
  Future<void> get written => _writing;

  void change(Keymap next) {
    final before = _keymap;
    if (identical(before, next)) return;
    _keymap = next;
    notifyListeners();
    final store = _store;
    // One after the other, in the order they were made.
    _writing = _writing.then((_) async {
      var isKept = false;
      if (store != null) {
        try {
          await store.write(before, next);
          isKept = true;
        } on Object {
          // It is said in the dialog.
        }
      }
      if (_store != store || _isKept == isKept) return;
      _isKept = isKept;
      notifyListeners();
    });
  }
}
