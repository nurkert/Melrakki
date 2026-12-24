// SPDX-License-Identifier: AGPL-3.0-or-later
import 'package:app/src/browser/browser_trips.dart';

/// A browser that opens nothing. Tests are the person in front of it.
final class FakeBrowser implements BrowserGate {
  final opened = <Uri>[];
  var closes = 0;

  /// Whether an answer could come in.
  var isListening = false;

  /// Whether there is a browser.
  var opens = true;

  @override
  bool answersAfterRestart = false;

  static final returnTo = Uri.parse('invalid.example.messenger:/signed-in');

  late bool Function(Uri answer) _onAnswer;

  /// The person closes the page.
  late void Function() closePage;

  @override
  void connect({
    required bool Function(Uri answer) onAnswer,
    required void Function() onClosed,
  }) {
    _onAnswer = onAnswer;
    closePage = onClosed;
  }

  @override
  Future<Uri> prepare(ReturnPage texts) async {
    isListening = true;
    return returnTo;
  }

  @override
  Future<bool> open(Uri page) async {
    opened.add(page);
    return opens;
  }

  @override
  Future<void> close() async {
    closes++;
    isListening = false;
  }

  /// The page leads back. True if somebody waited for it.
  bool answer({String? state, Map<String, String> values = const {}}) =>
      _onAnswer(
        returnTo.replace(
          queryParameters: {
            'code': 'invented',
            'state': state ?? opened.last.queryParameters['state']!,
            ...values,
          },
        ),
      );

  bool raw(String answer) => _onAnswer(Uri.parse(answer));
}
