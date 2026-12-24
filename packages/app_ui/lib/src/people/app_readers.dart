// SPDX-License-Identifier: AGPL-3.0-or-later
import 'package:flutter/widgets.dart';

import '../controls/app_pressable.dart';
import '../controls/app_tooltip.dart';
import '../input/app_text_input.dart' show isTouchPlatform;
import '../theme/app_theme.dart';
import '../tokens.g.dart';
import 'app_avatar.dart';

/// Who has read up to a message: small pictures below it.
class AppReaders extends StatelessWidget {
  const AppReaders({
    super.key,
    required this.people,
    required this.label,
    required this.names,
    required this.onPressed,
  });

  final List<({String id, String name})> people;

  /// Read aloud.
  final String label;

  /// While the pointer rests on them.
  final String names;

  /// Shows who and when.
  final VoidCallback onPressed;

  /// A finger needs more height than the pictures have. They lie at the lower
  /// end of it, and so much of the rest may lie on what is above: more on a
  /// bubble than on its reactions, which take presses themselves.
  static double overlap({required bool onReactions}) => !isTouchPlatform
      ? 0
      : onReactions
      ? 5
      : 22;

  static const _size = 16.0;
  static const _step = 11.0;
  static const _most = 4;

  @override
  Widget build(BuildContext context) {
    final theme = AppTheme.of(context);
    final shown = people.take(_most).toList();
    return AppTooltip(
      text: names,
      child: AppPressable(
        onPressed: onPressed,
        label: label,
        minSize: isTouchPlatform ? AppControlSizes.touch : 0,
        builder: (context, _) => SizedBox(
          height: isTouchPlatform ? AppControlSizes.touch : null,
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.end,
            mainAxisSize: MainAxisSize.min,
            children: [
              SizedBox(
                width: _size + _step * (shown.length - 1),
                height: _size,
                child: Stack(
                  children: [
                    for (final (i, person) in shown.indexed)
                      PositionedDirectional(
                        start: i * _step,
                        child: DecoratedBox(
                          decoration: BoxDecoration(
                            shape: BoxShape.circle,
                            boxShadow: [
                              BoxShadow(
                                color: theme.colors.window,
                                spreadRadius: 1,
                              ),
                            ],
                          ),
                          child: AppAvatar(
                            id: person.id,
                            name: person.name,
                            size: _size,
                          ),
                        ),
                      ),
                  ],
                ),
              ),
              if (people.length > _most) ...[
                const SizedBox(width: 4),
                Text(
                  '+${people.length - _most}',
                  style: theme.text(
                    AppTextSizes.caption,
                    color: theme.colors.textMuted,
                  ),
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}
