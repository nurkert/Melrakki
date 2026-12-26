// SPDX-License-Identifier: AGPL-3.0-or-later
import 'package:flutter/semantics.dart';
import 'package:flutter/widgets.dart';

import '../controls/app_pressable.dart';
import '../icons/app_icon.dart';
import '../icons/icons.g.dart';
import '../input/app_text_input.dart' show isTouchPlatform;
import '../theme/app_theme.dart';
import '../tokens.g.dart';
import '../touch/app_haptics.dart';

/// One conversation in the list.
class AppConversationTile extends StatelessWidget {
  const AppConversationTile({
    super.key,
    required this.avatar,
    required this.name,
    required this.preview,
    required this.time,
    this.timeLabel,
    this.unread = 0,
    this.unreadLabel,
    this.isMarked = false,
    this.markedLabel,
    this.address,
    this.muted = false,
    this.mutedLabel,
    this.selected = false,
    required this.onPressed,
    this.onMenu,
    this.menuHint,
    this.spokenActions = const {},
  }) : assert(unread == 0 || unreadLabel != null),
       assert(!isMarked || markedLabel != null),
       assert(!muted || mutedLabel != null);

  final Widget avatar;
  final String name;
  final String preview;
  final String time;

  /// The whole date where [time] is a short form. Read aloud.
  final String? timeLabel;
  final int unread;

  /// The number in words, such as "3 unread messages". Read aloud.
  final String? unreadLabel;

  /// Set to unread by hand: a mark without a number.
  final bool isMarked;
  final String? markedLabel;

  /// Tells it from another conversation with the same [name].
  final String? address;

  /// Shown by a symbol; what is new counts quietly, without the signal colour.
  final bool muted;
  final String? mutedLabel;
  final bool selected;
  final VoidCallback onPressed;

  /// Right click and long press. Gets the place that the menu belongs to.
  final ValueChanged<Rect>? onMenu;

  /// Read aloud: what a long press does.
  final String? menuHint;

  /// The entries of the menu for screen readers.
  final Map<String, VoidCallback> spokenActions;

  @override
  Widget build(BuildContext context) {
    final theme = AppTheme.of(context);
    final colors = theme.colors;
    final quiet = theme.text(AppTextSizes.small, color: colors.textMuted);
    final tile = AppPressable(
      onPressed: onPressed,
      selected: selected,
      radius: AppRadii.l,
      label: [
        name,
        ?address,
        if (muted) mutedLabel!,
        if (unread > 0) unreadLabel! else if (isMarked) markedLabel!,
        preview,
        timeLabel ?? time,
      ].where((part) => part.isNotEmpty).join(', '),
      builder: (context, state) => AnimatedContainer(
        duration: theme.duration(AppDurations.fast),
        padding: EdgeInsets.symmetric(horizontal: 10, vertical: theme.space(9)),
        decoration: BoxDecoration(
          color: selected
              ? colors.selected
              : state.hovered
              ? colors.hover
              : const Color(0x00000000),
          borderRadius: theme.radius(AppRadii.l),
        ),
        child: Row(
          children: [
            avatar,
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  LayoutBuilder(
                    builder: (context, box) => Row(
                      children: [
                        Expanded(
                          child: Text(
                            name,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: theme.text(
                              AppTextSizes.body,
                              weight: FontWeight.w600,
                            ),
                          ),
                        ),
                        const SizedBox(width: 8),
                        if (muted) ...[
                          AppIcon(
                            AppIcons.bellOff,
                            size: AppTextSizes.body,
                            color: colors.textMuted,
                          ),
                          const SizedBox(width: 4),
                        ],
                        // In large text it leaves some room for the name.
                        ConstrainedBox(
                          constraints: BoxConstraints(
                            maxWidth: box.maxWidth * 0.6,
                          ),
                          child: Text(
                            time,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: theme.text(
                              AppTextSizes.caption,
                              color: colors.textMuted,
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                  if (address != null)
                    Text(
                      address!,
                      // Never cut: its end says whose it is.
                      style: theme.text(
                        AppTextSizes.caption,
                        weight: FontWeight.w600,
                        color: colors.textMuted,
                      ),
                    ),
                  Row(
                    children: [
                      Expanded(
                        child: Text(
                          preview,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: quiet,
                        ),
                      ),
                      if (unread > 0) ...[
                        const SizedBox(width: 8),
                        _UnreadCount(unread, muted: muted),
                      ] else if (isMarked) ...[
                        const SizedBox(width: 8),
                        Container(
                          width: 10,
                          height: 10,
                          margin: const EdgeInsets.all(4),
                          decoration: BoxDecoration(
                            color: muted ? colors.textMuted : colors.unreadDot,
                            shape: BoxShape.circle,
                          ),
                        ),
                      ],
                    ],
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
    final onMenu = this.onMenu;
    if (onMenu == null) return tile;
    return MergeSemantics(
      child: Semantics(
        onLongPressHint: menuHint,
        onLongPress: () => onMenu(_placeOf(context)),
        customSemanticsActions: {
          for (final MapEntry(:key, :value) in spokenActions.entries)
            CustomSemanticsAction(label: key): value,
        },
        child: GestureDetector(
          excludeFromSemantics: true,
          onSecondaryTapUp: (details) =>
              onMenu(details.globalPosition & Size.zero),
          onLongPressStart: isTouchPlatform
              ? (_) {
                  AppHaptics.of(context).mark();
                  onMenu(_placeOf(context));
                }
              : null,
          child: tile,
        ),
      ),
    );
  }

  static Rect _placeOf(BuildContext context) {
    final box = context.findRenderObject()! as RenderBox;
    return box.localToGlobal(Offset.zero) & box.size;
  }
}

class _UnreadCount extends StatelessWidget {
  const _UnreadCount(this.count, {required this.muted});

  final int count;
  final bool muted;

  @override
  Widget build(BuildContext context) {
    final theme = AppTheme.of(context);
    final colors = theme.colors;
    return Container(
      constraints: const BoxConstraints(minWidth: 18, minHeight: 18),
      padding: const EdgeInsets.symmetric(horizontal: 5),
      decoration: BoxDecoration(
        color: muted ? colors.fill : colors.badge,
        borderRadius: theme.radius(AppRadii.full),
      ),
      child: Text(
        count > 999 ? '999+' : '$count',
        textAlign: TextAlign.center,
        style: theme.text(
          AppTextSizes.caption,
          weight: FontWeight.w600,
          color: muted ? colors.text : colors.onColor,
        ),
      ),
    );
  }
}
