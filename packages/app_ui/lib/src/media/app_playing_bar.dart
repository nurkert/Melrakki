// SPDX-License-Identifier: AGPL-3.0-or-later
import 'package:flutter/widgets.dart';

import '../controls/app_button.dart';
import '../controls/app_pressable.dart';
import '../controls/app_tooltip.dart';
import '../icons/app_icon.dart';
import '../icons/icons.g.dart';
import '../input/app_text_input.dart' show isTouchPlatform;
import '../layers/app_glass.dart';
import '../theme/app_theme.dart';
import '../timeline/app_voice_message.dart';
import '../tokens.g.dart';
import 'app_picture.dart';

/// What plays while its message is not on the screen: pause it, go to it, or
/// end it.
class AppPlayingBar extends StatelessWidget {
  const AppPlayingBar({
    super.key,
    required this.title,
    required this.text,
    required this.semanticLabel,
    required this.value,
    required this.isPlaying,
    required this.playLabel,
    required this.playKeys,
    required this.onPlay,
    required this.openLabel,
    required this.onOpen,
    required this.closeLabel,
    required this.closeKeys,
    required this.onClose,
    this.speed,
  });

  /// Who is heard.
  final String title;

  /// What it is, and how far.
  final String text;

  /// Both in words, without the time that runs.
  final String semanticLabel;

  /// How far it is, from 0 to 1, as a ring around the button.
  final double value;
  final bool isPlaying;
  final String playLabel;
  final List<String> playKeys;
  final VoidCallback onPlay;
  final String openLabel;
  final VoidCallback onOpen;
  final String closeLabel;
  final List<String> closeKeys;
  final VoidCallback onClose;
  final ({String text, String label, VoidCallback onPressed})? speed;

  @override
  Widget build(BuildContext context) {
    final theme = AppTheme.of(context);
    final colors = theme.colors;
    const side = AppControlSizes.touch;
    final touch = isTouchPlatform;
    return Semantics(
      container: true,
      explicitChildNodes: true,
      child: AppGlass(
        isSolid: true,
        radius: AppRadii.xxl,
        padding: const EdgeInsets.all(4),
        child: Row(
          children: [
            AppTooltip(
              text: playLabel,
              shortcut: playKeys,
              child: AppPressable(
                onPressed: onPlay,
                label: playLabel,
                builder: (context, state) => Container(
                  width: side,
                  height: side,
                  decoration: BoxDecoration(
                    color: state.hovered ? colors.hover : null,
                    shape: BoxShape.circle,
                  ),
                  child: Stack(
                    alignment: Alignment.center,
                    children: [
                      AppProgressRing(
                        value: value,
                        size: side - 6,
                        color: colors.text,
                      ),
                      AppIcon(
                        isPlaying ? AppIcons.pause : AppIcons.play,
                        size: AppTextSizes.title,
                        color: colors.text,
                      ),
                    ],
                  ),
                ),
              ),
            ),
            const SizedBox(width: 4),
            Expanded(
              child: AppTooltip(
                text: openLabel,
                child: AppPressable(
                  onPressed: onOpen,
                  label: '$semanticLabel. $openLabel',
                  radius: AppRadii.m,
                  shrinks: false,
                  builder: (context, state) => Container(
                    width: double.infinity,
                    constraints: const BoxConstraints(minHeight: side),
                    alignment: AlignmentDirectional.centerStart,
                    padding: const EdgeInsets.symmetric(horizontal: 7),
                    decoration: BoxDecoration(
                      color: state.hovered ? colors.hover : null,
                      borderRadius: theme.radius(AppRadii.m),
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Text(
                          title,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: theme.text(
                            AppTextSizes.small,
                            weight: FontWeight.w600,
                          ),
                        ),
                        Text(
                          text,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: countingStyle(
                            theme.text(
                              AppTextSizes.caption,
                              color: colors.textMuted,
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ),
            if (speed case (:final text, :final label, :final onPressed))
              AppSpeedButton(
                text: text,
                label: label,
                onPressed: onPressed,
                touch: touch,
              ),
            AppIconButton(
              icon: AppIcon(AppIcons.close),
              label: closeLabel,
              shortcut: closeKeys,
              touch: touch,
              onPressed: onClose,
            ),
          ],
        ),
      ),
    );
  }
}
