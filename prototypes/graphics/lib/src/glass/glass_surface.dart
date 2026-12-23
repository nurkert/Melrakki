// SPDX-License-Identifier: AGPL-3.0-or-later
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/widgets.dart';

import '../tokens.dart';

enum GlassLevel { refraction, frosted, solid }

/// Loaded once at start. Without it, or without Impeller, glass is frosted.
///
/// The shader is checked with Metal only. Its OpenGL branch draws the wrong part
/// of the screen on Linux, so other systems stay frosted until they are checked.
class GlassShader {
  GlassShader._(this.program);
  @visibleForTesting
  GlassShader.forTest(this.program);
  final ui.FragmentProgram program;

  static GlassShader? instance;

  static bool get isChecked =>
      defaultTargetPlatform == TargetPlatform.macOS ||
      defaultTargetPlatform == TargetPlatform.iOS;

  static Future<void> load() async {
    if (!ui.ImageFilter.isShaderFilterSupported) return;
    try {
      instance = GlassShader._(
        await ui.FragmentProgram.fromAsset('shaders/glass.frag'),
      );
    } on Exception catch (error) {
      debugPrint('Glass shader not available, using frosted glass: $error');
    }
  }
}

/// The best level this system can draw and the user wants.
GlassLevel resolveGlass(GlassLevel wanted, {required bool highContrast}) {
  if (highContrast) return GlassLevel.solid;
  if (wanted == GlassLevel.refraction &&
      (GlassShader.instance == null || !GlassShader.isChecked)) {
    return GlassLevel.frosted;
  }
  return wanted;
}

/// Surface of a floating control. Callers never see which level is drawn.
class GlassSurface extends StatelessWidget {
  const GlassSurface({
    super.key,
    required this.tokens,
    required this.child,
    this.level = GlassLevel.refraction,
    this.radius = Tokens.radiusXxl,
    this.backdrop,
  });

  final Tokens tokens;
  final GlassLevel level;
  final double radius;
  final Widget child;

  /// Surfaces with the same key that do not overlap share one backdrop.
  final BackdropKey? backdrop;

  @override
  Widget build(BuildContext context) => DecoratedBox(
    decoration: _ShadowOutside(tokens.shadow, radius),
    child: _Glass(
      tokens: tokens,
      level: resolveGlass(
        level,
        highContrast: MediaQuery.highContrastOf(context),
      ),
      radius: radius,
      pixelRatio: MediaQuery.devicePixelRatioOf(context),
      backdrop: backdrop,
      child: child,
    ),
  );
}

/// A shadow that is not painted below the surface, where glass would show it.
class _ShadowOutside extends Decoration {
  const _ShadowOutside(this.color, this.radius);
  final Color color;
  final double radius;

  @override
  BoxPainter createBoxPainter([VoidCallback? onChanged]) =>
      _ShadowPainter(color, radius);

  @override
  bool operator ==(Object other) =>
      other is _ShadowOutside && other.color == color && other.radius == radius;
  @override
  int get hashCode => Object.hash(color, radius);
}

class _ShadowPainter extends BoxPainter {
  _ShadowPainter(this.color, this.radius);
  final Color color;
  final double radius;

  @override
  void paint(Canvas canvas, Offset offset, ImageConfiguration configuration) {
    final rect = offset & configuration.size!;
    final shape = RRect.fromRectAndRadius(rect, Radius.circular(radius));
    canvas.save();
    canvas.clipPath(
      Path()
        ..fillType = PathFillType.evenOdd
        ..addRect(rect.inflate(60))
        ..addRRect(shape),
    );
    canvas.drawRRect(
      shape.shift(const Offset(0, 6)),
      Paint()
        ..color = color
        ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 12),
    );
    canvas.restore();
  }
}

class _Glass extends SingleChildRenderObjectWidget {
  const _Glass({
    required this.tokens,
    required this.level,
    required this.radius,
    required this.pixelRatio,
    required this.backdrop,
    required super.child,
  });

  final Tokens tokens;
  final GlassLevel level;
  final double radius, pixelRatio;
  final BackdropKey? backdrop;

  @override
  RenderObject createRenderObject(BuildContext context) => _RenderGlass(this);

  @override
  void updateRenderObject(BuildContext context, _RenderGlass renderObject) =>
      renderObject.config = this;
}

class _RenderGlass extends RenderProxyBox {
  _RenderGlass(this._config);

  // Optics of the draft, in logical pixels.
  static const _band = 16.0, _strength = 22.0, _softness = 5.0;
  static const _frost = 26.0, _frostTint = .72;

  _Glass _config;
  set config(_Glass value) {
    _config = value;
    markNeedsPaint();
  }

  ui.FragmentShader? _shader;
  final LayerHandle<ClipRRectLayer> _clip = LayerHandle();
  final LayerHandle<BackdropFilterLayer> _filter = LayerHandle();

  @override
  bool get alwaysNeedsCompositing => _config.level != GlassLevel.solid;

  @override
  void paint(PaintingContext context, Offset offset) {
    final tokens = _config.tokens;
    final shape = RRect.fromRectAndRadius(
      offset & size,
      Radius.circular(_config.radius),
    );
    final (filter, tint) = switch (_config.level) {
      GlassLevel.refraction => (_refraction(tokens.glass), null),
      GlassLevel.frosted => (
        ui.ImageFilter.blur(
          sigmaX: _frost,
          sigmaY: _frost,
          tileMode: TileMode.mirror,
        ),
        tokens.dialog.withValues(alpha: _frostTint),
      ),
      GlassLevel.solid => (null, tokens.dialog),
    };
    if (filter == null) {
      _paintSurface(context, offset, shape, tint);
      return;
    }
    _clip.layer = context.pushClipRRect(
      true,
      Offset.zero,
      shape.outerRect,
      shape,
      (context, _) {
        final layer = (_filter.layer ??= BackdropFilterLayer())
          ..filter = filter
          ..backdropKey = _config.backdrop;
        context.pushLayer(
          layer,
          (context, _) => _paintSurface(context, offset, shape, tint),
          Offset.zero,
        );
      },
      oldLayer: _clip.layer,
    );
  }

  void _paintSurface(
    PaintingContext context,
    Offset offset,
    RRect shape,
    Color? tint,
  ) {
    if (tint != null) context.canvas.drawRRect(shape, Paint()..color = tint);
    context.canvas.drawRRect(
      shape.deflate(.25),
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = .5
        ..color = _config.tokens.rim,
    );
    super.paint(context, offset);
  }

  /// The shader works in window pixels, so it needs to know where this surface
  /// is.
  ui.ImageFilter _refraction(Color tint) {
    final scale = _config.pixelRatio;
    final rect = localToGlobal(Offset.zero) & size;
    final shader = _shader ??= GlassShader.instance!.program.fragmentShader();
    var i = 2; // The engine sets the first two: the texture size.
    for (final value in [
      rect.left * scale,
      rect.top * scale,
      rect.width * scale,
      rect.height * scale,
      _config.radius.clamp(0, size.shortestSide / 2) * scale,
      _band.clamp(0, size.height * .36) * scale,
      _strength * scale,
      _softness * scale,
      tint.r,
      tint.g,
      tint.b,
      tint.a,
    ]) {
      shader.setFloat(i++, value);
    }
    return ui.ImageFilter.shader(shader);
  }

  @override
  void dispose() {
    _clip.layer = null;
    _filter.layer = null;
    _shader?.dispose();
    super.dispose();
  }
}
