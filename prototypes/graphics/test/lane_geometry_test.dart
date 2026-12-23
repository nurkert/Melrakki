// SPDX-License-Identifier: AGPL-3.0-or-later
import 'dart:ui';

import 'package:flutter_test/flutter_test.dart';
import 'package:graphics_prototype/src/lanes/lane_geometry.dart';

List<Tangent> sample(Path path) {
  final metric = path.computeMetrics().single;
  return [
    for (var d = 0.0; d <= metric.length; d += .25)
      metric.getTangentForOffset(d)!,
  ];
}

void main() {
  for (final (name, g) in [
    ('desktop', const LaneGeometry.desktop()),
    ('phone', const LaneGeometry.phone()),
  ]) {
    test('$name: bends are quarter circles joined by straight lines', () {
      for (final (from, to) in [(0, 1), (0, 3), (2, 0)]) {
        final (a, b) = (g.x(from), g.x(to));
        final r = g.rowCorner;
        final path = sample(g.bend(a, 0, b, g.bendHeight));
        // Never turns back up, and ends where the row expects it.
        expect(path.every((t) => t.vector.dy > -.001), isTrue);
        expect(path.last.position.dy, closeTo(2 * r, .3));
        expect(path.first.vector.dy, closeTo(1, .02));
        expect(path.last.vector.dy, closeTo(1, .02));
        final side = b > a ? 1 : -1;
        final centers = [Offset(a + side * r, 0), Offset(b - side * r, 2 * r)];
        for (final t in path) {
          final straight = t.vector.dx.abs() < .001 || t.vector.dy.abs() < .001;
          final round = centers.any(
            (c) => ((t.position - c).distance - r).abs() < .02,
          );
          expect(straight || round, isTrue, reason: '$from-$to ${t.position}');
        }
      }
      expect(g.bendHeight, lessThanOrEqualTo(40));
    });

    test('$name: lane ends do not cross on their way to the tabs', () {
      for (final tabs in [
        [17.0, 60.0, 100.0, 140.0],
        [17.0, 130.0, 240.0, 350.0],
        [17.0, 30.0, 50.0, 70.0],
        [10.0, 20.0, 60.0, 200.0],
      ]) {
        final columns = [for (var i = 0; i < 4; i++) g.x(i)];
        final levels = g.levels(columns, tabs, 100);
        final paths = [
          for (var i = 0; i < 4; i++)
            sample(g.bend(columns[i], 0, tabs[i], 102, level: levels[i])),
        ];
        // At equal height the order of the lanes never changes.
        for (var i = 0; i < 3; i++) {
          for (final p in paths[i]) {
            for (final q in paths[i + 1]) {
              if ((p.position.dy - q.position.dy).abs() < .1) {
                expect(p.position.dx, lessThan(q.position.dx));
              }
            }
          }
        }
      }
    });
  }
}
