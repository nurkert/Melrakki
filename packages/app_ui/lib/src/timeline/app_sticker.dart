// SPDX-License-Identifier: AGPL-3.0-or-later
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/widgets.dart';

import '../controls/app_pressable.dart';
import '../icons/app_icon.dart';
import '../icons/icon_data.dart';
import '../icons/icons.g.dart';
import '../media/app_picture.dart';
import '../theme/app_theme.dart';
import '../tokens.g.dart';

/// A sticker: a picture that stands in the conversation without a bubble.
class AppSticker extends StatelessWidget {
  const AppSticker({
    super.key,
    required this.size,
    this.image,
    this.middle,
    this.isResting = false,
    this.corner,
    this.label,
    this.onPressed,
  });

  /// Its place, see [roomFor].
  final Size size;

  /// Null while it is not here. It belongs to whoever gives it.
  final ui.Image? image;

  /// Such as how far it is.
  final Widget? middle;

  /// It can move and does not now.
  final bool isResting;

  /// Where the sign for that sits in the picture, see [cornerOf]. Null while
  /// nobody knows it.
  final Alignment? corner;

  /// What a press does, for a screen reader.
  final String? label;
  final VoidCallback? onPressed;

  /// Neither wider nor higher than this.
  static const longest = 160.0;

  /// The room for one of so many [pixels]. It depends only on what the message
  /// says, so nothing moves when the picture arrives. Null if nobody said it.
  static Size roomFor(Size? pixels, {double widest = longest}) {
    final most = math.min(widest, longest);
    if (pixels == null || pixels.isEmpty) return Size.square(most);
    // Never larger than it is, but with room for a finger.
    final scale = math.min(1.0, most / pixels.longestSide);
    double side(double pixels) => math.min(
      most,
      math.max(AppControlSizes.touch.toDouble(), pixels * scale),
    );
    return Size(side(pixels.width), side(pixels.height));
  }

  /// The place on the outline of what is drawn in [image] that is furthest to
  /// the top and the end. Most stickers have a wide empty edge, where a sign
  /// would stand apart from them.
  static Future<Alignment> cornerOf(
    ui.Image image,
    TextDirection direction,
  ) async {
    const side = 24;
    final isMirrored = direction == TextDirection.rtl;
    final recorder = ui.PictureRecorder();
    final small = Offset.zero & const Size.square(side + 0.0);
    Canvas(recorder).drawImageRect(
      image,
      Offset.zero & Size(image.width.toDouble(), image.height.toDouble()),
      small,
      Paint()..filterQuality = FilterQuality.medium,
    );
    final picture = recorder.endRecording();
    final drawn = await picture.toImage(side, side);
    picture.dispose();
    final data = await drawn.toByteData();
    drawn.dispose();
    int? best;
    var corner = Alignment(isMirrored ? -1 : 1, -1);
    for (var y = 0; y < side; y++) {
      for (var x = 0; x < side; x++) {
        if (data!.getUint8((y * side + x) * 4 + 3) < 128) continue;
        final far = (isMirrored ? side - 1 - x : x) - y;
        if (best != null && far <= best) continue;
        best = far;
        corner = Alignment((2 * x + 1) / side - 1, (2 * y + 1) / side - 1);
      }
    }
    return corner;
  }

  /// Its middle is at [corner] of what is drawn, but it stays inside.
  Offset _signIn(ui.Image image, Alignment corner) {
    final drawn = Alignment.center.inscribe(
      applyBoxFit(
        BoxFit.contain,
        Size(image.width.toDouble(), image.height.toDouble()),
        size,
      ).destination,
      Offset.zero & size,
    );
    final middle = corner.withinRect(drawn);
    double at(double middle, double side) =>
        (middle - _Sign.size / 2).clamp(0, side - _Sign.size);
    return Offset(at(middle.dx, size.width), at(middle.dy, size.height));
  }

  @override
  Widget build(BuildContext context) {
    final sign = switch ((image, corner)) {
      (final image?, final corner?) when isResting => _signIn(image, corner),
      _ => null,
    };
    final picture = SizedBox.fromSize(
      size: size,
      child: Stack(
        fit: StackFit.expand,
        children: [
          AppPicture(image: image, isCut: false, hasGround: false),
          if (middle != null) Center(child: middle),
          if (sign != null)
            Positioned(left: sign.dx, top: sign.dy, child: const _Sign()),
        ],
      ),
    );
    if (onPressed == null) return picture;
    return Semantics(
      container: true,
      button: true,
      label: label,
      onTap: onPressed,
      child: MouseRegion(
        cursor: SystemMouseCursors.click,
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          excludeFromSemantics: true,
          onTap: onPressed,
          child: picture,
        ),
      ),
    );
  }
}

/// Says that a sticker can move. It is seen on every ground: the ring sets it
/// apart from the picture, and the disk from what is behind that.
class _Sign extends StatelessWidget {
  const _Sign();

  static const size = 28.0;

  @override
  Widget build(BuildContext context) {
    final theme = AppTheme.of(context);
    final colors = theme.colors;
    return Container(
      width: size,
      height: size,
      alignment: Alignment.center,
      decoration: BoxDecoration(
        color: colors.text,
        borderRadius: theme.radius(AppRadii.full),
        border: Border.all(color: colors.window, width: 2),
      ),
      child: AppIcon(
        AppIcons.play,
        size: AppTextSizes.body,
        color: colors.window,
      ),
    );
  }
}

/// Stands in the place of a sticker that is not shown: what it is, why, and
/// what can be done. As high as its words need.
class AppStickerNote extends StatelessWidget {
  const AppStickerNote({
    super.key,
    required this.title,
    this.icon,
    this.text,
    this.action,
    this.onPressed,
  });

  /// The label of the message has it as well.
  final String title;
  final AppIconData? icon;

  /// Why it is not shown.
  final String? text;
  final String? action;
  final VoidCallback? onPressed;

  static const width = 260.0;

  @override
  Widget build(BuildContext context) {
    final theme = AppTheme.of(context);
    final colors = theme.colors;
    return Container(
      padding: EdgeInsets.fromLTRB(
        14,
        theme.space(10),
        14,
        action == null ? theme.space(10) : 0,
      ),
      decoration: BoxDecoration(
        border: Border.all(color: colors.separator),
        borderRadius: theme.radius(AppRadii.xl),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          ExcludeSemantics(
            child: Row(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                if (icon != null) ...[
                  AppIcon(icon!, color: colors.textMuted),
                  const SizedBox(width: 8),
                ],
                Flexible(
                  child: Text(
                    title,
                    maxLines: 3,
                    overflow: TextOverflow.ellipsis,
                    style: theme.text(AppTextSizes.body),
                  ),
                ),
              ],
            ),
          ),
          if (text != null)
            Semantics(
              container: true,
              child: Text(
                text!,
                style: theme.text(AppTextSizes.small, color: colors.textMuted),
              ),
            ),
          if (action != null)
            AppPressable(
              onPressed: onPressed,
              label: action,
              minSize: AppControlSizes.touch,
              // A short word begins where the others do.
              builder: (context, state) => ConstrainedBox(
                constraints: const BoxConstraints(
                  minWidth: AppControlSizes.touch,
                ),
                child: Text(
                  action!,
                  style: theme
                      .text(AppTextSizes.small, weight: FontWeight.w600)
                      .copyWith(decoration: TextDecoration.underline),
                ),
              ),
            ),
        ],
      ),
    );
  }
}
