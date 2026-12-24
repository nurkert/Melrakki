// SPDX-License-Identifier: AGPL-3.0-or-later
import 'package:flutter/widgets.dart';

import '../controls/app_pressable.dart';
import '../theme/app_theme.dart';
import '../tokens.g.dart';

/// Somebody asks for something, at the top of the list: who, what, and the ways
/// to answer. A press on it shows everything about it.
class AppRequest extends StatelessWidget {
  const AppRequest({
    super.key,
    required this.avatar,
    required this.title,
    required this.text,
    this.address,
    required this.actions,
    this.warning,
    this.onPressed,
  });

  final Widget avatar;
  final String title;
  final String text;

  /// The one thing that says who it is. Never cut off here: whoever gives a
  /// long one shortens it where nobody is mistaken.
  final String? address;
  final List<Widget> actions;

  /// What went wrong with an answer.
  final String? warning;
  final VoidCallback? onPressed;

  @override
  Widget build(BuildContext context) {
    final theme = AppTheme.of(context);
    final colors = theme.colors;
    final words = Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        avatar,
        const SizedBox(width: 12),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(
                title,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: theme.text(AppTextSizes.body, weight: FontWeight.w600),
              ),
              Text(
                text,
                // Somebody else chose some of it. The rest stands behind a
                // press.
                maxLines: 3,
                overflow: TextOverflow.ellipsis,
                style: theme.text(AppTextSizes.small, color: colors.textMuted),
              ),
              if (address != null)
                Text(
                  address!,
                  style: theme.text(
                    AppTextSizes.caption,
                    weight: FontWeight.w600,
                    color: colors.textMuted,
                  ),
                ),
            ],
          ),
        ),
      ],
    );
    return Semantics(
      container: true,
      explicitChildNodes: true,
      child: Container(
        padding: const EdgeInsets.all(5),
        decoration: BoxDecoration(
          // Visible on the window and on the pane beside a chat.
          color: colors.hover,
          borderRadius: theme.radius(AppRadii.l),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          mainAxisSize: MainAxisSize.min,
          children: [
            if (onPressed == null)
              Padding(padding: const EdgeInsets.all(7), child: words)
            else
              AppPressable(
                onPressed: onPressed,
                radius: AppRadii.m,
                ringGap: -3,
                shrinks: false,
                builder: (context, state) => Container(
                  padding: const EdgeInsets.all(7),
                  decoration: BoxDecoration(
                    color: state.hovered || state.pressed ? colors.hover : null,
                    borderRadius: theme.radius(AppRadii.m),
                  ),
                  child: words,
                ),
              ),
            if (warning != null)
              Semantics(
                liveRegion: true,
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(7, 0, 7, 7),
                  child: Text(
                    warning!,
                    style: theme.text(
                      AppTextSizes.small,
                      color: colors.warning,
                    ),
                  ),
                ),
              ),
            Padding(
              padding: const EdgeInsets.fromLTRB(5, 0, 5, 5),
              child: Wrap(spacing: 6, runSpacing: 6, children: actions),
            ),
          ],
        ),
      ),
    );
  }
}
