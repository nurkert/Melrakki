// SPDX-License-Identifier: AGPL-3.0-or-later
import 'package:flutter/widgets.dart';

import '../tokens.g.dart';

/// What a person sets under "Appearance". Factors apply on top of all tokens.
@immutable
final class AppearanceSettings {
  const AppearanceSettings({
    this.brightness,
    this.textScale = 1,
    this.radiusScale = 1,
    this.density = 1,
    this.reduceMotion = false,
    this.reduceTransparency = false,
  }) : assert(textScale > 0 && radiusScale >= 0 && density > 0);

  /// Null follows the system.
  final Brightness? brightness;
  final double textScale;
  final double radiusScale;

  /// Row spacing: below 1 is tighter.
  final double density;
  final bool reduceMotion;
  final bool reduceTransparency;

  @override
  bool operator ==(Object other) =>
      other is AppearanceSettings &&
      brightness == other.brightness &&
      textScale == other.textScale &&
      radiusScale == other.radiusScale &&
      density == other.density &&
      reduceMotion == other.reduceMotion &&
      reduceTransparency == other.reduceTransparency;

  @override
  int get hashCode => Object.hash(
    brightness,
    textScale,
    radiusScale,
    density,
    reduceMotion,
    reduceTransparency,
  );
}

/// The design values for this place in the tree: tokens combined with the
/// person's settings and those of the system. Components read nothing else.
@immutable
final class AppThemeData {
  const AppThemeData({
    this.brightness = Brightness.light,
    this.radiusScale = 1,
    this.density = 1,
    this.reduceMotion = false,
    this.reduceTransparency = false,
  });

  final Brightness brightness;
  final double radiusScale;
  final double density;
  final bool reduceMotion;
  final bool reduceTransparency;

  bool get isDark => brightness == Brightness.dark;

  AppColors get colors => isDark ? AppColors.dark : AppColors.light;

  /// One of [AppRadii]. A full radius stays full at every setting.
  BorderRadius radius(double token) => BorderRadius.circular(
    token == AppRadii.full ? token : token * radiusScale,
  );

  /// One of the shadows in [AppColors], without its inset layers.
  List<BoxShadow> shadow(List<TokenShadow> token) => [
    for (final s in token)
      if (!s.inset)
        BoxShadow(
          color: s.color,
          offset: Offset(s.x, s.y),
          blurRadius: s.blur,
          spreadRadius: s.spread,
        ),
  ];

  double space(double value) => value * density;

  /// One of [AppDurations], or nothing with reduced motion.
  Duration duration(Duration token) => reduceMotion ? Duration.zero : token;

  /// A text style from [AppTextSizes]. The text scale comes from [MediaQuery],
  /// so the system's setting always counts too.
  TextStyle text(double size, {FontWeight? weight, Color? color}) => TextStyle(
    fontSize: size,
    fontWeight: weight ?? FontWeight.w400,
    color: color ?? colors.text,
    // Large text needs tighter lines and letters than small text.
    height: size >= AppTextSizes.heading ? 1.2 : 1.4,
    letterSpacing: size >= AppTextSizes.large ? size * -0.02 : 0,
    decoration: TextDecoration.none,
  );

  @override
  bool operator ==(Object other) =>
      other is AppThemeData &&
      brightness == other.brightness &&
      radiusScale == other.radiusScale &&
      density == other.density &&
      reduceMotion == other.reduceMotion &&
      reduceTransparency == other.reduceTransparency;

  @override
  int get hashCode => Object.hash(
    brightness,
    radiusScale,
    density,
    reduceMotion,
    reduceTransparency,
  );
}

/// Provides [AppThemeData] to everything below.
class AppTheme extends StatelessWidget {
  const AppTheme({
    super.key,
    this.settings = const AppearanceSettings(),
    required this.child,
  });

  final AppearanceSettings settings;
  final Widget child;

  static AppThemeData of(BuildContext context) {
    final scope = context.dependOnInheritedWidgetOfExactType<_ThemeScope>();
    assert(scope != null, 'AppTheme is missing above this widget');
    return scope!.data;
  }

  @override
  Widget build(BuildContext context) {
    final media = MediaQuery.of(context);
    final data = AppThemeData(
      brightness: settings.brightness ?? media.platformBrightness,
      radiusScale: settings.radiusScale,
      density: settings.density,
      // Either side can ask for less; neither can overrule the other.
      reduceMotion: settings.reduceMotion || media.disableAnimations,
      reduceTransparency: settings.reduceTransparency || media.highContrast,
    );
    return MediaQuery(
      data: media.copyWith(
        textScaler: _CombinedScaler(media.textScaler, settings.textScale),
      ),
      child: _ThemeScope(
        data: data,
        child: DefaultTextStyle.merge(
          style: data.text(AppTextSizes.body),
          child: child,
        ),
      ),
    );
  }
}

class _ThemeScope extends InheritedWidget {
  const _ThemeScope({required this.data, required super.child});

  final AppThemeData data;

  @override
  bool updateShouldNotify(_ThemeScope old) => data != old.data;
}

/// The system's text scale, which may not be linear, times our own factor.
final class _CombinedScaler extends TextScaler {
  const _CombinedScaler(this.system, this.factor);

  final TextScaler system;
  final double factor;

  @override
  double scale(double fontSize) => system.scale(fontSize) * factor;

  @override
  double get textScaleFactor => scale(14) / 14;

  @override
  bool operator ==(Object other) =>
      other is _CombinedScaler &&
      system == other.system &&
      factor == other.factor;

  @override
  int get hashCode => Object.hash(system, factor);
}
