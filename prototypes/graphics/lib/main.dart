// SPDX-License-Identifier: AGPL-3.0-or-later
import 'dart:io';

import 'package:flutter/scheduler.dart';
import 'package:flutter/widgets.dart';

import 'src/chat_screen.dart';
import 'src/glass/glass_surface.dart';
import 'src/lanes/timeline.dart';
import 'src/sample.dart';

/// For tracing the graphics card: GLASS=none|solid|frosted|refraction shows
/// that level and keeps scrolling. See tool/measure_gpu.sh.
final _traced = Platform.environment['GLASS'];

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  await GlassShader.load();
  debugPrint(
    'Glass: ${GlassShader.instance == null ? 'frosted' : 'refraction'}',
  );
  final sample = SampleChat(10000).messages;
  final timeline = Timeline(maxColumns: 4, trunk: SampleChat.trunk.id);
  final start = sample.length - 200;
  sample.skip(start).forEach(timeline.insert);
  var loaded = start;
  final screen = GlobalKey<ChatScreenState>();
  if (_traced != null) _scroll(screen);
  runApp(
    WidgetsApp(
      color: const Color(0xffffffff),
      builder: (context, _) => ChatScreen(
        key: screen,
        glass: GlassLevel.values.asNameMap()[_traced] ?? GlassLevel.refraction,
        showGlass: _traced != 'none',
        contentBehindComposer: _traced != null,
        timeline: timeline,
        loadOlder: () async {
          final from = loaded > 200 ? loaded - 200 : 0;
          final page = sample.sublist(from, loaded);
          loaded = from;
          return page;
        },
      ),
    ),
  );
}

/// Up and down through the loaded rows at 1500 px/s.
void _scroll(GlobalKey<ChatScreenState> screen) {
  Duration? last;
  var direction = -1;
  SchedulerBinding.instance.addPersistentFrameCallback((now) {
    SchedulerBinding.instance.addPostFrameCallback((_) {
      final position =
          screen.currentState?.list.currentState?.controller.position;
      if (position != null && last != null) {
        if (position.extentAfter < 100) direction = -1;
        if (position.extentAfter > 8000) direction = 1;
        final seconds = (now - last!).inMicroseconds / 1e6;
        position.jumpTo(position.pixels + direction * 1500 * seconds);
      }
      last = now;
      SchedulerBinding.instance.scheduleFrame();
    });
  });
}
