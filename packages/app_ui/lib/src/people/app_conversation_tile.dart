// SPDX-License-Identifier: AGPL-3.0-or-later
import 'package:flutter/widgets.dart';

import '../controls/app_pressable.dart';
import '../theme/app_theme.dart';
import '../tokens.g.dart';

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
    this.muted = false,
    this.selected = false,
    required this.onPressed,
  }) : assert(unread == 0 || unreadLabel != null);

  final Widget avatar;
  final String name;
  final String preview;
  final String time;

  /// The whole date where [time] is a short form. Read aloud.
  final String? timeLabel;
  final int unread;

  /// The number in words, such as "3 unread messages". Read aloud.
  final String? unreadLabel;

  /// A muted conversation counts quietly, without the signal colour.
  final bool muted;
  final bool selected;
  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) {
    final theme = AppTheme.of(context);
    final colors = theme.colors;
    final quiet = theme.text(AppTextSizes.small, color: colors.textMuted);
    return AppPressable(
      onPressed: onPressed,
      selected: selected,
      radius: AppRadii.l,
      label: [
        name,
        if (unread > 0) unreadLabel!,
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
                  Row(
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
                      Text(
                        time,
                        style: theme.text(
                          AppTextSizes.caption,
                          color: colors.textMuted,
                        ),
                      ),
                    ],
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
