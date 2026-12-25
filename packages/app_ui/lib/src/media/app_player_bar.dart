// SPDX-License-Identifier: AGPL-3.0-or-later
import 'package:flutter/widgets.dart';

import '../controls/app_button.dart';
import '../controls/app_slider.dart';
import '../icons/app_icon.dart';
import '../icons/icons.g.dart';
import '../input/app_text_input.dart' show isTouchPlatform;
import '../layers/app_glass.dart';
import '../theme/app_theme.dart';
import '../timeline/app_voice_message.dart';
import '../tokens.g.dart';

/// Below a film in an [AppViewer]: play and pause, a line to move through it,
/// its times, and its sound.
class AppPlayerBar extends StatelessWidget {
  const AppPlayerBar({
    super.key,
    required this.value,
    required this.time,
    required this.length,
    required this.texts,
    required this.isPlaying,
    required this.playLabel,
    required this.onPlay,
    required this.onSeek,
    required this.onStep,
    required this.isMuted,
    required this.soundLabel,
    required this.onSound,
  });

  /// From 0 to 1.
  final double value;
  final String time;
  final String length;
  final AppPlaceTexts texts;
  final bool isPlaying;
  final String playLabel;
  final VoidCallback onPlay;
  final ValueChanged<double>? onSeek;
  final ValueChanged<int> onStep;
  final bool isMuted;

  /// What a press on it does.
  final String soundLabel;
  final VoidCallback onSound;

  @override
  Widget build(BuildContext context) {
    final touch = isTouchPlatform;
    final style = countingStyle(AppTheme.of(context).text(AppTextSizes.small));
    return ConstrainedBox(
      constraints: const BoxConstraints(maxWidth: 640),
      child: AppGlass(
        isSolid: true,
        padding: const EdgeInsets.all(4),
        child: Row(
          children: [
            AppIconButton(
              icon: AppIcon(isPlaying ? AppIcons.pause : AppIcons.play),
              label: playLabel,
              touch: touch,
              onPressed: onPlay,
            ),
            const SizedBox(width: 6),
            ExcludeSemantics(child: Text(time, style: style)),
            const SizedBox(width: 10),
            Expanded(
              child: AppSlider(
                value: value,
                texts: texts,
                onChanged: onSeek,
                onStep: onStep,
                takesFocus: true,
                touch: touch,
              ),
            ),
            const SizedBox(width: 10),
            ExcludeSemantics(child: Text(length, style: style)),
            const SizedBox(width: 6),
            AppIconButton(
              icon: AppIcon(isMuted ? AppIcons.soundOff : AppIcons.sound),
              label: soundLabel,
              touch: touch,
              onPressed: onSound,
            ),
          ],
        ),
      ),
    );
  }
}
