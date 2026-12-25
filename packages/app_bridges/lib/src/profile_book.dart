// SPDX-License-Identifier: AGPL-3.0-or-later
import 'bot_profile.dart';
import 'bot_reply.dart';
import 'bridge_text.dart';
import 'profile_reader.dart';
import 'safe_pattern.dart';

/// What kind of bot answers.
final class RecognisedBot {
  const RecognisedBot({
    required this.profile,
    required this.serviceName,
    required this.isGeneral,
  });

  final BotProfile profile;

  /// From the profile, or else from the greeting.
  final BridgeText serviceName;

  /// Whether only the general profile fits: signing in works, but the app knows
  /// nothing about the service.
  final bool isGeneral;

  /// See [BotProfile.isAdded].
  bool get isAdded => profile.isAdded;
}

/// All profiles of this device.
final class ProfileBook {
  ProfileBook._(this.profiles, this.problems);

  /// Reads the profiles that come with the app and those that the user added,
  /// both by the name of their file. One that is broken does not stop the
  /// others, and none can take the place of one that comes with the app.
  ///
  /// Throws [BridgesUnavailable] if this device cannot run any pattern. Chats
  /// have nothing to do with that and go on.
  factory ProfileBook.read(
    Map<String, String> bundled, {
    Map<String, String> added = const {},
  }) {
    SafePattern.probe();
    final reader = ProfileReader();
    final problems = <String, ProfileException>{};
    final json = <String, Map<String, Object?>>{};
    void decode(String file, String text) {
      try {
        json[file] = ProfileReader.decode(text);
      } on ProfileException catch (problem) {
        problems[file] = problem;
      }
    }

    bundled.forEach(decode);
    // Only a profile of the app can be extended.
    final bases = {for (final own in json.values) own['id']: own};
    final profiles = <String, BotProfile>{};
    void read(String file, {bool isAdded = false}) {
      final own = json[file];
      if (own == null) return;
      try {
        final profile = reader.read(
          own,
          base: bases[own['extends']],
          isAdded: isAdded,
        );
        if (profiles.containsKey(profile.id)) {
          throw const ProfileException('id', 'taken');
        }
        profiles[profile.id] = profile;
      } on ProfileException catch (problem) {
        problems[file] = problem;
      }
    }

    bundled.keys.forEach(read);
    for (final MapEntry(key: file, value: text) in added.entries) {
      if (bundled.containsKey(file)) {
        problems[file] = const ProfileException('', 'taken');
        continue;
      }
      decode(file, text);
      read(file, isAdded: true);
    }
    return ProfileBook._(
      List.unmodifiable(profiles.values),
      Map.unmodifiable(problems),
    );
  }

  /// Those of the app first.
  final List<BotProfile> profiles;

  /// Why a file could not be used.
  final Map<String, ProfileException> problems;

  BotProfile? operator [](String id) {
    for (final profile in profiles) {
      if (profile.id == id) return profile;
    }
    return null;
  }

  /// The profile for a bot that greets with [greeting]. A hint for a choice of
  /// the user: anybody can copy the words. Those of the app are tried first.
  /// Null if nothing fits.
  RecognisedBot? recognise(String greeting, {BotVersion? version}) {
    if (greeting.length > 2000) return null;
    RecognisedBot? general;
    for (final profile in profiles) {
      final signs = profile.signs;
      final parts = signs.welcome?.read(greeting);
      if (parts == null) continue;
      final named = parts['service'];
      if (profile.service == null) {
        if (named == null || general != null) continue;
        general = RecognisedBot(
          profile: profile,
          serviceName: BridgeText(named, max: 40),
          isGeneral: true,
        );
        continue;
      }
      final isNamed = named == null || signs.called.contains(named);
      final isProgram =
          version == null ||
          signs.programs.isEmpty ||
          signs.programs.contains(version.program);
      if (isNamed && isProgram) {
        return RecognisedBot(
          profile: profile,
          serviceName: BridgeText(profile.serviceName!, max: 40),
          isGeneral: false,
        );
      }
    }
    return general;
  }
}
