// SPDX-License-Identifier: AGPL-3.0-or-later
import 'package:flutter/widgets.dart';

/// The places in the app that have a picture.
enum AppScene { welcome, locked, empty }

/// The picture for [scene]: the only place to change when the scenes of the
/// fox arrive. Until then the icon of the app stands where a picture belongs.
Widget? pictureFor(AppScene scene) => switch (scene) {
  AppScene.welcome || AppScene.locked => const Image(
    image: AssetImage('linux/icons/app-256.png'),
    width: 92,
    height: 92,
    filterQuality: FilterQuality.medium,
    excludeFromSemantics: true,
  ),
  AppScene.empty => null,
};
