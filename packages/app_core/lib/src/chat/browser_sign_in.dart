// SPDX-License-Identifier: AGPL-3.0-or-later

/// What the app says about itself to a server on whose page somebody signs in.
final class AppIntroduction {
  const AppIntroduction({
    required this.name,
    required this.website,
    required this.deviceName,
  });

  final String name;

  /// Servers accept a [BrowserSignIn] only back to an address that belongs to
  /// this one: its host backwards as the scheme, or this computer.
  final Uri website;

  /// The name of the session in the list of devices.
  final String deviceName;
}

/// A sign-in that goes on in the browser. It is stored until its answer comes,
/// so that a lock or a restart does not end it.
final class BrowserSignIn {
  const BrowserSignIn({
    required this.server,
    required this.page,
    required this.state,
    required this.until,
    required this.isRenewal,
  });

  final Uri server;

  /// Holds random values, but nothing that gives access.
  final Uri page;

  /// An answer without it belongs to something else.
  final String state;

  /// Later answers are refused.
  final DateTime until;

  /// Whether it continues the session that is here.
  final bool isRenewal;
}
