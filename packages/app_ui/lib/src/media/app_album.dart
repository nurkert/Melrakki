// SPDX-License-Identifier: AGPL-3.0-or-later
import 'dart:math' as math;

import 'package:flutter/widgets.dart';

/// Where the pictures of an album lie: in rows of one to three that fill the
/// width, each row as high as its pictures want. The order is that of reading.
@immutable
final class AppAlbumPlaces {
  const AppAlbumPlaces._(this.size, this.places);

  /// [pixels] has the size of every picture, or null where nobody said it.
  factory AppAlbumPlaces.of(List<Size?> pixels, {required double width}) {
    final forms = [
      for (final size in pixels)
        // Nothing extreme: a tile is there to be recognised and pressed.
        size == null || size.isEmpty ? 1.0 : size.aspectRatio.clamp(0.66, 1.6),
    ];
    final places = <Rect>[];
    var top = 0.0;
    var at = 0;
    for (final count in _rows(forms)) {
      final row = forms.sublist(at, at + count);
      at += count;
      final room = width - gap * (count - 1);
      final sum = row.reduce((a, b) => a + b);
      final height = (room / sum).clamp(
        math.min<double>(84, width * 0.5),
        width * 0.72,
      );
      var left = 0.0;
      for (final form in row) {
        final tile = room * form / sum;
        places.add(Rect.fromLTWH(left, top, tile, height));
        left += tile + gap;
      }
      top += height + gap;
    }
    return AppAlbumPlaces._(
      Size(width, math.max(0, top - gap)),
      List.unmodifiable(places),
    );
  }

  /// Between two pictures.
  static const gap = 3.0;

  final Size size;
  final List<Rect> places;

  static List<int> _rows(List<double> forms) => switch (forms.length) {
    1 => const [1],
    // Two wide ones below each other, so that neither gets tiny.
    2 => forms.every((f) => f > 1.3) ? const [1, 1] : const [2],
    3 => forms.first > 1.1 ? const [1, 2] : const [3],
    4 => const [2, 2],
    5 => const [2, 3],
    6 => const [3, 3],
    7 => const [2, 2, 3],
    8 => const [2, 3, 3],
    9 => const [3, 3, 3],
    10 => const [2, 3, 2, 3],
    final more => [
      ..._rows(forms.sublist(0, 10)),
      ..._rows(List.filled(more - 10, 1)),
    ],
  };
}

/// Pictures that were sent together.
class AppAlbum extends StatelessWidget {
  const AppAlbum({super.key, required this.places, required this.children});

  final AppAlbumPlaces places;

  /// One for each place.
  final List<Widget> children;

  @override
  Widget build(BuildContext context) => SizedBox.fromSize(
    size: places.size,
    child: Stack(
      children: [
        for (final (i, child) in children.indexed)
          PositionedDirectional(
            start: places.places[i].left,
            top: places.places[i].top,
            width: places.places[i].width,
            height: places.places[i].height,
            child: child,
          ),
      ],
    ),
  );
}
