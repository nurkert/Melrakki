// SPDX-License-Identifier: AGPL-3.0-or-later

/// As much of JSON Schema as the schema of a profile uses.
final class MiniSchema {
  MiniSchema(this._root);

  static const _known = {
    r'$schema', r'$defs', r'$ref', 'title', 'description', 'type', 'const', //
    'enum', 'anyOf', 'properties', 'required', 'additionalProperties',
    'maxProperties', 'items', 'minItems', 'maxItems', 'minLength',
    'maxLength', 'pattern', 'minimum', 'maximum',
  };

  final Map<String, Object?> _root;

  List<String> problems(Object? value) => [..._check(_root, value, r'$')];

  Iterable<String> _check(
    Map<String, Object?> schema,
    Object? value,
    String path,
  ) sync* {
    final unknown = schema.keys.toSet().difference(_known);
    if (unknown.isNotEmpty) throw UnsupportedError('$unknown');
    if (schema[r'$ref'] case final String ref) {
      final defs = _root[r'$defs']! as Map<String, Object?>;
      yield* _check(
        defs[ref.split('/').last]! as Map<String, Object?>,
        value,
        path,
      );
    }
    if (schema['anyOf'] case final List<Object?> all) {
      if (!all.any(
        (one) => _check(one! as Map<String, Object?>, value, path).isEmpty,
      )) {
        yield '$path: fits nothing';
      }
    }
    if (schema.containsKey('const') && value != schema['const'] ||
        schema['enum'] is List && !(schema['enum']! as List).contains(value)) {
      yield '$path: not allowed';
    }
    final fits = switch (schema['type']) {
      null => true,
      'object' => value is Map,
      'array' => value is List,
      'string' => value is String,
      'integer' => value is int,
      'boolean' => value is bool,
      'null' => value == null,
      final other => throw UnsupportedError('$other'),
    };
    if (!fits) {
      yield '$path: wrong type';
      return;
    }
    bool isOut(String min, String max, num number) =>
        number < (schema[min] as num? ?? number) ||
        number > (schema[max] as num? ?? number);
    switch (value) {
      case final String text:
        final pattern = schema['pattern'] as String?;
        if (isOut('minLength', 'maxLength', text.length) ||
            pattern != null && !RegExp(pattern).hasMatch(text)) {
          yield '$path: wrong text';
        }
      case final num number:
        if (isOut('minimum', 'maximum', number)) yield '$path: out of range';
      case final List<Object?> list:
        if (isOut('minItems', 'maxItems', list.length)) yield '$path: length';
        final items = schema['items'] as Map<String, Object?>?;
        for (final (index, item) in list.indexed) {
          if (items != null) yield* _check(items, item, '$path[$index]');
        }
      case final Map<String, Object?> map:
        if (isOut('', 'maxProperties', map.length)) yield '$path: length';
        final known = schema['properties'] as Map<String, Object?>? ?? const {};
        for (final key in schema['required'] as List? ?? const []) {
          if (!map.containsKey(key)) yield '$path.$key: missing';
        }
        for (final MapEntry(:key, value: part) in map.entries) {
          final own = known[key] ?? schema['additionalProperties'];
          if (own == false) yield '$path.$key: unknown';
          if (own is Map<String, Object?>) {
            yield* _check(own, part, '$path.$key');
          }
        }
    }
  }
}
