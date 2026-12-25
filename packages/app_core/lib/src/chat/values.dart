// SPDX-License-Identifier: AGPL-3.0-or-later

bool sameItems<T>(List<T> a, List<T> b) {
  if (identical(a, b)) return true;
  if (a.length != b.length) return false;
  for (var i = 0; i < a.length; i++) {
    if (a[i] != b[i]) return false;
  }
  return true;
}

/// In any order.
bool sameEntries<K, V>(Map<K, V> a, Map<K, V> b) =>
    identical(a, b) ||
    a.length == b.length &&
        a.entries.every((e) => b.containsKey(e.key) && b[e.key] == e.value);
