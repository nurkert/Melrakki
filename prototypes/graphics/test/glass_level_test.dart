// SPDX-License-Identifier: AGPL-3.0-or-later
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:graphics_prototype/src/glass/glass_surface.dart';

void main() {
  tearDown(() => debugDefaultTargetPlatformOverride = null);

  test('refraction is used only where its shader was checked', () async {
    GlassShader.instance = GlassShader.forTest(
      await ui.FragmentProgram.fromAsset('shaders/glass.frag'),
    );
    addTearDown(() => GlassShader.instance = null);
    for (final platform in TargetPlatform.values) {
      debugDefaultTargetPlatformOverride = platform;
      final metal =
          platform == TargetPlatform.macOS || platform == TargetPlatform.iOS;
      expect(
        resolveGlass(GlassLevel.refraction, highContrast: false),
        metal ? GlassLevel.refraction : GlassLevel.frosted,
        reason: platform.name,
      );
      expect(
        resolveGlass(GlassLevel.refraction, highContrast: true),
        GlassLevel.solid,
      );
    }
    debugDefaultTargetPlatformOverride = null;
  });
}
