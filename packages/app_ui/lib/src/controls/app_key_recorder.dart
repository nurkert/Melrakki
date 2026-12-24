// SPDX-License-Identifier: AGPL-3.0-or-later
import 'dart:async';

import 'package:app_core/app_core.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';

import '../actions/key_combo_reader.dart';
import '../input/app_text_input.dart' show isTouchPlatform;
import '../theme/app_theme.dart';
import '../tokens.g.dart';
import 'app_key_cap.dart';
import 'app_pressable.dart';

/// Shows the keys of an action and records other ones after a press.
///
/// While it records it hears every key before anything else does. The app has
/// to switch its own shortcuts off meanwhile, see `ActionScope.enabled`.
class AppKeyRecorder extends StatefulWidget {
  const AppKeyRecorder({
    super.key,
    required this.label,
    required this.keys,
    required this.noneLabel,
    required this.recordingLabel,
    required this.keysOf,
    required this.isRecording,
    required this.onRecording,
    required this.onCombo,
    required this.onClear,
    this.onUnusable,
    this.onWaiting,
  });

  /// The action and its keys in words, and what a press does. Read aloud.
  final String label;

  /// The keys as they are now, translated.
  final List<String> keys;

  /// Stands there without [keys].
  final String noneLabel;

  /// Stands there while it waits for keys.
  final String recordingLabel;

  /// The names of the modifiers that are held while it waits.
  final List<String> Function(Set<KeyModifier> held) keysOf;
  final bool isRecording;

  /// Begins, or ends without a change: by Esc, another press, or when the
  /// keyboard goes elsewhere.
  final ValueChanged<bool> onRecording;
  final ValueChanged<KeyCombo> onCombo;

  /// Backspace or Delete alone.
  final VoidCallback onClear;

  /// What was pressed is no combination: it is typed with AltGr, or the key
  /// has no name.
  final ValueChanged<ComboProblem?>? onUnusable;

  /// Nothing came for a while. The system may keep the keys to itself.
  final VoidCallback? onWaiting;

  @override
  State<AppKeyRecorder> createState() => _AppKeyRecorderState();
}

class _AppKeyRecorderState extends State<AppKeyRecorder> {
  final _focus = FocusNode();
  Set<KeyModifier> _held = const {};
  Timer? _waiting;

  bool _listens = false;

  @override
  void initState() {
    super.initState();
    _focus.addListener(_onFocus);
    if (widget.isRecording) _begin();
  }

  @override
  void didUpdateWidget(AppKeyRecorder old) {
    super.didUpdateWidget(old);
    if (widget.isRecording == old.isRecording) return;
    widget.isRecording ? _begin() : _end();
  }

  @override
  void dispose() {
    _end();
    _focus.dispose();
    super.dispose();
  }

  void _begin() {
    if (_listens) return;
    _listens = true;
    _held = const {};
    FocusManager.instance.addEarlyKeyEventHandler(_onKey);
    _focus.requestFocus();
    _wait();
  }

  void _end() {
    if (!_listens) return;
    _listens = false;
    _waiting?.cancel();
    FocusManager.instance.removeEarlyKeyEventHandler(_onKey);
  }

  void _wait() {
    _waiting?.cancel();
    _waiting = Timer(AppDurations.wait, () => widget.onWaiting?.call());
  }

  void _onFocus() {
    if (!_focus.hasFocus && widget.isRecording) widget.onRecording(false);
  }

  /// Every key is answered here, or the menu bar and the fields would get it.
  KeyEventResult _onKey(KeyEvent event) {
    final keys = HardwareKeyboard.instance;
    final held = {
      if (isApplePlatform ? keys.isMetaPressed : keys.isControlPressed)
        KeyModifier.primary,
      if (isApplePlatform && keys.isControlPressed) KeyModifier.control,
      if (keys.isAltPressed) KeyModifier.alt,
      if (keys.isShiftPressed) KeyModifier.shift,
    };
    if (held.length != _held.length || !held.containsAll(_held)) {
      setState(() => _held = held);
    }
    if (event is! KeyDownEvent) return KeyEventResult.handled;
    _wait();
    if (held.isEmpty) {
      switch (event.logicalKey) {
        case LogicalKeyboardKey.escape:
          widget.onRecording(false);
          return KeyEventResult.handled;
        case LogicalKeyboardKey.backspace || LogicalKeyboardKey.delete:
          widget.onClear();
          return KeyEventResult.handled;
      }
    }
    if (isTypedWithAltGr(event)) {
      widget.onUnusable?.call(ComboProblem.typesCharacter);
    } else if (readKeyCombo(event) case final combo?) {
      widget.onCombo(combo);
    } else if (!isModifierKey(event.logicalKey)) {
      widget.onUnusable?.call(null);
    }
    return KeyEventResult.handled;
  }

  @override
  Widget build(BuildContext context) {
    final theme = AppTheme.of(context);
    final colors = theme.colors;
    final isRecording = widget.isRecording;
    final held = isRecording ? widget.keysOf(_held) : const <String>[];
    return AppPressable(
      label: widget.label,
      focusNode: _focus,
      radius: AppRadii.s,
      minSize: isTouchPlatform ? AppControlSizes.touch : 0,
      shrinks: false,
      onPressed: () => widget.onRecording(!isRecording),
      builder: (context, state) => Container(
        constraints: const BoxConstraints(minHeight: 36, minWidth: 44),
        padding: EdgeInsets.symmetric(
          horizontal: isRecording ? 12 : 6,
          vertical: 4,
        ),
        decoration: BoxDecoration(
          color: isRecording
              ? colors.text
              : state.hovered || state.pressed
              ? colors.tint
              : null,
          borderRadius: theme.radius(AppRadii.s),
        ),
        child: Center(
          widthFactor: 1,
          heightFactor: 1,
          child: isRecording
              ? Text(
                  held.isEmpty ? widget.recordingLabel : '${held.join(' ')} …',
                  style: theme.text(
                    AppTextSizes.small,
                    weight: FontWeight.w600,
                    color: colors.window,
                  ),
                )
              : widget.keys.isEmpty
              ? Text(
                  widget.noneLabel,
                  style: theme.text(
                    AppTextSizes.small,
                    color: colors.textMuted,
                  ),
                )
              : AppKeyCaps(widget.keys),
        ),
      ),
    );
  }
}
