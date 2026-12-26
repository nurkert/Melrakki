// SPDX-License-Identifier: AGPL-3.0-or-later
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';

import '../controls/app_button.dart';
import '../controls/app_pressable.dart';
import '../icons/app_icon.dart';
import '../icons/icons.g.dart';
import '../theme/app_theme.dart';
import '../tokens.g.dart';
import 'app_text_input.dart';

/// A labelled field in a form. With [revealLabel] it holds a secret and has a
/// button that shows it.
class AppTextField extends StatefulWidget {
  const AppTextField({
    super.key,
    required this.label,
    required this.controller,
    this.focusNode,
    this.hint,
    this.placeholder,
    this.error,
    this.revealLabel,
    this.concealLabel,
    this.enabled = true,
    this.autofocus = false,
    this.maxLines = 1,
    this.isProse = false,
    this.capitalization = TextCapitalization.none,
    this.keyboardType,
    this.action = TextInputAction.next,
    this.autofillHints,
    this.formatters,
    this.beside,
    this.below,
    this.onChanged,
    this.onSubmitted,
  }) : assert((revealLabel == null) == (concealLabel == null));

  final String label;
  final TextEditingController controller;
  final FocusNode? focusNode;

  /// Below the field, while there is no [error].
  final String? hint;
  final String? placeholder;

  /// What is wrong and what to do. Read aloud when it appears.
  final String? error;
  final String? revealLabel;
  final String? concealLabel;
  final bool enabled;
  final bool autofocus;
  final int maxLines;

  /// Ordinary writing, see [AppTextInput.isProse].
  final bool isProse;
  final TextCapitalization capitalization;
  final TextInputType? keyboardType;
  final TextInputAction action;

  /// For password managers. Null keeps the system from storing or offering
  /// anything here; an empty list would not.
  final List<String>? autofillHints;
  final List<TextInputFormatter>? formatters;

  /// On the line of the field, after it, for what belongs to its text.
  final Widget? beside;

  /// In place of [hint] and [error], where they need more than one line of
  /// text. The frame still shows that there is an [error].
  final Widget? below;
  final ValueChanged<String>? onChanged;
  final ValueChanged<String>? onSubmitted;

  @override
  State<AppTextField> createState() => _AppTextFieldState();
}

class _AppTextFieldState extends State<AppTextField> {
  bool _isRevealed = false;

  Widget _line(Widget field) => widget.beside == null
      ? field
      : Row(
          children: [
            Expanded(child: field),
            const SizedBox(width: 8),
            widget.beside!,
          ],
        );

  @override
  Widget build(BuildContext context) {
    final theme = AppTheme.of(context);
    final colors = theme.colors;
    final reveal = widget.revealLabel;
    return Opacity(
      opacity: widget.enabled ? 1 : 0.5,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(18, 0, 18, 6),
            // The field itself carries the label for screen readers.
            child: ExcludeSemantics(
              child: Text(
                widget.label,
                style: theme.text(AppTextSizes.small, weight: FontWeight.w600),
              ),
            ),
          ),
          _line(
            AppFieldFrame(
              warns: widget.error != null,
              radius: widget.maxLines == 1 ? AppRadii.full : AppRadii.xl,
              child: Row(
                children: [
                  Expanded(
                    child: Padding(
                      padding: const EdgeInsets.symmetric(vertical: 11),
                      child: AppTextInput(
                        controller: widget.controller,
                        focusNode: widget.focusNode,
                        label: widget.label,
                        placeholder: widget.placeholder,
                        enabled: widget.enabled,
                        autofocus: widget.autofocus,
                        obscure: reveal != null && !_isRevealed,
                        maxLines: widget.maxLines,
                        minLines: widget.maxLines == 1 ? null : 2,
                        isProse: widget.isProse,
                        capitalization: widget.capitalization,
                        keyboardType: widget.keyboardType,
                        action: widget.action,
                        autofillHints: widget.autofillHints,
                        formatters: widget.formatters,
                        onChanged: widget.onChanged,
                        onSubmitted: widget.onSubmitted,
                      ),
                    ),
                  ),
                  if (reveal != null)
                    AppIconButton(
                      icon: AppIcon(
                        _isRevealed ? AppIcons.eyeOff : AppIcons.eye,
                        color: colors.textMuted,
                      ),
                      label: _isRevealed ? widget.concealLabel! : reveal,
                      touch: isTouchPlatform,
                      onPressed: widget.enabled
                          ? () => setState(() => _isRevealed = !_isRevealed)
                          : null,
                    ),
                ],
              ),
            ),
          ),
          if (widget.below case final below?)
            below
          else if (widget.error case final error?)
            AppFieldMessage(error, tone: AppFieldTone.warning)
          else if (widget.hint case final hint?)
            AppFieldMessage(hint),
        ],
      ),
    );
  }
}

/// How much an [AppFieldMessage] matters. All but a [hint] have a sign and are
/// read aloud when they appear.
enum AppFieldTone { hint, note, warning }

/// What stands below a field.
class AppFieldMessage extends StatelessWidget {
  const AppFieldMessage(
    this.text, {
    super.key,
    this.tone = AppFieldTone.hint,
    this.isNews = true,
  });

  final String text;
  final AppFieldTone tone;

  /// False keeps a change of the [text] from being read aloud.
  final bool isNews;

  static const _padding = EdgeInsets.fromLTRB(18, 7, 18, 0);
  static const _gap = 6.0;

  /// Nothing but the room that [text] takes with a sign.
  static Widget room(BuildContext context, String text) => ExcludeSemantics(
    child: Opacity(
      opacity: 0,
      child: Padding(
        padding:
            _padding + const EdgeInsets.only(left: _gap + AppTextSizes.title),
        child: RichText(
          text: TextSpan(
            text: text,
            // The font comes from around it, as for every other text.
            style: DefaultTextStyle.of(context).style
                .merge(AppTheme.of(context).text(AppTextSizes.small)),
          ),
          textScaler: MediaQuery.textScalerOf(context),
        ),
      ),
    ),
  );

  @override
  Widget build(BuildContext context) {
    final theme = AppTheme.of(context);
    final color = switch (tone) {
      AppFieldTone.hint => theme.colors.textMuted,
      AppFieldTone.note => theme.colors.text,
      AppFieldTone.warning => theme.colors.warning,
    };
    return Padding(
      padding: _padding,
      child: Semantics(
        liveRegion: tone != AppFieldTone.hint && isNews,
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            if (tone != AppFieldTone.hint) ...[
              Padding(
                padding: const EdgeInsets.only(top: 1),
                child: AppIcon(
                  tone == AppFieldTone.note ? AppIcons.info : AppIcons.warning,
                  size: AppTextSizes.title,
                  color: color,
                ),
              ),
              const SizedBox(width: _gap),
            ],
            Expanded(
              child: Text(
                text,
                style: theme.text(AppTextSizes.small, color: color),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// The ground of a field with its ring for the focus.
class AppFieldFrame extends StatefulWidget {
  const AppFieldFrame({
    super.key,
    this.radius = AppRadii.full,
    this.warns = false,
    this.minHeight = 48,
    this.padding = const EdgeInsetsDirectional.only(start: 18, end: 8),
    required this.child,
  });

  final double radius;
  final bool warns;
  final double minHeight;
  final EdgeInsetsGeometry padding;
  final Widget child;

  @override
  State<AppFieldFrame> createState() => _AppFieldFrameState();
}

class _AppFieldFrameState extends State<AppFieldFrame> {
  bool _isFocused = false;

  @override
  void initState() {
    super.initState();
    FocusManager.instance.addListener(_onFocus);
  }

  @override
  void dispose() {
    FocusManager.instance.removeListener(_onFocus);
    super.dispose();
  }

  /// Only for the text of this field. A button inside it shows its own ring.
  void _onFocus() {
    final focus = FocusManager.instance.primaryFocus?.context;
    final isFocused =
        focus != null &&
        focus.mounted &&
        focus.findAncestorWidgetOfExactType<EditableText>() != null &&
        focus.findAncestorStateOfType<_AppFieldFrameState>() == this;
    if (isFocused != _isFocused) setState(() => _isFocused = isFocused);
  }

  @override
  Widget build(BuildContext context) {
    final theme = AppTheme.of(context);
    final colors = theme.colors;
    return AnimatedContainer(
      duration: theme.duration(AppDurations.fast),
      constraints: BoxConstraints(minHeight: widget.minHeight),
      padding: widget.padding,
      decoration: BoxDecoration(
        color: colors.tint,
        borderRadius: theme.radius(widget.radius),
      ),
      foregroundDecoration: BoxDecoration(
        borderRadius: theme.radius(widget.radius),
        border: Border.all(
          color: _isFocused
              ? colors.accent
              : widget.warns
              ? colors.warning
              : const Color(0x00000000),
          width: _isFocused ? 2.5 : 1.5,
        ),
      ),
      alignment: AlignmentDirectional.centerStart,
      child: widget.child,
    );
  }
}

/// Filters a list while typing.
class AppSearchField extends StatelessWidget {
  const AppSearchField({
    super.key,
    required this.controller,
    required this.label,
    required this.clearLabel,
    this.focusNode,
    this.trailing,
    this.touch = false,
    this.autofocus = false,
    this.onChanged,
    this.onSubmitted,
    this.onCancel,
  });

  final TextEditingController controller;
  final String label;
  final String clearLabel;
  final FocusNode? focusNode;

  /// Shown while the field is empty, such as the shortcut.
  final Widget? trailing;
  final bool touch;
  final bool autofocus;
  final ValueChanged<String>? onChanged;
  final ValueChanged<String>? onSubmitted;

  /// After Esc, which also clears the field.
  final VoidCallback? onCancel;

  void _clear() {
    if (controller.text.isEmpty) return;
    controller.clear();
    onChanged?.call('');
  }

  KeyEventResult _onKey(FocusNode node, KeyEvent event) {
    if (event is! KeyDownEvent ||
        event.logicalKey != LogicalKeyboardKey.escape ||
        controller.text.isEmpty && onCancel == null) {
      return KeyEventResult.ignored;
    }
    _clear();
    onCancel?.call();
    return KeyEventResult.handled;
  }

  @override
  Widget build(BuildContext context) {
    final theme = AppTheme.of(context);
    return AppFieldFrame(
      minHeight: touch ? 50 : 38,
      padding: EdgeInsetsDirectional.only(start: touch ? 18 : 14, end: 5),
      child: Row(
        children: [
          AppIcon(
            AppIcons.search,
            size: AppTextSizes.title,
            color: theme.colors.textMuted,
          ),
          const SizedBox(width: 8),
          Expanded(
            child: Focus(
              canRequestFocus: false,
              skipTraversal: true,
              onKeyEvent: _onKey,
              child: AppTextInput(
                controller: controller,
                focusNode: focusNode,
                label: label,
                placeholder: label,
                autofocus: autofocus,
                action: TextInputAction.search,
                style: theme.text(
                  touch ? AppTextSizes.title : AppTextSizes.body,
                ),
                onChanged: onChanged,
                onSubmitted: onSubmitted,
              ),
            ),
          ),
          ValueListenableBuilder(
            valueListenable: controller,
            builder: (context, value, _) => value.text.isEmpty
                ? Padding(
                    padding: const EdgeInsetsDirectional.only(end: 5),
                    child: trailing ?? const SizedBox(),
                  )
                : AppIconButton(
                    icon: AppIcon(
                      AppIcons.close,
                      size: AppTextSizes.title,
                      color: theme.colors.textMuted,
                    ),
                    label: clearLabel,
                    touch: touch,
                    onPressed: _clear,
                  ),
          ),
        ],
      ),
    );
  }
}

/// A setting that is on or off, with its explanation.
class AppSwitchRow extends StatelessWidget {
  const AppSwitchRow({
    super.key,
    required this.label,
    this.hint,
    required this.value,
    required this.onChanged,
  });

  final String label;
  final String? hint;
  final bool value;
  final ValueChanged<bool>? onChanged;

  static const _track = Size(44, 26);

  @override
  Widget build(BuildContext context) {
    final theme = AppTheme.of(context);
    final colors = theme.colors;
    return MergeSemantics(
      child: Semantics(
        toggled: value,
        child: AppPressable(
          onPressed: onChanged == null ? null : () => onChanged!(!value),
          radius: AppRadii.l,
          minSize: AppControlSizes.touch,
          builder: (context, state) => Container(
            padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 13),
            decoration: BoxDecoration(
              color: state.hovered
                  ? Color.alphaBlend(colors.hover, colors.card)
                  : colors.card,
              borderRadius: theme.radius(AppRadii.l),
            ),
            child: Row(
              children: [
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text(
                        label,
                        style: theme.text(
                          AppTextSizes.body,
                          weight: FontWeight.w600,
                        ),
                      ),
                      if (hint != null)
                        Text(
                          hint!,
                          style: theme.text(
                            AppTextSizes.small,
                            color: colors.textMuted,
                          ),
                        ),
                    ],
                  ),
                ),
                const SizedBox(width: 14),
                AnimatedContainer(
                  duration: theme.duration(AppDurations.fast),
                  width: _track.width,
                  height: _track.height,
                  padding: const EdgeInsets.all(3),
                  // The position changes too: colour is not the only cue.
                  alignment: value
                      ? AlignmentDirectional.centerEnd
                      : AlignmentDirectional.centerStart,
                  decoration: BoxDecoration(
                    color: value ? colors.success : colors.fill,
                    borderRadius: theme.radius(AppRadii.full),
                  ),
                  child: Container(
                    width: _track.height - 6,
                    decoration: BoxDecoration(
                      color: colors.onColor,
                      shape: BoxShape.circle,
                      boxShadow: theme.shadow(colors.liftShadow),
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
