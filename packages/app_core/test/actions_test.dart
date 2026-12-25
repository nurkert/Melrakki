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
            ?action.defaultCombo(isApple: isApple),
        ];
        expect(combos.every((c) => c.isAssignable), isTrue);
        expect(combos.toSet(), hasLength(combos.length));
      }
    });

    test('on a Mac none takes a character or a jump over a word', () {
      for (final action in AppAction.values) {
        final combo = Keymap.appleDefaults.comboFor(action);
        if (combo == null) continue;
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

  group('What cannot be used', () {
    ComboProblem? problem(String text, KeySystem system) =>
        problemOf(AppAction.reply, combo(text), system);

    test('is known for each family of systems', () {
      const typing = ComboProblem.collidesWithTyping;
      const types = ComboProblem.typesCharacter;
      const edits = ComboProblem.editsText;
      const owned = ComboProblem.ownedBySystem;
      const (KeySystem, Map<String, ComboProblem?>) apple = (
        KeySystem.apple,
        {
          'K': typing,
          'shift+K': typing,
          'Tab': typing,
          'ArrowDown': typing,
          'alt+K': types,
          'alt+shift+7': types,
          'alt+Space': types,
          'primary+alt+K': null,
          // Text fields of a Mac use these, such as for the end of a line.
          'control+K': edits,
          'control+E': edits,
          'control+shift+A': edits,
          'control+J': null,
          'control+alt+K': null,
          'alt+ArrowLeft': edits,
          'alt+ArrowUp': null,
          'alt+Backspace': edits,
          'primary+C': edits,
          'primary+shift+C': null,
          'primary+shift+Z': edits,
          'primary+Y': null,
          'primary+ArrowUp': edits,
          'primary+shift+ArrowRight': edits,
          'primary+Q': owned,
          'primary+shift+4': owned,
          'control+ArrowLeft': owned,
          'F11': owned,
          'F5': null,
          'PageUp': null,
        },
      );
      const (KeySystem, Map<String, ComboProblem?>) linux = (
        KeySystem.linux,
        {
          'alt+K': null,
          'primary+alt+Q': types,
          'primary+alt+7': types,
          'primary+alt+F2': owned,
          'alt+F4': owned,
          'alt+Tab': owned,
          'primary+Y': edits,
          'primary+Backspace': edits,
          'primary+shift+U': owned,
          'primary+ArrowUp': null,
          'F12': null,
        },
      );
      const (KeySystem, Map<String, ComboProblem?>) windows = (
        KeySystem.windows,
        {
          'primary+alt+E': types,
          'F12': owned,
          'alt+F4': owned,
          'alt+F2': null,
          'primary+shift+Escape': owned,
        },
      );
      for (final (system, cases) in [apple, linux, windows]) {
        for (final MapEntry(:key, :value) in cases.entries) {
          expect(problem(key, system), value, reason: '$system $key');
        }
      }
    });

    test('of an action without a default can be given and taken back', () {
      const action = AppAction.openWorkplaceChats;
      expect(Keymap.defaults.comboFor(action), isNull);
      final given = Keymap.defaults.assign(action, combo('alt+Y')).keymap;
      expect(given.actionFor(combo('alt+Y')), action);
      expect(given.isChanged(action), isTrue);
      final back = given.restore(action).keymap;
      expect(back.comboFor(action), isNull);
      expect(back.toJson(), isEmpty);
    });

    test('is no default, but for the window of a Mac', () {
      for (final system in KeySystem.values) {
        for (final action in AppAction.values) {
          final own = action.defaultCombo(isApple: system.isApple);
          if (own == null) continue;
          expect(problemOf(action, own, system), isNull);
          // Seen from any other action, the rule itself speaks.
          final other = action == AppAction.lock
              ? AppAction.reply
              : AppAction.lock;
          final found = problemOf(other, own, system);
          if (system == KeySystem.apple && action.isForWindow) continue;
          expect(
            found == ComboProblem.ownedBySystem ||
                found == ComboProblem.typesCharacter,
            isFalse,
            reason: '$system ${action.name}',
          );
        }
      }
    });

    test('never goes to another action by a swap', () {
      // Copying keeps its keys to itself.
      final change = Keymap.defaults.assign(
        AppAction.copyMessage,
        combo('alt+R'),
        system: KeySystem.linux,
      );
      expect(change.swappedWith, AppAction.react);
      expect(change.keymap.comboFor(AppAction.react), isNull);
      expect(change.keymap.comboFor(AppAction.copyMessage), combo('alt+R'));
    });
  });

  group('One action back to its first keys', () {
    test('takes them from whoever has them now', () {
      final there = Keymap.defaults.assign(AppAction.reply, combo('alt+R'));
      expect(there.keymap.isChanged(AppAction.react), isTrue);
      final back = there.keymap.restore(AppAction.react);
      expect(back.swappedWith, AppAction.reply);
      expect(back.keymap.toJson(), isEmpty);
      expect(back.keymap.isChanged(AppAction.react), isFalse);
    });

    test('also after its shortcut was removed', () {
      final cleared = Keymap.defaults.clear(AppAction.lock);
      expect(cleared.isChanged(AppAction.lock), isTrue);
      final back = cleared.restore(AppAction.lock);
      expect(back.swappedWith, isNull);
      expect(back.keymap.toJson(), isEmpty);
    });
  });

  test('what is not built yet is not offered', () {
    expect(AppAction.openPalette.isOffered, isTrue);
    expect(AppAction.highlightLane.isOffered, isFalse);
  });
}
