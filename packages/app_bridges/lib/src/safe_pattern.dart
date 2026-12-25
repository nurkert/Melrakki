// SPDX-License-Identifier: AGPL-3.0-or-later
import 'package:re2/re2.dart';

/// The library that runs the patterns cannot be loaded on this device. Without
/// it no reply of a bot can be read safely, so there is no replacement.
final class BridgesUnavailable implements Exception {
  const BridgesUnavailable();

  @override
  String toString() => 'BridgesUnavailable';
}

/// A pattern from a profile. It always has to describe the whole text, and its
/// time grows only with the length of the text, whoever wrote it.
final class SafePattern {
  SafePattern._(this.source, this.groups, this._pattern);

  /// Throws a [FormatException] if [source] is no pattern, too long or too big.
  factory SafePattern(String source) {
    if (source.isEmpty || source.length > maxLength) {
      throw const FormatException('Pattern empty or too long');
    }
    // Alone first, so that `a)|(?:b` cannot leave the brackets below.
    Re2(source, maxBytes: _maxBytes).dispose();
    // Only a match tells the names, and this one fits every text.
    final names = Re2('(?:$source)|', maxBytes: _maxBytes);
    final groups = {...names.firstMatch('')!.groupNames};
    names.dispose();
    return SafePattern._(
      source,
      groups,
      Re2('\\A(?:$source)\\z', maxBytes: _maxBytes),
    );
  }

  /// Throws [BridgesUnavailable] if no pattern can run. [run] is for tests.
  static void probe([void Function()? run]) {
    try {
      run == null ? Re2('a').dispose() : run();
      // What Dart throws for a native function that is not there.
      // ignore: avoid_catching_errors
    } on ArgumentError {
      throw const BridgesUnavailable();
    }
  }

  static const maxLength = 600;
  static const _maxBytes = 96 * 1024;

  final String source;

  /// The names of the parts that the pattern takes out of a text.
  final Set<String> groups;
  final Re2 _pattern;

  bool matches(String text) => _pattern.hasMatch(text);

  /// The named parts of [text], without those that took no part. Null if the
  /// pattern does not describe the whole text.
  Map<String, String>? read(String text) {
    final match = _pattern.firstMatch(text);
    if (match == null) return null;
    return {for (final name in groups) name: ?match.namedGroup(name)};
  }

  @override
  String toString() => 'SafePattern($source)';
}
