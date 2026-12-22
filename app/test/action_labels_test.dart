// SPDX-License-Identifier: AGPL-3.0-or-later
import 'package:app/l10n/action_labels.dart';
import 'package:app/l10n/generated/app_localizations.dart';
import 'package:app_core/app_core.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  for (final locale in AppLocalizations.supportedLocales) {
    test('every action has its own name in $locale', () async {
      final texts = await AppLocalizations.delegate.load(locale);
      final names = AppAction.values.map(texts.action).toList();
      expect(names.every((n) => n.trim().isNotEmpty), isTrue);
      expect(names.toSet(), hasLength(names.length));
    });
  }
}
