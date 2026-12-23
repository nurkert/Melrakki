// SPDX-License-Identifier: AGPL-3.0-or-later
import 'dart:ui' as ui;

import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:graphics_prototype/src/chat_screen.dart';
import 'package:graphics_prototype/src/glass/glass_surface.dart';
import 'package:graphics_prototype/src/lanes/timeline.dart';
import 'package:graphics_prototype/src/sample.dart';
import 'package:graphics_prototype/src/tokens.dart';

import 'support.dart';

const run = Duration(seconds: int.fromEnvironment('SECONDS', defaultValue: 5));

void main() {
  final binding = initialize();
  final report = binding.reportData = <String, dynamic>{};

  testWidgets('cost of one header and one composer', (tester) async {
    await GlassShader.load();
    final view = tester.view;
    report['surface'] = {
      'width': view.physicalSize.width / view.devicePixelRatio,
      'height': view.physicalSize.height / view.devicePixelRatio,
      'pixelRatio': view.devicePixelRatio,
      'impeller': ui.ImageFilter.isShaderFilterSupported,
    };
    final timeline = Timeline(maxColumns: 4, trunk: SampleChat.trunk.id);
    SampleChat(3000).messages.forEach(timeline.insert);

    Future<void> show(
      GlassLevel? level, {
      bool share = true,
      Tokens tokens = Tokens.light,
    }) async {
      screenKey = GlobalKey();
      await tester.pumpWidget(
        host(
          ChatScreen(
            key: screenKey,
            timeline: timeline,
            tokens: tokens,
            glass: level ?? GlassLevel.solid,
            showGlass: level != null,
            shareBackdrop: share,
            contentBehindComposer: true,
          ),
        ),
      );
      await tester.pump(const Duration(milliseconds: 500));
    }

    final refraction = ui.ImageFilter.isShaderFilterSupported;
    final cases = <(String, GlassLevel?, bool)>[
      ('none', null, false),
      ('solid', GlassLevel.solid, false),
      ('frosted', GlassLevel.frosted, false),
      ('frosted, shared backdrop', GlassLevel.frosted, true),
      if (refraction) ('refraction', GlassLevel.refraction, false),
      if (refraction) ('refraction, shared', GlassLevel.refraction, true),
    ];
    for (final (name, level, share) in cases) {
      for (final tokens in [Tokens.light, Tokens.dark]) {
        await show(level, share: share, tokens: tokens);
        position.jumpTo(position.pixels - 1033);
        await tester.pump();
        final mode = tokens == Tokens.light ? 'light' : 'dark';
        report['glass-${name.replaceAll(RegExp('[ ,]+'), '-')}-$mode.png'] =
            await png(await capture());
      }
    }
    for (var round = 1; round <= 3; round++) {
      for (final (name, level, share) in cases) {
        await show(level, share: share);
        report['$name, round $round'] = await measure(
          run,
          (dt) => position.jumpTo(position.pixels - 1500 * dt),
        );
      }
    }
  });
}
