// SPDX-License-Identifier: AGPL-3.0-or-later
import 'package:flutter/widgets.dart';

import '../controls/app_pressable.dart';
import '../theme/app_theme.dart';
import '../tokens.g.dart';
import 'app_text_input.dart' show isTouchPlatform;

/// Cut, copy, paste and select all, beside the selection.
class AppTextMenu extends StatelessWidget {
  const AppTextMenu({super.key, required this.anchors, required this.items});

  final TextSelectionToolbarAnchors anchors;
  final List<ContextMenuButtonItem> items;

  static String? _labelOf(BuildContext context, ContextMenuButtonItem item) {
    final texts = WidgetsLocalizations.of(context);
    return switch (item.type) {
      ContextMenuButtonType.cut => texts.cutButtonLabel,
      ContextMenuButtonType.copy => texts.copyButtonLabel,
      ContextMenuButtonType.paste => texts.pasteButtonLabel,
      ContextMenuButtonType.selectAll => texts.selectAllButtonLabel,
      // The others hand the text to a search engine or another program.
      _ => null,
    };
  }

  @override
  Widget build(BuildContext context) {
    final entries = [
      for (final item in items)
        if (_labelOf(context, item) case final label?)
          AppMenuEntry(label, item.onPressed),
    ];
    return entries.isEmpty
        ? const SizedBox()
        : _MenuPanel(anchors: anchors, entries: entries);
  }
}

/// One line of a menu. Without [onPressed] it is not possible now.
@immutable
final class AppMenuEntry {
  const AppMenuEntry(this.label, this.onPressed);

  final String label;
  final VoidCallback? onPressed;
}

/// Opens a menu at [position] on the screen. Esc and a click beside it close
/// it; the arrows and Tab move in it.
Future<void> showAppMenu(
  BuildContext context, {
  required Offset position,
  required List<AppMenuEntry> entries,
  required String closeLabel,
}) => showGeneralDialog<void>(
  context: context,
  useRootNavigator: false,
  barrierDismissible: true,
  barrierLabel: closeLabel,
  barrierColor: const Color(0x00000000),
  transitionDuration: AppTheme.of(context).duration(AppDurations.fast),
  transitionBuilder: (context, animation, _, child) =>
      FadeTransition(opacity: animation, child: child),
  pageBuilder: (context, _, _) => Semantics(
    scopesRoute: true,
    explicitChildNodes: true,
    child: _MenuPanel(
      anchors: TextSelectionToolbarAnchors(primaryAnchor: position),
      takesFocus: true,
      entries: [
        for (final entry in entries)
          AppMenuEntry(
            entry.label,
            entry.onPressed == null
                ? null
                : () {
                    Navigator.pop(context);
                    entry.onPressed!();
                  },
          ),
      ],
    ),
  ),
);

class _MenuPanel extends StatelessWidget {
  const _MenuPanel({
    required this.anchors,
    required this.entries,
    this.takesFocus = false,
  });

  final TextSelectionToolbarAnchors anchors;
  final List<AppMenuEntry> entries;
  final bool takesFocus;

  @override
  Widget build(BuildContext context) {
    final theme = AppTheme.of(context);
    final above = anchors.primaryAnchor;
    final padding = MediaQuery.paddingOf(context).top + 8;
    return CustomSingleChildLayout(
      delegate: TextSelectionToolbarLayoutDelegate(
        anchorAbove: above - const Offset(0, 8),
        anchorBelow: (anchors.secondaryAnchor ?? above) + const Offset(0, 8),
        fitsAbove: above.dy - padding > AppControlSizes.touch + 16,
      ),
      child: Container(
        padding: const EdgeInsets.all(4),
        decoration: BoxDecoration(
          color: theme.colors.dialog,
          borderRadius: theme.radius(AppRadii.m),
          boxShadow: theme.shadow(theme.colors.floatingShadow),
        ),
        child: Wrap(
          children: [
            for (final (i, entry) in entries.indexed)
              AppPressable(
                onPressed: entry.onPressed,
                autofocus: takesFocus && i == 0,
                radius: AppRadii.s,
                builder: (context, state) => Container(
                  constraints: BoxConstraints(
                    minHeight: isTouchPlatform
                        ? AppControlSizes.touch
                        : AppControlSizes.compact,
                  ),

                  padding: const EdgeInsets.symmetric(
                    horizontal: 12,
                    vertical: 6,
                  ),
                  decoration: BoxDecoration(
                    color: state.hovered || state.pressed
                        ? theme.colors.hover
                        : null,
                    borderRadius: theme.radius(AppRadii.s),
                  ),
                  child: Center(
                    widthFactor: 1,
                    heightFactor: 1,
                    child: Text(
                      entry.label,
                      style: theme.text(
                        AppTextSizes.small,
                        weight: FontWeight.w500,
                      ),
                    ),
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }
}

/// The two drops that fingers drag to change a selection.
class AppSelectionHandles extends TextSelectionControls
    with TextSelectionHandleControls {
  AppSelectionHandles._();

  static final instance = AppSelectionHandles._();

  static const _size = 20.0;

  @override
  Size getHandleSize(double textLineHeight) => const Size.square(_size);

  @override
  Offset getHandleAnchor(TextSelectionHandleType type, double textLineHeight) =>
      switch (type) {
        TextSelectionHandleType.left => const Offset(_size, 0),
        TextSelectionHandleType.right => Offset.zero,
        TextSelectionHandleType.collapsed => const Offset(_size / 2, -2),
      };

  @override
  Widget buildHandle(
    BuildContext context,
    TextSelectionHandleType type,
    double textLineHeight, [
    VoidCallback? onTap,
  ]) {
    const round = Radius.circular(_size / 2);
    return GestureDetector(
      onTap: onTap,
      behavior: HitTestBehavior.translucent,
      child: DecoratedBox(
        decoration: BoxDecoration(
          color: AppTheme.of(context).colors.accent,
          borderRadius: BorderRadius.only(
            topLeft: type == TextSelectionHandleType.right
                ? Radius.zero
                : round,
            topRight: type == TextSelectionHandleType.left
                ? Radius.zero
                : round,
            bottomLeft: round,
            bottomRight: round,
          ),
        ),
        child: const SizedBox.square(dimension: _size),
      ),
    );
  }
}
