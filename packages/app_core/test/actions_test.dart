// SPDX-License-Identifier: AGPL-3.0-or-later
import 'dart:convert';

import 'package:app_core/app_core.dart';
import 'package:test/test.dart';

KeyCombo combo(String text) => KeyCombo.tryParse(text)!;

void main() {
  group('KeyCombo', () {
    test('survives storing and reading, in one canonical order', () {
      for (final text in [
        'primary+shift+F',
        'alt+ArrowUp',
        'primary++',
        'F5',
      ]) {
        expect(combo(text).toString(), text);
      }
      expect(combo('shift+primary+f'), combo('primary+shift+F'));
      expect(
        combo('shift+primary+f').hashCode,
        combo('primary+shift+F').hashCode,
      );
    });

    test('rejects damaged text', () {
      for (final text in ['', 'primary+', '+K', 'hyper+K', 'alt+alt+K']) {
        expect(KeyCombo.tryParse(text), isNull, reason: text);
      }
      expect(() => KeyCombo(''), throwsArgumentError);
    });

    test('allows only what does not collide with typing', () {
      expect(combo('K').isAssignable, isFalse);
      expect(combo('shift+K').isAssignable, isFalse);
      expect(combo('F25').isAssignable, isFalse);
      expect(combo('F12').isAssignable, isTrue);
      expect(combo('control+K').isAssignable, isTrue);
    });
  });

  group('Defaults', () {
    test('every one is assignable and none is used twice', () {
      for (final isApple in [false, true]) {
        final combos = [
          for (final action in AppAction.values)
            action.defaultCombo(isApple: isApple),
        ];
        expect(combos.every((c) => c.isAssignable), isTrue);
        expect(combos.toSet(), hasLength(combos.length));
      }
    });

    test('on a Mac none takes a character or a jump over a word', () {
      for (final action in AppAction.values) {
        final combo = Keymap.appleDefaults.comboFor(action)!;
        final isTyped =
            combo.key.length == 1 ||
            combo.key == 'ArrowLeft' ||
            combo.key == 'ArrowRight';
        expect(
          isTyped &&
              combo.modifiers.contains(KeyModifier.alt) &&
              !combo.modifiers.contains(KeyModifier.primary),
          isFalse,
          reason: action.name,
        );
        // They hide windows, close all of them, or show and hide the Dock.
        expect(
          [
            for (final key in ['D', 'H', 'M', 'W', 'Q']) 'primary+alt+$key',
          ],
          isNot(contains('$combo')),
          reason: action.name,
        );
      }
    });

    test('what is stored holds against the defaults of the system', () {
      final json = Keymap.appleDefaults
          .assign(AppAction.reply, combo('alt+A'))
          .keymap
          .toJson();
      expect(json, {'reply': 'alt+A'});
      final again = Keymap.fromJson(json, isApple: true);
      expect(again.comboFor(AppAction.reply), combo('alt+A'));
      expect(again.comboFor(AppAction.react), combo('primary+alt+R'));
      expect(Keymap.fromJson(json).comboFor(AppAction.react), combo('alt+R'));
    });
  });

  group('Keymap', () {
    test('swaps when the combination is taken, and says with what', () {
      final change = Keymap.defaults.assign(AppAction.reply, combo('alt+R'));
      expect(change.swappedWith, AppAction.react);
      expect(change.keymap.comboFor(AppAction.reply), combo('alt+R'));
      expect(change.keymap.comboFor(AppAction.react), combo('alt+A'));
    });

    test('swapping back leaves nothing to store', () {
      final there = Keymap.defaults.assign(AppAction.reply, combo('alt+R'));
      final back = there.keymap.assign(AppAction.reply, combo('alt+A'));
      expect(back.keymap.toJson(), isEmpty);
    });

    test('assigning the current combination changes nothing', () {
      final change = Keymap.defaults.assign(AppAction.reply, combo('alt+A'));
      expect(change.swappedWith, isNull);
      expect(change.keymap, same(Keymap.defaults));
    });

    test('a removed shortcut stays removed after a restart', () {
      final json = jsonEncode(Keymap.defaults.clear(AppAction.lock).toJson());
      final restored = Keymap.fromJson(
        jsonDecode(json) as Map<String, Object?>,
      );
      expect(restored.comboFor(AppAction.lock), isNull);
      expect(restored.actionFor(combo('primary+shift+L')), isNull);
    });

    test('taking a combination from an action without one leaves it empty', () {
      final cleared = Keymap.defaults.clear(AppAction.reply);
      final change = cleared.assign(AppAction.reply, combo('alt+R'));
      expect(change.keymap.comboFor(AppAction.react), isNull);
    });

    test('refuses a combination that would collide with typing', () {
      expect(
        () => Keymap.defaults.assign(AppAction.reply, combo('A')),
        throwsArgumentError,
      );
    });

    test('skips unknown, unusable and duplicate stored entries', () {
      final keymap = Keymap.fromJson({
        'fromTheFuture': 'alt+X',
        'reply': 'A',
        'react': 7,
        'lock': 'alt+K', // default of previousMessage
        'nextLane': 'alt+Y',
        'previousLane': 'alt+Y',
      });
      final used = AppAction.values.map(keymap.comboFor).nonNulls.toList();
      expect(used.toSet(), hasLength(used.length));
      expect(keymap.comboFor(AppAction.reply), combo('alt+A'));
      expect(keymap.comboFor(AppAction.react), combo('alt+R'));
      expect(keymap.comboFor(AppAction.lock), combo('primary+shift+L'));
      expect(keymap.comboFor(AppAction.nextLane), combo('alt+Y'));
    });

    test('resolves a default that returns and collides again', () {
      final keymap = Keymap.fromJson({
        'react': 'alt+K', // clashes with previousMessage, so alt+R returns
        'reply': 'alt+R', // which then clashes with this
      });
      final used = AppAction.values.map(keymap.comboFor).nonNulls.toList();
      expect(used.toSet(), hasLength(used.length));
    });
  });

  group('ActionRegistry', () {
    test('runs the latest handler and returns to the one before', () {
      final log = <String>[];
      final actions = ActionRegistry()
        ..register(AppAction.reply, () => log.add('chat'));
      final remove = actions.register(AppAction.reply, () => log.add('dialog'));
      expect(actions.run(AppAction.reply), isTrue);
      remove();
      remove(); // harmless
      expect(actions.run(AppAction.reply), isTrue);
      expect(log, ['dialog', 'chat']);
    });

    test('does not run without a handler or while disabled', () {
      var enabled = false;
      var runs = 0;
      final actions = ActionRegistry();
      expect(actions.run(AppAction.lock), isFalse);
      actions.register(AppAction.lock, () => runs++, isEnabled: () => enabled);
      expect(actions.run(AppAction.lock), isFalse);
      enabled = true;
      expect(actions.run(AppAction.lock), isTrue);
      expect(runs, 1);
    });

    test('says what is possible, in the order of the actions', () {
      final actions = ActionRegistry()
        ..register(AppAction.lock, () {})
        ..register(AppAction.react, () {}, isEnabled: () => false)
        ..register(AppAction.openPalette, () {});
      expect(actions.possible, [AppAction.openPalette, AppAction.lock]);
    });
  });
}
