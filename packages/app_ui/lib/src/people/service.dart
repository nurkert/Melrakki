// SPDX-License-Identifier: AGPL-3.0-or-later
import 'dart:ui';

import '../icons/icon_data.dart';
import '../icons/icons.g.dart';
import '../tokens.g.dart';

/// How a service looks. Which services exist is decided in the bridges
/// package; everything without its own look uses [matrix].
enum ServiceLook {
  matrix,
  whatsapp,
  signal,
  telegram,
  mail;

  /// Null for Matrix itself, which needs no badge.
  AppIconData? get icon => switch (this) {
    matrix => null,
    whatsapp => AppIcons.whatsapp,
    signal => AppIcons.signal,
    telegram => AppIcons.telegram,
    mail => AppIcons.mail,
  };

  Color color(AppColors colors) => switch (this) {
    matrix => colors.accent,
    whatsapp => colors.whatsapp,
    signal => colors.signal,
    telegram => colors.telegram,
    mail => colors.mail,
  };
}
