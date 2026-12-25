// SPDX-License-Identifier: AGPL-3.0-or-later
import 'package:flutter/widgets.dart';

import '../controls/app_button.dart';
import '../controls/app_pressable.dart';
import '../icons/app_icon.dart';
import '../icons/icon_data.dart';
import '../icons/icons.g.dart';
import '../layers/app_glass.dart';
import '../theme/app_theme.dart';
import '../tokens.g.dart';
import 'app_text_input.dart' show isTouchPlatform;

/// Above the field: which message is answered or changed. With [actions]
/// something is wrong with that message, and [text] says what.
class AppReplyBar extends StatelessWidget {
  const AppReplyBar({
    super.key,
    required this.icon,
    required this.title,
    required this.text,
    required this.closeLabel,
    required this.onClose,
    this.onPressed,
    this.actions = const [],
    this.isTight = false,
  });

  final AppIconData icon;
  final String title;
  final String text;
  final String closeLabel;
  final VoidCallback onClose;

  /// Leads to the message. If [isTight] leaves [actions] out, it has to lead to
  /// them.
  final VoidCallback? onPressed;

  /// What can be done now.
  final List<Widget> actions;

  /// Everything on one line.
  final bool isTight;

  @override
  Widget build(BuildContext context) {
    final theme = AppTheme.of(context);
    final colors = theme.colors;
    final warns = actions.isNotEmpty;
    final titleStyle = theme.text(AppTextSizes.small, weight: FontWeight.w600);
    final textStyle = theme.text(AppTextSizes.small, color: colors.textMuted);
    final Widget words = isTight
        ? Text.rich(
            TextSpan(
              children: [
                // What is wrong says more than whom it is about.
                if (!warns) TextSpan(text: '$title  ', style: titleStyle),
                TextSpan(text: text, style: textStyle),
              ],
            ),
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
          )
        : Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(
                title,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: titleStyle,
              ),
              Text(
                text,
                maxLines: warns ? 3 : 1,
                overflow: TextOverflow.ellipsis,
                style: textStyle,
              ),
            ],
          );
    return AppGlass(
      radius: AppRadii.xl,
      isSolid: true,
      padding: isTight
          ? const EdgeInsetsDirectional.only(start: 16)
          : const EdgeInsetsDirectional.fromSTEB(16, 6, 6, 6),
      child: Row(
        children: [
          AppIcon(
            warns ? AppIcons.warning : icon,
            size: AppTextSizes.title,
            color: warns ? colors.warning : colors.textMuted,
          ),
          const SizedBox(width: 11),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                Semantics(
                  liveRegion: warns,
                  child: onPressed == null
                      ? MergeSemantics(child: words)
                      : AppPressable(
                          onPressed: onPressed,
                          label: '$title, $text',
                          radius: AppRadii.xs,
                          shrinks: false,
                          builder: (context, state) => Container(
                            width: double.infinity,
                            constraints: BoxConstraints(
                              minHeight: isTouchPlatform
                                  ? AppControlSizes.touch
                                  : 0,
                            ),
                            alignment: AlignmentDirectional.centerStart,
                            child: words,
                          ),
                        ),
                ),
                if (warns && !isTight)
                  // The room around the words of a link starts earlier.
                  Transform.translate(
                    offset: const Offset(-6, 0),
                    child: Wrap(spacing: 14, children: actions),
                  ),
              ],
            ),
          ),
          AppIconButton(
            icon: AppIcon(AppIcons.close),
            label: closeLabel,
            touch: isTouchPlatform || isTight,
            onPressed: onClose,
          ),
        ],
      ),
    );
  }
}
