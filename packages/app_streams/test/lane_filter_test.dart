// SPDX-License-Identifier: AGPL-3.0-or-later
import 'package:app_core/app_core.dart';
import 'package:app_streams/app_streams.dart';
import 'package:test/test.dart';

import 'support/messages.dart';

void main() {
  final a = threadOf('a'), b = threadOf('b'), later = threadOf('later');
  final lanes = [mainLane, a, b];

  test('hiding leaves later lanes shown, showing only one hides them', () {
    final hidden = const LaneFilter.all().toggle(a, lanes);
    expect([for (final l in lanes) hidden.shows(l)], [true, false, true]);
    expect(hidden.shows(later), isTrue);
    expect(hidden.isAll, isFalse);
    final only = LaneFilter.only(a);
    expect([for (final l in lanes) only.shows(l)], [false, true, false]);
    expect(only.shows(later), isFalse);
  });

  test('one lane always stays', () {
    final only = LaneFilter.only(a);
    expect(only.toggle(a, lanes), only);
    var filter = const LaneFilter.all().toggle(a, lanes).toggle(b, lanes);
    expect(filter.toggle(mainLane, lanes), filter);
    filter = filter.toggle(b, lanes).toggle(mainLane, lanes);
    expect([for (final l in lanes) filter.shows(l)], [false, false, true]);
  });

  test('once every lane is shown again, later ones are too', () {
    final filter = LaneFilter.only(a).toggle(b, lanes).toggle(mainLane, lanes);
    expect(filter, const LaneFilter.all());
    expect(filter.isAll, isTrue);
  });

  test('two filters are equal if they show the same in the same way', () {
    final one = const LaneFilter.all().toggle(a, lanes).toggle(b, lanes);
    final two = const LaneFilter.all().toggle(b, lanes).toggle(a, lanes);
    expect(one, two);
    expect(one.hashCode, two.hashCode);
    expect(one, isNot(LaneFilter.only(mainLane)));
  });

  test('a thread is named by its chat and its first message', () {
    const source = ThreadSource(chatId);
    final lane = source.laneOf(at(0, 'x', thread: r'$with space'));
    expect(lane, const LaneId(LaneKind.thread, '$chatId \$with space'));
    expect(source.rootOf(lane), r'$with space');
    expect(source.laneOf(at(0, 'x')), mainLane);
    expect(source.rootOf(mainLane), isNull);
    expect(source.rootOf(const LaneId(LaneKind.thread, '!other x')), isNull);
  });
}
