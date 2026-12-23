// SPDX-License-Identifier: AGPL-3.0-or-later
import 'package:flutter/widgets.dart';

/// The subset of docs/design/tokens.json used here. A test compares both; the
/// real package gets generated code instead.
class Tokens {
  const Tokens._({
    required this.base,
    required this.ink,
    required this.mut,
    required this.them,
    required this.card,
    required this.on,
    required this.glass,
    required this.dialog,
    required this.rim,
    required this.shadow,
    required this.lanes,
    required this.laneTrace,
  });

  final Color base, ink, mut, them, card, on, glass, dialog, rim, shadow;

  /// Services si, wa, te, ma, then the topic colours l1, l2, l3.
  final List<Color> lanes;

  /// Share of the lane colour in a bubble (DESIGN.md, "Lanes").
  final double laneTrace;

  static const light = Tokens._(
    base: Color(0xffffffff),
    ink: Color(0xff1d1d1f),
    mut: Color(0xff65656b),
    them: Color(0xffececee),
    card: Color(0xfff5f5f7),
    on: Color(0xffffffff),
    glass: Color.fromRGBO(255, 255, 255, .5),
    dialog: Color(0xffffffff),
    rim: Color.fromRGBO(255, 255, 255, .9),
    shadow: Color.fromRGBO(0, 0, 0, .11),
    lanes: [
      Color(0xff2f62e6),
      Color(0xff0b8450),
      Color(0xff1673b5),
      Color(0xffd1431f),
      Color(0xff7a4bd1),
      Color(0xff0c7c8a),
      Color(0xff9a6200),
    ],
    laneTrace: .08,
  );

  static const dark = Tokens._(
    base: Color(0xff0c0c0d),
    ink: Color(0xfff5f5f7),
    mut: Color(0xffa1a1a8),
    them: Color(0xff262629),
    card: Color(0xff1b1b1d),
    on: Color(0xffffffff),
    glass: Color.fromRGBO(40, 40, 44, .5),
    dialog: Color(0xff1c1c1e),
    rim: Color.fromRGBO(255, 255, 255, .16),
    shadow: Color.fromRGBO(0, 0, 0, .5),
    lanes: [
      Color(0xff4470f2),
      Color(0xff1a8f58),
      Color(0xff2280bf),
      Color(0xffe2553a),
      Color(0xff8f66e0),
      Color(0xff1f95a3),
      Color(0xffb98524),
    ],
    laneTrace: .10,
  );

  static const fontCaption = 12.0, fontBody = 15.0, fontTitle = 17.0;
  static const radiusXs = 6.0, radiusXl = 22.0, radiusXxl = 28.0;
  static const medium = Duration(milliseconds: 300);
  static const slow = Duration(milliseconds: 450);
  static const grow = Duration(milliseconds: 520);

  Color lane(int color) => color < 0 ? mut : lanes[color % lanes.length];

  /// [color] mixed into the background. Always opaque: rows overlap by a
  /// hair, and a translucent colour would show there as a darker seam.
  Color faded(Color color, double share) => Color.lerp(base, color, share)!;

  @override
  bool operator ==(Object other) => identical(this, other);
  @override
  int get hashCode => identityHashCode(this);
}
