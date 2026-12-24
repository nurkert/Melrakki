// SPDX-License-Identifier: AGPL-3.0-or-later
import 'package:flutter/widgets.dart';

import '../controls/app_pressable.dart';
import '../icons/app_icon.dart';
import '../icons/icon_data.dart';
import '../input/app_text_input.dart' show isTouchPlatform;
import '../theme/app_theme.dart';
import '../tokens.g.dart';
import 'app_glass.dart';

/// One line of a menu.
@immutable
final class AppContextMenuEntry {
  const AppContextMenuEntry(
    this.label,
    this.icon,
    this.onPressed, {
    this.isDanger = false,
  });

  final String label;
  final AppIconData icon;
  final VoidCallback onPressed;

  /// It takes something away.
  final bool isDanger;
}

/// Opens a menu beside [place], such as a row or the tip of the pointer.
///
/// Esc and a press beside it close it. The arrows and Tab move in it.
Future<void> showAppContextMenu(
  BuildContext context, {
  required Rect place,
  required String label,
  required List<AppContextMenuEntry> entries,
  required String closeLabel,
}) {
  final theme = AppTheme.of(context);
  final box = Navigator.of(context).context.findRenderObject()! as RenderBox;
  final from = box.globalToLocal(place.topLeft) & place.size;
  return showGeneralDialog<void>(
    context: context,
    useRootNavigator: false,
    barrierDismissible: true,
    barrierLabel: closeLabel,
    barrierColor: const Color(0x00000000),
    transitionDuration: AppDurations.fast,
    transitionBuilder: (_, _, _, child) => child,
    pageBuilder: (context, animation, _) {
      final media = MediaQuery.of(context);
      final menu = AppMenuEntries(
        entries: entries,
        takesFocus: true,
        run: (action) {
          Navigator.pop(context);
          action();
        },
      );
      return Semantics(
        scopesRoute: true,
        explicitChildNodes: true,
        label: label,
        child: CustomSingleChildLayout(
          delegate: _Beside(
            from,
            media.padding + media.viewInsets + const EdgeInsets.all(12),
            isLtr: Directionality.of(context) == TextDirection.ltr,
          ),
          child: FadeTransition(
            opacity: animation,
            child: theme.reduceMotion
                ? menu
                : ScaleTransition(
                    alignment: Alignment.topLeft,
                    scale: animation.drive(
                      Tween(
                        begin: 0.94,
                        end: 1.0,
                      ).chain(CurveTween(curve: Curves.easeOutCubic)),
                    ),
                    child: menu,
                  ),
          ),
        ),
      );
    },
  );
}

/// Below what it belongs to, or above where there is no room.
class _Beside extends SingleChildLayoutDelegate {
  const _Beside(this.from, this.safe, {required this.isLtr});

  final Rect from;
  final EdgeInsets safe;
  final bool isLtr;

  static const _gap = 4.0;

  @override
  BoxConstraints getConstraintsForChild(BoxConstraints constraints) =>
      BoxConstraints.loose(safe.deflateSize(constraints.biggest));

  @override
  Offset getPositionForChild(Size size, Size child) {
    final room = safe.deflateRect(Offset.zero & size);
    final below = from.bottom + _gap;
    final top = below + child.height <= room.bottom
        ? below
        : from.top - _gap - child.height;
    return Offset(
      (isLtr ? from.left : from.right - child.width).clamp(
        room.left,
        room.right - child.width,
      ),
      top.clamp(room.top, room.bottom - child.height),
    );
  }

  @override
  bool shouldRelayout(_Beside old) => from != old.from || safe != old.safe;
}

/// The lines of a menu, on the ground they float on.
class AppMenuEntries extends StatelessWidget {
  const AppMenuEntries({
    super.key,
    required this.entries,
    required this.takesFocus,
    required this.run,
  });

  final List<AppContextMenuEntry> entries;

  /// Whether the keyboard goes to the first of them.
  final bool takesFocus;

  /// Closes the menu and does what was chosen.
  final void Function(VoidCallback) run;

  @override
  Widget build(BuildContext context) {
    final theme = AppTheme.of(context);
    final colors = theme.colors;
    return AppGlass(
      isSolid: true,
      radius: AppRadii.xl,
      padding: const EdgeInsets.all(6),
      child: ConstrainedBox(
        constraints: const BoxConstraints(minWidth: 204, maxWidth: 320),
        child: SingleChildScrollView(
          child: IntrinsicWidth(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              mainAxisSize: MainAxisSize.min,
              children: [
                for (final (i, entry) in entries.indexed)
                  AppPressable(
                    autofocus: takesFocus && i == 0,
                    radius: AppRadii.l,
                    ringGap: -3,
                    shrinks: false,
                    onPressed: () => run(entry.onPressed),
                    builder: (context, state) {
                      final color = entry.isDanger
                          ? colors.warning
                          : colors.text;
                      return Container(
                        constraints: BoxConstraints(
                          minHeight: isTouchPlatform
                              ? AppControlSizes.touch
                              : 36,
                        ),
                        padding: const EdgeInsetsDirectional.fromSTEB(
                          14,
                          6,
                          12,
                          6,
                        ),
                        decoration: BoxDecoration(
                          color: state.hovered || state.pressed
                              ? colors.hover
                              : null,
                          borderRadius: theme.radius(AppRadii.l),
                        ),
                        child: Row(
                          children: [
                            Expanded(
                              child: Text(
                                entry.label,
                                style: theme.text(
                                  AppTextSizes.body,
                                  color: color,
                                ),
                              ),
                            ),
                            const SizedBox(width: 18),
                            AppIcon(
                              entry.icon,
                              size: AppTextSizes.heading,
                              color: entry.isDanger ? color : colors.textMuted,
                            ),
                          ],
                        ),
                      );
                    },
                  ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
