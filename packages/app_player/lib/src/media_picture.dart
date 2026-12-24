// SPDX-License-Identifier: AGPL-3.0-or-later
import 'package:flutter/widgets.dart';

import 'media_player.dart';

/// The moving picture of a [player], the right way round and as large as fits.
/// Shows nothing before there is one. The player goes on without it.
class MediaPicture extends StatelessWidget {
  const MediaPicture(this.player, {super.key});

  final MediaPlayer player;

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: player,
    builder: (context, _) {
      final texture = player.textureId;
      if (texture == null || !player.hasPicture || player.size.isEmpty) {
        return const SizedBox.shrink();
      }
      return AspectRatio(
        aspectRatio: player.size.aspectRatio,
        child: RotatedBox(
          quarterTurns: player.quarterTurns,
          child: Texture(textureId: texture),
        ),
      );
    },
  );
}
