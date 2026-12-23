// SPDX-License-Identifier: AGPL-3.0-or-later
import 'dart:convert';
import 'dart:io';
import 'dart:ui';

import 'package:flutter_test/flutter_test.dart';
import 'package:graphics_prototype/src/tokens.dart';

Color parse(String css) {
  if (css.startsWith('#')) {
    var hex = css.substring(1);
    if (hex.length == 3) hex = [for (final c in hex.split('')) '$c$c'].join();
    return Color(0xff000000 | int.parse(hex, radix: 16));
  }
  final parts = RegExp(r'[\d.]+')
      .allMatches(css)
      .map((m) => double.parse(m[0]!))
      .toList();
  return Color.fromRGBO(
    parts[0].toInt(),
    parts[1].toInt(),
    parts[2].toInt(),
    parts[3],
  );
}

void main() {
  test('values match docs/design/tokens.json', () {
    final file = File('../../docs/design/tokens.json');
    final json = jsonDecode(file.readAsStringSync()) as Map<String, dynamic>;
    final light = (json['light'] as Map<String, dynamic>)
        .cast<String, String>();
    final dark = {
      ...light,
      ...(json['dark'] as Map<String, dynamic>).cast<String, String>(),
    };
    for (final (tokens, source) in [
      (Tokens.light, light),
      (Tokens.dark, dark),
    ]) {
      expect(
        {
          'base': tokens.base,
          'ink': tokens.ink,
          'mut': tokens.mut,
          'them': tokens.them,
          'card': tokens.card,
          'on': tokens.on,
          'glass': tokens.glass,
          'dlg': tokens.dialog,
        },
        {
          for (final key in [
            'base', 'ink', 'mut', 'them', 'card', 'on', 'glass', 'dlg', //
          ])
            key: parse(source[key]!),
        },
      );
      expect(tokens.lanes, [
        for (final key in ['si', 'wa', 'te', 'ma', 'l1', 'l2', 'l3'])
          parse(source[key]!),
      ]);
    }
  });
}
