// SPDX-License-Identifier: AGPL-3.0-or-later
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';

import '../theme/app_theme.dart';
import '../tokens.g.dart';
import 'app_text_menu.dart';

/// The person changed the text of a field below, by any keyboard, by pasting or
/// by dictating. Not sent for what the app writes there.
final class AppTextTyped extends Notification {
  const AppTextTyped();
}

/// Editable text without a frame: the base of every field. Selecting, copying
/// and the menu behave as people know them from their system.
class AppTextInput extends StatefulWidget {
  const AppTextInput({
    super.key,
    required this.controller,
    required this.label,
    this.focusNode,
    this.placeholder,
    this.style,
    this.obscure = false,
    this.enabled = true,
    this.autofocus = false,
    this.minLines,
    this.maxLines = 1,
    this.isProse = false,
    this.capitalization = TextCapitalization.none,
    this.keyboardType,
    this.action,
    this.autofillHints,
    this.formatters,
    this.onChanged,
    this.onSubmitted,
  });

  final TextEditingController controller;

  /// Read aloud, because a placeholder disappears.
  final String label;
  final FocusNode? focusNode;
  final String? placeholder;
  final TextStyle? style;
  final bool obscure;
  final bool enabled;
  final bool autofocus;
  final int? minLines;
  final int? maxLines;

  /// Ordinary writing, where the system may correct. Off for names, addresses
  /// and secrets. The keyboard never learns from anything typed here.
  final bool isProse;
  final TextCapitalization capitalization;
  final TextInputType? keyboardType;
  final TextInputAction? action;

  /// For password managers. Null keeps the system from storing or offering
  /// anything here; an empty list would not.
  final List<String>? autofillHints;
  final List<TextInputFormatter>? formatters;
  final ValueChanged<String>? onChanged;
  final ValueChanged<String>? onSubmitted;

  @override
  State<AppTextInput> createState() => _AppTextInputState();
}

class _AppTextInputState extends State<AppTextInput>
    implements TextSelectionGestureDetectorBuilderDelegate {
  @override
  final editableTextKey = GlobalKey<EditableTextState>();
  FocusNode? _ownFocus;
  bool _showsHandles = false;
  late final _gestures = TextSelectionGestureDetectorBuilder(delegate: this);

  @override
  bool get forcePressEnabled => false;

  @override
  bool get selectionEnabled => widget.enabled;

  FocusNode get _focus => widget.focusNode ?? (_ownFocus ??= FocusNode());

  @override
  void dispose() {
    _ownFocus?.dispose();
    super.dispose();
  }

  void _onSelection(TextSelection selection, SelectionChangedCause? cause) {
    final byTouch =
        cause == SelectionChangedCause.longPress ||
        cause == SelectionChangedCause.doubleTap ||
        cause == SelectionChangedCause.drag;
    final shows =
        isTouchPlatform &&
        (byTouch || _showsHandles && cause != SelectionChangedCause.keyboard) &&
        widget.controller.text.isNotEmpty;
    if (shows != _showsHandles) setState(() => _showsHandles = shows);
  }

  void _onChanged(String text) {
    const AppTextTyped().dispatch(context);
    widget.onChanged?.call(text);
  }

  @override
  Widget build(BuildContext context) {
    final theme = AppTheme.of(context);
    final style = widget.style ?? theme.text(AppTextSizes.body);
    final field = EditableText(
      key: editableTextKey,
      controller: widget.controller,
      focusNode: _focus,
      readOnly: !widget.enabled,
      showCursor: widget.enabled,
      autofocus: widget.autofocus,
      obscureText: widget.obscure,
      obscuringCharacter: '•',
      autocorrect: widget.isProse,
      enableSuggestions: widget.isProse,
      enableIMEPersonalizedLearning: false,
      smartDashesType: SmartDashesType.disabled,
      smartQuotesType: SmartQuotesType.disabled,
      textCapitalization: widget.capitalization,
      keyboardType:
          widget.keyboardType ??
          (widget.maxLines == 1 ? TextInputType.text : TextInputType.multiline),
      textInputAction: widget.action,
      autofillHints: widget.autofillHints,
      inputFormatters: widget.formatters,
      minLines: widget.minLines,
      maxLines: widget.maxLines,
      style: style,
      strutStyle: StrutStyle.fromTextStyle(style),
      cursorColor: theme.colors.accent,
      cursorWidth: 2,
      cursorRadius: const Radius.circular(1),
      backgroundCursorColor: theme.colors.textMuted,
      selectionColor: theme.colors.fill,
      selectionControls: AppSelectionHandles.instance,
      showSelectionHandles: _showsHandles,
      rendererIgnoresPointer: true,
      onSelectionChanged: _onSelection,
      onChanged: _onChanged,
      onSubmitted: widget.onSubmitted,
      // Keeps the focus: whether a field is done is up to the screen.
      onEditingComplete: () {},
      contextMenuBuilder: (context, state) => AppTextMenu(
        anchors: state.contextMenuAnchors,
        items: state.contextMenuButtonItems,
      ),
    );
    final isMac = defaultTargetPlatform == TargetPlatform.macOS;
    // Flutter 3.50.2 for macOS crashes if a field is switched off and changes
    // its text at once while VoiceOver or another tool reads the window
    // (AccessibilityBridgeMac::MacOSEventsFromAXEvent). Switched off, it is
    // therefore plain text there.
    final isPlain = isMac && !widget.enabled;
    final input = MouseRegion(
      cursor: widget.enabled ? SystemMouseCursors.text : MouseCursor.defer,
      child: MergeSemantics(
        child: Semantics(
          label: widget.label,
          enabled: widget.enabled,
          value: isPlain && !widget.obscure ? widget.controller.text : null,
          child: _gestures.buildGestureDetector(
            behavior: HitTestBehavior.translucent,
            child: RepaintBoundary(
              child: Stack(
                alignment: AlignmentDirectional.centerStart,
                children: [
                  if (widget.placeholder case final text?)
                    ExcludeSemantics(
                      child: ValueListenableBuilder(
                        valueListenable: widget.controller,
                        builder: (context, value, _) => value.text.isEmpty
                            ? Text(
                                text,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: style.copyWith(
                                  color: theme.colors.textMuted,
                                ),
                              )
                            : const SizedBox(),
                      ),
                    ),
                  ExcludeSemantics(excluding: isPlain, child: field),
                ],
              ),
            ),
          ),
        ),
      ),
    );
    // Flutter gives a native text field on macOS its text, but no name. The
    // group around it has one.
    return isMac
        ? Semantics(
            container: true,
            explicitChildNodes: true,
            label: widget.label,
            child: input,
          )
        : input;
  }
}

/// Gives the keyboard to the field with [node], also if it is there already.
/// With real keys, what is typed next takes the place of what is in it.
void takeTextField(FocusNode node) {
  node.requestFocus();
  final context = node.context;
  // It still names a field that is gone.
  if (context == null || !context.mounted || isTouchPlatform) return;
  final field = context.findAncestorStateOfType<EditableTextState>();
  if (field == null) return;
  final controller = field.widget.controller;
  controller.selection = TextSelection(
    baseOffset: 0,
    extentOffset: controller.text.length,
  );
}

/// Whether fingers are the usual way to point here.
bool get isTouchPlatform => switch (defaultTargetPlatform) {
  TargetPlatform.iOS || TargetPlatform.android => true,
  _ => false,
};
