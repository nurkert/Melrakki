// SPDX-License-Identifier: AGPL-3.0-or-later
import 'dart:convert';
import 'dart:developer' show Timeline;
import 'dart:math';
import 'dart:ui' as ui;
import 'dart:ui' show FramePhase;

import 'package:flutter/rendering.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:graphics_prototype/src/chat_screen.dart';
import 'package:graphics_prototype/src/lanes/graph_cost.dart';
import 'package:integration_test/integration_test.dart';

const budget = 1000 / 120;
final sceneKey = GlobalKey();
GlobalKey<ChatScreenState> screenKey = GlobalKey();

IntegrationTestWidgetsFlutterBinding initialize() =>
    IntegrationTestWidgetsFlutterBinding.ensureInitialized()
      ..framePolicy = LiveTestWidgetsFlutterBindingFramePolicy.fullyLive;

Widget host(Widget child) => Directionality(
  textDirection: TextDirection.ltr,
  child: MediaQuery.fromView(
    view: WidgetsBinding.instance.platformDispatcher.views.first,
    child: RepaintBoundary(key: sceneKey, child: child),
  ),
);

ScrollPosition get position =>
    screenKey.currentState!.list.currentState!.controller.position;

Future<ui.Image> capture() {
  final scene =
      sceneKey.currentContext!.findRenderObject()! as RenderRepaintBoundary;
  return scene.toImage(
    pixelRatio:
        WidgetsBinding.instance.platformDispatcher.views.first.devicePixelRatio,
  );
}

Future<String> png(ui.Image image) async => base64Encode(
  (await image.toByteData(format: ui.ImageByteFormat.png))!.buffer
      .asUint8List(),
);

/// Calls [step] at the start of every frame with the seconds since the last
/// one, and [settled] after it, for [duration]. Returns what the frames cost.
Future<Map<String, Object>> measure(
  Duration duration,
  void Function(double seconds) step, {
  VoidCallback? settled,
}) async {
  final timings = <FrameTiming>[];
  final graph = <double>[];
  var from = 0, to = 1 << 62;
  // Frames report in batches, also those before and after the run.
  void collect(List<FrameTiming> batch) => timings.addAll(batch);
  // Let earlier frames report before counting starts.
  await Future<void>.delayed(const Duration(milliseconds: 1200));
  SchedulerBinding.instance.addTimingsCallback(collect);
  from = Timeline.now;
  GraphCost.enabled = true;
  GraphCost.take();
  Duration? first, last;
  bool running() => first == null || last == null || last! - first! < duration;
  while (running()) {
    SchedulerBinding.instance.scheduleFrameCallback((now) {
      first ??= now;
      if (last != null) step((now - last!).inMicroseconds / 1e6);
      last = now;
    });
    await SchedulerBinding.instance.endOfFrame;
    settled?.call();
    graph.add(GraphCost.take() / 1000);
  }
  to = Timeline.now;
  GraphCost.enabled = false;
  await Future<void>.delayed(const Duration(milliseconds: 1200));
  SchedulerBinding.instance.removeTimingsCallback(collect);
  timings.retainWhere((t) {
    final start = t.timestampInMicroseconds(FramePhase.buildStart);
    return start >= from && start < to;
  });
  return summary(timings, graph);
}

double _ms(Duration d) => d.inMicroseconds / 1000;

Map<String, Object> summary(List<FrameTiming> timings, List<double> graph) {
  final build = [for (final t in timings) _ms(t.buildDuration)];
  final raster = [for (final t in timings) _ms(t.rasterDuration)];
  final starts = [
    for (final t in timings) t.timestampInMicroseconds(FramePhase.vsyncStart),
  ]..sort();
  final intervals = [
    for (var i = 1; i < starts.length; i++) (starts[i] - starts[i - 1]) / 1000,
  ];
  int over(bool Function(int) test) =>
      Iterable<int>.generate(timings.length).where(test).length;
  final late = over((i) => build[i] > budget || raster[i] > budget);
  return {
    'frames': timings.length,
    'withinBudgetPercent': _round(100 - 100 * late / timings.length),
    'buildOverBudget': over((i) => build[i] > budget),
    'rasterOverBudget': over((i) => raster[i] > budget),
    'missedVsyncs': [
      for (final i in intervals) max(0, (i / budget).round() - 1),
    ].fold<int>(0, (a, b) => a + b),
    'buildMs': percentiles(build),
    'rasterMs': percentiles(raster),
    'vsyncIntervalMs': percentiles(intervals),
    'graphUiMs': percentiles(graph),
  };
}

double _round(double v) => (v * 1000).round() / 1000;

Map<String, double> percentiles(List<double> values) {
  if (values.isEmpty) return {};
  final sorted = [...values]..sort();
  double at(double q) => _round(sorted[((sorted.length - 1) * q).round()]);
  return {
    'mean': _round(sorted.reduce((a, b) => a + b) / sorted.length),
    'p50': at(.5),
    'p90': at(.9),
    'p99': at(.99),
    'max': at(1),
  };
}
