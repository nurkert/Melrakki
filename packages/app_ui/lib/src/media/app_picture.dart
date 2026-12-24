// SPDX-License-Identifier: AGPL-3.0-or-later
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/widgets.dart';

import '../controls/app_pressable.dart';
import '../controls/app_spinner.dart';
import '../icons/app_icon.dart';
import '../icons/icon_data.dart';
import '../icons/icons.g.dart';
import '../theme/app_theme.dart';
import '../tokens.g.dart';

/// The room of a picture in a conversation. It depends only on what the message
/// says about the picture, so nothing moves when the picture arrives.
abstract final class AppPictureRoom {
  /// Neither wider nor higher than this.
  static const longest = 380.0;

  /// Room for a finger and for what is said about loading.
  static const _narrowest = 132.0;
  static const _lowest = 96.0;

  /// A caption below needs a line that can be read.
  static const _narrowestWithText = 240.0;

  /// [pixels] is null if nobody said it. At most [widest] wide.
  static Size of(Size? pixels, {required double widest, bool hasText = false}) {
    final most = math.min(widest, longest);
    final narrowest = math.min(most, hasText ? _narrowestWithText : _narrowest);
    if (pixels == null || pixels.isEmpty) {
      return Size(math.min(most, 280), math.min(most, 280) * 0.75);
    }
    // Never larger than it is.
    final scale = math.min(
      1.0,
      math.min(most / pixels.width, longest / pixels.height),
    );
    return Size(
      (pixels.width * scale).clamp(narrowest, most),
      (pixels.height * scale).clamp(_lowest, longest),
    );
  }

  /// Whether a picture of this form is cut so that one can see something of
  /// it: a long picture of a screen, or a wide one of a landscape.
  static bool isCut(Size? pixels, Size room) {
    if (pixels == null || pixels.isEmpty) return false;
    final form = pixels.aspectRatio / room.aspectRatio;
    // A small one has a frame instead.
    final isSmall = pixels.width < room.width && pixels.height < room.height;
    return !isSmall && (form < 0.8 || form > 1.25);
  }
}

/// A picture as far as it is here: nothing, a few [colours], or the [image]
/// itself, which fades in softly. One that is there from the first frame does
/// not fade.
///
/// The images belong to whoever gives them.
class AppPicture extends StatefulWidget {
  const AppPicture({
    super.key,
    this.image,
    this.colours,
    this.isCut = true,
    this.alignment = Alignment.center,
    this.hasGround = true,
  });

  final ui.Image? image;
  final ui.Image? colours;

  /// Fills its room and loses what does not fit. Otherwise all of it shows.
  final bool isCut;
  final Alignment alignment;

  /// Whether an empty field is behind it, which also shows through a picture
  /// with holes.
  final bool hasGround;

  @override
  State<AppPicture> createState() => _AppPictureState();
}

class _AppPictureState extends State<AppPicture> {
  late bool _wasThere = widget.image != null;

  /// The picture is there completely, and may have holes.
  late bool _isDone = _wasThere;

  @override
  void didUpdateWidget(AppPicture old) {
    super.didUpdateWidget(old);
    if (widget.image == null) _wasThere = _isDone = false;
  }

  @override
  Widget build(BuildContext context) {
    final theme = AppTheme.of(context);
    final AppPicture(:image, :colours, :isCut, :alignment) = widget;
    // Without motion it is simply there: a fade in every bubble is a lot.
    final fade = _wasThere ? Duration.zero : theme.duration(AppDurations.base);
    final isAtOnce = fade == Duration.zero;
    return ColoredBox(
      color: widget.hasGround ? theme.colors.fill : const Color(0x00000000),
      child: Stack(
        fit: StackFit.expand,
        children: [
          if (colours != null && !_isDone && (image == null || !isAtOnce))
            RawImage(
              image: colours,
              fit: BoxFit.fill,
              filterQuality: FilterQuality.medium,
            ),
          AnimatedOpacity(
            opacity: image == null ? 0 : 1,
            duration: fade,
            curve: Curves.easeOut,
            // Without a duration it would end while this is being built.
            onEnd: isAtOnce
                ? null
                : () {
                    if (widget.image != null) setState(() => _isDone = true);
                  },
            child: image == null
                ? null
                : RawImage(
                    image: image,
                    // Not made larger than it is.
                    fit: isCut ? BoxFit.cover : BoxFit.contain,
                    alignment: alignment,
                    filterQuality: FilterQuality.medium,
                  ),
          ),
        ],
      ),
    );
  }
}

/// A thin line inside the edge, so that a white picture ends somewhere.
class AppPictureEdge extends StatelessWidget {
  const AppPictureEdge({super.key, this.radius, required this.child});

  final BorderRadiusGeometry? radius;
  final Widget child;

  @override
  Widget build(BuildContext context) => DecoratedBox(
    position: DecorationPosition.foreground,
    decoration: BoxDecoration(
      border: Border.all(color: AppTheme.of(context).colors.separator),
      borderRadius: radius,
    ),
    child: child,
  );
}

/// Something said about a picture in its corner: how long it is, or that it
/// came without encryption.
class AppPictureTag extends StatelessWidget {
  const AppPictureTag({super.key, this.icon, this.text});

  final AppIconData? icon;

  /// Null shows only the symbol, where there is no room for words.
  final String? text;

  @override
  Widget build(BuildContext context) {
    final theme = AppTheme.of(context);
    final colors = theme.colors;
    return DecoratedBox(
      decoration: BoxDecoration(
        color: colors.mediaOverlay,
        borderRadius: theme.radius(AppRadii.full),
      ),
      child: Padding(
        padding: EdgeInsets.symmetric(
          horizontal: text == null ? 5 : 8,
          vertical: text == null ? 5 : 3,
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (icon != null)
              AppIcon(icon!, size: AppTextSizes.body, color: colors.onColor),
            if (icon != null && text != null) const SizedBox(width: 4),
            if (text != null)
              Flexible(
                child: Text(
                  text!,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: theme.text(
                    AppTextSizes.caption,
                    weight: FontWeight.w600,
                    color: colors.onColor,
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }
}

/// How far something has come, as a ring. Without [value] nobody knows how much
/// there is, and it turns.
class AppProgressRing extends StatelessWidget {
  const AppProgressRing({
    super.key,
    required this.value,
    this.size = AppControlSizes.touch,
    this.color,
  });

  final double? value;
  final double size;
  final Color? color;

  @override
  Widget build(BuildContext context) {
    final theme = AppTheme.of(context);
    final color = this.color ?? theme.colors.text;
    final value = this.value;
    if (value == null) return AppSpinner(size: size, color: color);
    return ExcludeSemantics(
      child: TweenAnimationBuilder(
        tween: Tween<double>(end: value.clamp(0.0, 1.0)),
        duration: theme.duration(AppDurations.fast),
        builder: (context, shown, _) =>
            CustomPaint(size: Size.square(size), painter: _Ring(shown, color)),
      ),
    );
  }
}

class _Ring extends CustomPainter {
  const _Ring(this.value, this.color);

  final double value;
  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    const width = 2.5;
    final place = (Offset.zero & size).deflate(width);
    final paint = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = width
      ..strokeCap = StrokeCap.round;
    canvas
      ..drawOval(place, paint..color = color.withValues(alpha: color.a * 0.28))
      ..drawArc(
        place,
        -math.pi / 2,
        // Something of it always shows, or it would look as if nothing began.
        math.max(0.04, value) * 2 * math.pi,
        false,
        paint..color = color,
      );
  }

  @override
  bool shouldRepaint(_Ring old) => value != old.value || color != old.color;
}

/// The round control in the middle of a picture: load it, stop that, try again.
/// The ring around it shows how far it is.
class AppPictureButton extends StatelessWidget {
  const AppPictureButton({
    super.key,
    required this.icon,
    required this.label,
    required this.onPressed,
    this.text,
    this.isRunning = false,
    this.progress,
  });

  final AppIconData icon;

  /// Read aloud.
  final String label;

  /// Beside the symbol, such as the size of what would be loaded.
  final String? text;
  final VoidCallback? onPressed;

  /// Whether the ring shows, with [progress] from 0 to 1 if it is known.
  final bool isRunning;
  final double? progress;

  @override
  Widget build(BuildContext context) {
    final theme = AppTheme.of(context);
    final colors = theme.colors;
    const size = AppControlSizes.touch;
    return AppPressable(
      onPressed: onPressed,
      label: label,
      builder: (context, state) => Container(
        height: size,
        constraints: const BoxConstraints(minWidth: size),
        decoration: BoxDecoration(
          color: colors.mediaOverlay,
          borderRadius: theme.radius(AppRadii.full),
        ),
        child: Stack(
          alignment: Alignment.center,
          children: [
            if (isRunning)
              Padding(
                padding: const EdgeInsets.all(3),
                child: AppProgressRing(
                  value: progress,
                  size: size - 6,
                  color: colors.onColor,
                ),
              ),
            Padding(
              padding: EdgeInsets.symmetric(horizontal: text == null ? 0 : 14),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  AppIcon(
                    icon,
                    size: isRunning ? AppTextSizes.title : AppTextSizes.heading,
                    color: colors.onColor,
                  ),
                  if (text != null) ...[
                    const SizedBox(width: 7),
                    Flexible(
                      child: Text(
                        text!,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: theme.text(
                          AppTextSizes.small,
                          weight: FontWeight.w600,
                          color: colors.onColor,
                        ),
                      ),
                    ),
                  ],
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// Said in the place of a picture that cannot be shown, with a way on.
class AppPictureProblem extends StatelessWidget {
  const AppPictureProblem({
    super.key,
    this.icon,
    required this.text,
    this.action,
    this.onPressed,
    this.color,
  });

  /// Null is the sign for a warning.
  final AppIconData? icon;

  final String text;
  final String? action;
  final VoidCallback? onPressed;

  /// Of the text, where the ground is not the usual one.
  final Color? color;

  @override
  Widget build(BuildContext context) {
    final theme = AppTheme.of(context);
    final color = this.color ?? theme.colors.text;
    return Center(
      heightFactor: 1,
      // On a small picture with large text it can be moved.
      child: SingleChildScrollView(
        padding: const EdgeInsets.all(10),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            AppIcon(icon ?? AppIcons.warning, color: color),
            const SizedBox(height: 4),
            Text(
              text,
              textAlign: TextAlign.center,
              style: theme.text(AppTextSizes.small, color: color),
            ),
            if (action != null)
              AppPressable(
                onPressed: onPressed,
                minSize: AppControlSizes.touch,
                builder: (context, state) => Text(
                  action!,
                  style: theme
                      .text(
                        AppTextSizes.small,
                        weight: FontWeight.w600,
                        color: color,
                      )
                      .copyWith(
                        decoration: TextDecoration.underline,
                        decorationColor: color,
                      ),
                ),
              ),
          ],
        ),
      ),
    );
  }
}
