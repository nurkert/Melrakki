// SPDX-License-Identifier: AGPL-3.0-or-later
import 'dart:ui' as ui;

import 'package:flutter/rendering.dart';
import 'package:graphics_prototype/src/lanes/lane_geometry.dart';
import 'package:graphics_prototype/src/lanes/lane_row.dart';
import 'package:graphics_prototype/src/tokens.dart';

/// Row borders, in physical pixels, where the trunk does not have its own
/// colour in the two pixels on either side. Nodes are never that close.
Future<({int checked, List<int> seams})> findSeams(
  ui.Image image,
  double ratio,
  Iterable<RenderLaneRow> rows,
) async {
  // Where neither header, pinned symbols nor the fade cover the rows.
  const top = 110.0, bottom = 650.0;
  final borders = [
    for (final row in rows)
      if (row.localToGlobal(Offset.zero).dy case final y
          when y > top && y < bottom)
        (y * ratio).round(),
  ];
  final data = (await image.toByteData())!;
  final x = ((24 + const LaneGeometry.desktop().first) * ratio).round();
  final color = Tokens.light.lane(0).toARGB32();
  final trunk = [color >> 16 & 255, color >> 8 & 255, color & 255];
  // Software rendering is off by one step of 255 where a colour is blended over
  // itself. That is no seam; a real one is off by dozens.
  bool isTrunk(int y) {
    final i = (y * image.width + x) * 4;
    return [for (var c = 0; c < 3; c++) (data.getUint8(i + c) - trunk[c]).abs()]
        .every((difference) => difference <= 2);
  }

  return (
    checked: borders.length,
    seams: [
      for (final border in borders)
        if (![for (var d = -2; d < 2; d++) border + d].every(isTrunk)) border,
    ],
  );
}
