// SPDX-License-Identifier: AGPL-3.0-or-later
import 'package:app_core/app_core.dart';
import 'package:app_ui/app_ui.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

/// Berlin in 2026 and 2027, so that the tests are the same in every zone.
final _berlin = LocalZone(
  (time) => Duration(
    hours:
        time.isBefore(DateTime.utc(2026, 10, 25, 1)) ||
            !time.isBefore(DateTime.utc(2027, 3, 28, 1)) &&
                time.isBefore(DateTime.utc(2027, 10, 31, 1))
        ? 2
        : 1,
  ),
);

/// Where the device is. Like the one of the system, it changes by itself.
late LocalZone _here;
final _zone = LocalZone((time) => _here.offsetAt(time));

/// Some tests need one that changes with the time or takes several lines.
late String Function(DateTime earliest) _tooEarly;

String _two(int number) => '$number'.padLeft(2, '0');

AppDateTimeTexts _texts({bool hasHalves = false}) => (
  day: 'Day',
  time: 'Time',
  earlierMonth: 'Earlier',
  laterMonth: 'Later',
  month: (month) => '${month.year}-${month.month}',
  weekday: (weekday) => 'W$weekday',
  spokenDay: (day, {required isPossible, required isToday}) =>
      '$day${isToday ? ', today' : ''}${isPossible ? '' : ', not possible'}',
  clock: (clock) => hasHalves
      ? '${(clock.hour + 11) % 12 + 1}:${_two(clock.minute)}'
      : '${_two(clock.hour)}:${_two(clock.minute)}',
  halves: hasHalves ? (morning: 'AM', afternoon: 'PM') : null,
  unreadable: 'Not a time',
  tooEarly: _tooEarly,
  tooLate: (time) => 'Too late',
  skipped: (wish, becomes, {required isNextDay}) {
    final (day, clock) = _zone.read(becomes);
    return '${wish.hour}:${_two(wish.minute)} becomes '
        '${isNextDay ? '$day ' : ''}${clock.hour}:${_two(clock.minute)}';
  },
  twice: (clock) => '${clock.hour}:${_two(clock.minute)} is there twice',
);

/// The field with somebody who keeps what it says.
class _Holder extends StatefulWidget {
  const _Holder({
    super.key,
    this.value,
    required this.now,
    this.most = const Duration(days: 90),
    this.hasHalves = false,
    this.firstWeekday = DateTime.monday,
    this.direction = TextDirection.ltr,
    this.settings = const AppearanceSettings(),
  });

  final DateTime? value;
  final DateTime Function() now;
  final Duration most;
  final bool hasHalves;
  final int firstWeekday;
  final TextDirection direction;
  final AppearanceSettings settings;

  @override
  State<_Holder> createState() => _HolderState();
}

class _HolderState extends State<_Holder> {
  late DateTime? value = widget.value;
  final said = <DateTime?>[];
  final submitted = <DateTime>[];

  void give(DateTime time) => setState(() => value = time);

  @override
  Widget build(BuildContext context) => WidgetsApp(
    color: AppColors.light.accent,
    builder: (_, child) => AppTheme(settings: widget.settings, child: child!),
    pageRouteBuilder: <T>(route, builder) => PageRouteBuilder<T>(
      settings: route,
      pageBuilder: (context, _, _) => builder(context),
    ),
    onGenerateRoute: (_) =>
        PageRouteBuilder(pageBuilder: (_, _, _) => const SizedBox()),
    home: Directionality(
      textDirection: widget.direction,
      child: Center(
        child: SizedBox(
          width: 346,
          child: SingleChildScrollView(child: _Below(this)),
        ),
      ),
    ),
  );
}

/// Takes part in the changes of its holder, which a page does not.
class _Below extends StatefulWidget {
  const _Below(this.holder);

  final _HolderState holder;

  @override
  State<_Below> createState() => _BelowState();
}

class _BelowState extends State<_Below> {
  void refresh() => setState(() {});

  @override
  Widget build(BuildContext context) {
    final holder = widget.holder;
    final settings = holder.widget;
    return AppDateTimeField(
      value: holder.value,
      onChanged: (time) {
        holder.said.add(time);
        setState(() => holder.value = time);
      },
      now: settings.now,
      least: const Duration(minutes: 1),
      most: settings.most,
      firstWeekday: settings.firstWeekday,
      texts: _texts(hasHalves: settings.hasHalves),
      limit: 'Ends here',
      onSubmitted: holder.submitted.add,
      zone: _zone,
    );
  }
}

void main() {
  // Friday, 25 December 2026, 14:31:20 in Berlin.
  final start = DateTime.utc(2026, 12, 25, 13, 31, 20);
  late DateTime now;
  setUp(() {
    now = start;
    _here = _berlin;
    _tooEarly = (_) => 'Too early';
  });

  DateTime berlin(int year, int month, int day, int hour, [int minute = 0]) =>
      _berlin.find(CalendarDay(year, month, day), (
        hour: hour,
        minute: minute,
      )).time;

  final key = GlobalKey<_HolderState>();
  Future<_HolderState> show(
    WidgetTester tester, {
    DateTime? value,
    Duration most = const Duration(days: 90),
    bool hasHalves = false,
    int firstWeekday = DateTime.monday,
    TextDirection direction = TextDirection.ltr,
    AppearanceSettings settings = const AppearanceSettings(),
  }) async {
    await tester.pumpWidget(
      _Holder(
        key: key,
        value: value,
        now: () => now,
        most: most,
        hasHalves: hasHalves,
        firstWeekday: firstWeekday,
        direction: direction,
        settings: settings,
      ),
    );
    await tester.pumpAndSettle();
    return key.currentState!;
  }

  Finder dayOf(String name) => find.bySemanticsLabel(RegExp('^$name'));
  String field(WidgetTester tester) =>
      tester.widget<EditableText>(find.byType(EditableText)).controller.text;
  String? warning(WidgetTester tester) =>
      tester.widget<AppTextField>(find.byType(AppTextField)).error;
  Future<void> type(WidgetTester tester, String text) async {
    await tester.enterText(find.byType(EditableText), text);
    await tester.pump(AppDurations.hint);
    await tester.pumpAndSettle();
  }

  Future<void> press(WidgetTester tester, LogicalKeyboardKey key) async {
    await tester.sendKeyEvent(key);
    await tester.pumpAndSettle();
  }

  bool hasKeys(WidgetTester tester, String day) => Focus.of(
    tester.element(
      find.descendant(of: dayOf(day), matching: find.byType(Stack)).first,
    ),
  ).hasPrimaryFocus;

  testWidgets('is filled by keys alone', (tester) async {
    final holder = await show(tester);
    expect(holder.value, isNull);
    // Only the way ahead leads to another month, so the grid comes second.
    await press(tester, LogicalKeyboardKey.tab);
    await press(tester, LogicalKeyboardKey.tab);
    expect(hasKeys(tester, '2026-12-25'), isTrue);
    await press(tester, LogicalKeyboardKey.arrowRight);
    await press(tester, LogicalKeyboardKey.arrowRight);
    await press(tester, LogicalKeyboardKey.arrowRight);
    expect(hasKeys(tester, '2026-12-28'), isTrue);
    // One stop for all days.
    await press(tester, LogicalKeyboardKey.tab);
    tester.testTextInput.enterText('9');
    await tester.pumpAndSettle();
    expect(holder.value, berlin(2026, 12, 28, 9));
    await tester.testTextInput.receiveAction(TextInputAction.done);
    await tester.pumpAndSettle();
    expect(field(tester), '09:00');
    expect(holder.submitted, [berlin(2026, 12, 28, 9)]);
  });

  testWidgets('keys move over weeks and months and stop at the ends', (
    tester,
  ) async {
    final holder = await show(tester, value: berlin(2026, 12, 30, 9));
    await press(tester, LogicalKeyboardKey.tab);
    await press(tester, LogicalKeyboardKey.tab);
    CalendarDay day() => _berlin.read(holder.value!).$1;
    for (final (key, to) in [
      (LogicalKeyboardKey.arrowDown, CalendarDay(2027, 1, 6)),
      (LogicalKeyboardKey.arrowUp, CalendarDay(2026, 12, 30)),
      (LogicalKeyboardKey.home, CalendarDay(2026, 12, 28)),
      (LogicalKeyboardKey.end, CalendarDay(2027, 1, 3)),
      (LogicalKeyboardKey.arrowLeft, CalendarDay(2027, 1, 2)),
      (LogicalKeyboardKey.pageDown, CalendarDay(2027, 2, 2)),
      (LogicalKeyboardKey.pageUp, CalendarDay(2027, 1, 2)),
      (LogicalKeyboardKey.pageUp, CalendarDay(2026, 12, 25)),
      (LogicalKeyboardKey.arrowLeft, CalendarDay(2026, 12, 25)),
      (LogicalKeyboardKey.pageDown, CalendarDay(2027, 1, 25)),
      (LogicalKeyboardKey.pageDown, CalendarDay(2027, 2, 25)),
      (LogicalKeyboardKey.pageDown, CalendarDay(2027, 3, 25)),
      (LogicalKeyboardKey.arrowRight, CalendarDay(2027, 3, 25)),
    ]) {
      await press(tester, key);
      // The first day is chosen at 9:00, which has passed on it.
      if (to != CalendarDay(2026, 12, 25)) {
        expect(day(), to, reason: '$key');
      } else {
        expect(holder.value, isNull);
      }
      expect(hasKeys(tester, '$to'), isTrue, reason: '$key');
    }
    expect(find.text('Ends here'), findsOneWidget);
  });

  testWidgets('keys pressed faster than frames all count', (tester) async {
    final holder = await show(tester, value: berlin(2026, 12, 30, 9));
    await press(tester, LogicalKeyboardKey.tab);
    await press(tester, LogicalKeyboardKey.tab);
    for (var i = 0; i < 5; i++) {
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
    }
    await tester.pumpAndSettle();
    expect(holder.value, berlin(2027, 1, 4, 9));
    expect(hasKeys(tester, '2027-01-04'), isTrue);
  });

  testWidgets('from right to left the arrows turn around', (tester) async {
    final holder = await show(
      tester,
      value: berlin(2026, 12, 30, 9),
      direction: TextDirection.rtl,
    );
    await press(tester, LogicalKeyboardKey.tab);
    await press(tester, LogicalKeyboardKey.tab);
    await press(tester, LogicalKeyboardKey.arrowLeft);
    expect(holder.value, berlin(2026, 12, 31, 9));
    expect(
      tester.getCenter(dayOf('2026-12-31')).dx,
      lessThan(tester.getCenter(dayOf('2026-12-30')).dx),
    );
  });

  testWidgets('days are read with what they are', (tester) async {
    final semantics = tester.ensureSemantics();
    await show(tester, value: berlin(2026, 12, 28, 9));
    expect(
      tester.getSemantics(find.bySemanticsLabel('2026-12-24, not possible')),
      isSemantics(isButton: true, isEnabled: false, hasEnabledState: true),
    );
    expect(
      tester.getSemantics(find.bySemanticsLabel('2026-12-25, today')),
      isSemantics(isButton: true, isEnabled: true, hasTapAction: true),
    );
    expect(
      tester.getSemantics(find.bySemanticsLabel('2026-12-28')),
      isSemantics(isButton: true, isSelected: true, hasTapAction: true),
    );
    // Each of the six weeks once, and the month says when it changes.
    expect(
      find.bySemanticsLabel(RegExp(r'^\d{4}-\d\d-\d\d')),
      findsNWidgets(42),
    );
    expect(
      tester.getSemantics(find.text('2026-12')),
      isSemantics(label: '2026-12', isHeader: true, isLiveRegion: true),
    );
    semantics.dispose();
  });

  testWidgets('a press on a day of the next month leads there', (tester) async {
    final holder = await show(tester, value: berlin(2026, 12, 28, 9));
    await tester.tap(dayOf('2026-12-24'));
    await tester.pumpAndSettle();
    expect(holder.value, berlin(2026, 12, 28, 9));
    await tester.tap(dayOf('2027-01-05'));
    await tester.pumpAndSettle();
    expect(holder.value, berlin(2027, 1, 5, 9));
    expect(find.text('2027-1'), findsOneWidget);
  });

  testWidgets('turning the month chooses nothing and ends at the limits', (
    tester,
  ) async {
    final holder = await show(
      tester,
      value: berlin(2026, 12, 28, 9),
      most: const Duration(days: 30),
    );
    await press(tester, LogicalKeyboardKey.tab);
    await press(tester, LogicalKeyboardKey.enter);
    expect(find.text('2027-1'), findsOneWidget);
    expect(find.text('Ends here'), findsOneWidget);
    expect(holder.said, isEmpty);
    expect(dayOf('2027-01-25, not possible'), findsOneWidget);
    // The button stopped working, and the keyboard went on to the days.
    expect(hasKeys(tester, '2027-01-01'), isTrue);
    await press(tester, LogicalKeyboardKey.enter);
    expect(holder.value, berlin(2027, 1, 1, 9));
  });

  testWidgets('a time is read as people type it and written in one way', (
    tester,
  ) async {
    final holder = await show(tester);
    for (final (text, hour, minute, written) in [
      ('16', 16, 0, '16:00'),
      ('21.15', 21, 15, '21:15'),
      ('1930', 19, 30, '19:30'),
      ('9 pm', 21, 0, '21:00'),
    ]) {
      await type(tester, text);
      expect(field(tester), text, reason: 'nothing changes while typing');
      expect(holder.value, berlin(2026, 12, 25, hour, minute));
      await tester.testTextInput.receiveAction(TextInputAction.done);
      await tester.pumpAndSettle();
      expect(field(tester), written);
    }
  });

  testWidgets('what is no time is said after a pause, and nothing goes out', (
    tester,
  ) async {
    final semantics = tester.ensureSemantics();
    final holder = await show(tester, value: berlin(2026, 12, 28, 9));
    await tester.enterText(find.byType(EditableText), '9:');
    await tester.pump();
    expect(holder.value, isNull);
    expect(warning(tester), isNull);
    await tester.pump(AppDurations.hint);
    await tester.pumpAndSettle();
    expect(
      tester.getSemantics(find.text('Not a time')),
      isSemantics(label: 'Not a time', isLiveRegion: true),
    );
    await tester.testTextInput.receiveAction(TextInputAction.done);
    await tester.pumpAndSettle();
    expect(field(tester), '9:');
    expect(holder.submitted, isEmpty);
    semantics.dispose();
  });

  testWidgets('a time that has passed is refused, to the minute', (
    tester,
  ) async {
    final holder = await show(tester);
    // It is 14:31:20 and takes a minute: 14:33 is the first whole one.
    await type(tester, '14:32');
    expect(holder.value, isNull);
    expect(find.text('Too early'), findsOneWidget);
    await type(tester, '14:33');
    expect(holder.value, berlin(2026, 12, 25, 14, 33));
    expect(find.text('Too early'), findsNothing);
  });

  testWidgets('the last minute counts, the one after it does not', (
    tester,
  ) async {
    final holder = await show(
      tester,
      value: berlin(2026, 12, 27, 9),
      most: const Duration(days: 2),
    );
    await type(tester, '14:31');
    expect(holder.value, berlin(2026, 12, 27, 14, 31));
    await type(tester, '14:32');
    expect(holder.value, isNull);
    expect(find.text('Too late'), findsOneWidget);
  });

  testWidgets('a chosen time passes while somebody thinks', (tester) async {
    final holder = await show(tester, value: berlin(2026, 12, 25, 14, 33));
    expect(find.text('Too early'), findsNothing);
    now = start.add(const Duration(seconds: 41));
    await tester.pump(const Duration(seconds: 41));
    await tester.pumpAndSettle();
    expect(holder.value, isNull);
    expect(find.text('Too early'), findsOneWidget);
  });

  testWidgets('one that passed before it was opened is refused at once', (
    tester,
  ) async {
    final holder = await show(tester, value: berlin(2026, 10, 1, 9));
    expect(holder.said, [null]);
    expect(find.text('Too early'), findsOneWidget);
    // The month it opens with has days that can be chosen.
    expect(find.text('2026-12'), findsOneWidget);
    await tester.tap(dayOf('2026-12-30'));
    await tester.pumpAndSettle();
    expect(holder.value, berlin(2026, 12, 30, 9));
  });

  testWidgets('a reason is read aloud once, not with every minute', (
    tester,
  ) async {
    final semantics = tester.ensureSemantics();
    _tooEarly = (earliest) {
      final (_, clock) = _berlin.read(earliest);
      return 'Not before ${clock.hour}:${_two(clock.minute)}';
    };
    await show(tester);
    Future<void> check(String text, {required bool isRead}) async {
      await tester.pumpAndSettle();
      expect(
        tester.getSemantics(find.text(text)),
        isSemantics(label: text, isLiveRegion: isRead),
      );
    }

    await type(tester, '9:00');
    await check('Not before 14:33', isRead: true);
    for (final minute in [34, 35]) {
      now = now.add(const Duration(minutes: 1));
      await tester.pump(const Duration(seconds: 1));
      await check('Not before 14:$minute', isRead: false);
    }
    // Another reason, and the same one after another try, are news.
    await type(tester, '9:');
    await check('Not a time', isRead: true);
    await type(tester, '9:10');
    await check('Not before 14:35', isRead: true);
    semantics.dispose();
  });

  testWidgets('sleep, or a clock that is set, is noticed on the way back', (
    tester,
  ) async {
    final holder = await show(tester, value: berlin(2026, 12, 25, 18));
    now = DateTime.utc(2026, 12, 25, 20);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    // Not by the timer, for which no time has passed.
    await tester.pump();
    expect(holder.value, isNull);
    expect(find.text('Too early'), findsOneWidget);
    now = start;
    await tester.pump(const Duration(seconds: 1));
    await tester.pumpAndSettle();
    expect(holder.value, berlin(2026, 12, 25, 18));
    expect(find.text('Too early'), findsNothing);
  });

  testWidgets('in another zone a moment stays and a typed time does not', (
    tester,
  ) async {
    final tokyo = LocalZone((_) => const Duration(hours: 9));
    final value = berlin(2026, 12, 28, 20);
    final holder = await show(tester, value: value);
    _here = tokyo;
    await tester.pump(const Duration(seconds: 1));
    await tester.pumpAndSettle();
    expect(holder.said, isEmpty);
    expect(field(tester), '04:00');
    expect(
      tester.getSemantics(dayOf('2026-12-29')),
      isSemantics(isSelected: true),
    );
    await type(tester, '10:00');
    expect(holder.value!.toUtc(), DateTime.utc(2026, 12, 29, 1));
    _here = _berlin;
    await tester.pump(const Duration(seconds: 1));
    await tester.pumpAndSettle();
    expect(field(tester), '10:00');
    expect(holder.value, berlin(2026, 12, 29, 10));
  });

  testWidgets('a month that ends while it is open gives way to the next', (
    tester,
  ) async {
    now = DateTime.utc(2026, 12, 31, 22, 57, 30);
    final holder = await show(tester);
    await type(tester, '23:59');
    expect(holder.value, berlin(2026, 12, 31, 23, 59));
    FocusManager.instance.primaryFocus!.unfocus();
    await tester.pumpAndSettle();
    await press(tester, LogicalKeyboardKey.tab);
    await press(tester, LogicalKeyboardKey.tab);
    expect(hasKeys(tester, '2026-12-31'), isTrue);
    now = DateTime.utc(2026, 12, 31, 23, 0, 1);
    await tester.pump(const Duration(seconds: 1));
    await tester.pumpAndSettle();
    expect(find.text('2027-1'), findsOneWidget);
    expect(hasKeys(tester, '2027-01-01'), isTrue);
    // No other day is chosen in silence: the time would then be a day later.
    expect(holder.value, isNull);
    expect(find.text('Too early'), findsOneWidget);
    await press(tester, LogicalKeyboardKey.enter);
    expect(holder.value, berlin(2027, 1, 1, 23, 59));
  });

  testWidgets('the system goes from halves to 24 hours while it is open', (
    tester,
  ) async {
    final holder = await show(
      tester,
      value: berlin(2026, 12, 28, 21),
      hasHalves: true,
    );
    expect(field(tester), '9:00');
    await show(tester, value: berlin(2026, 12, 28, 21));
    tester.state<_BelowState>(find.byType(_Below)).refresh();
    await tester.pumpAndSettle();
    expect(find.text('PM'), findsNothing);
    expect(field(tester), '21:00');
    expect(holder.said, isEmpty);
  });

  testWidgets(
    'what is typed takes the place of what is there',
    variant: TargetPlatformVariant.all(),
    (tester) async {
      await show(tester, value: berlin(2026, 12, 28, 9));
      await tester.tap(find.byType(EditableText));
      await tester.pumpAndSettle();
      final text = tester
          .widget<EditableText>(find.byType(EditableText))
          .controller;
      expect(text.selection.textInside(text.text), '09:00');
    },
  );

  testWidgets('an empty field asks and does not warn until Enter', (
    tester,
  ) async {
    final semantics = tester.ensureSemantics();
    final holder = await show(tester);
    Future<void> check({required bool isWarning}) async {
      await tester.pumpAndSettle();
      expect(
        tester.getSemantics(find.text('Not a time')),
        isSemantics(label: 'Not a time', isLiveRegion: isWarning),
      );
    }

    await check(isWarning: false);
    await tester.tap(find.byType(EditableText));
    await check(isWarning: false);
    FocusManager.instance.primaryFocus!.unfocus();
    await check(isWarning: false);
    await tester.tap(find.byType(EditableText));
    await tester.testTextInput.receiveAction(TextInputAction.done);
    await check(isWarning: true);
    expect(holder.submitted, isEmpty);
    await type(tester, '16');
    expect(warning(tester), isNull);
    semantics.dispose();
  });

  testWidgets('a leap day and the turn of the year are days like others', (
    tester,
  ) async {
    now = DateTime.utc(2027, 12, 30, 10);
    final holder = await show(tester, value: berlin(2027, 12, 31, 23, 59));
    await tester.tap(dayOf('2028-01-01'));
    await tester.pumpAndSettle();
    expect(holder.value, berlin(2028, 1, 1, 23, 59));
    await tester.tap(find.bySemanticsLabel('Later'));
    await tester.pumpAndSettle();
    await tester.tap(dayOf('2028-02-29'));
    await tester.pumpAndSettle();
    await type(tester, '0');
    expect(holder.value!.toUtc(), DateTime.utc(2028, 2, 28, 23));
  });

  testWidgets('a missing time says what it becomes and stays the wish', (
    tester,
  ) async {
    final holder = await show(
      tester,
      value: berlin(2027, 3, 27, 9),
      most: const Duration(days: 120),
    );
    await type(tester, '2:30');
    expect(holder.value, berlin(2027, 3, 27, 2, 30));
    expect(find.textContaining('becomes'), findsNothing);
    await tester.tap(dayOf('2027-03-28'));
    await tester.pumpAndSettle();
    expect(find.text('2:30 becomes 3:30'), findsOneWidget);
    expect(field(tester), '03:30');
    expect(holder.value!.toUtc(), DateTime.utc(2027, 3, 28, 1, 30));
    await tester.tap(dayOf('2027-03-29'));
    await tester.pumpAndSettle();
    expect(field(tester), '02:30');
    expect(holder.value, berlin(2027, 3, 29, 2, 30));
    expect(find.textContaining('becomes'), findsNothing);
  });

  testWidgets('a missing time that becomes one of the next day says so', (
    tester,
  ) async {
    // As in Nuuk: on Saturday 23:00 becomes 0:00 on Sunday.
    _here = LocalZone(
      (time) => Duration(
        hours: time.isBefore(DateTime.utc(2027, 3, 28, 1)) ? -2 : -1,
      ),
    );
    now = DateTime.utc(2027, 3, 26, 12);
    final holder = await show(tester);
    await tester.tap(dayOf('2027-03-27'));
    await type(tester, '23:30');
    await tester.testTextInput.receiveAction(TextInputAction.done);
    await tester.pumpAndSettle();
    expect(find.text('23:30 becomes 2027-03-28 0:30'), findsOneWidget);
    expect(holder.value!.toUtc(), DateTime.utc(2027, 3, 28, 1, 30));
    // "00:30" beside the ring on Saturday would be a day too early.
    expect(field(tester), '23:30');
    expect(
      tester.getSemantics(dayOf('2027-03-27')),
      isSemantics(isSelected: true),
    );
  });

  testWidgets('of a time that is there twice the first one counts', (
    tester,
  ) async {
    now = DateTime.utc(2027, 10, 30, 10);
    final holder = await show(tester, value: berlin(2027, 10, 31, 9));
    await tester.enterText(find.byType(EditableText), '2');
    await tester.pump();
    expect(find.textContaining('twice'), findsNothing, reason: 'may be 21');
    await type(tester, '2:30');
    expect(find.text('2:30 is there twice'), findsOneWidget);
    expect(holder.value!.toUtc(), DateTime.utc(2027, 10, 31, 0, 30));
  });

  testWidgets('a moment from outside stays exactly as it is', (tester) async {
    now = DateTime.utc(2027, 10, 30, 10);
    // The second 2:30, and some seconds more, as a server counts.
    final second = DateTime.utc(2027, 10, 31, 1, 30, 12);
    final holder = await show(tester, value: second);
    expect(field(tester), '02:30');
    await tester.tap(find.byType(EditableText));
    await tester.pumpAndSettle();
    await tester.testTextInput.receiveAction(TextInputAction.done);
    await tester.pumpAndSettle();
    expect(holder.said, isEmpty);
    expect(holder.submitted, [second]);
    expect(holder.value, second);
  });

  testWidgets('takes another moment from outside', (tester) async {
    final holder = await show(tester, value: berlin(2026, 12, 28, 9));
    holder.value = berlin(2027, 1, 4, 9, 1);
    tester.state<_BelowState>(find.byType(_Below)).refresh();
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    expect(field(tester), '09:01');
    expect(find.text('2027-1'), findsOneWidget);
    expect(holder.said, isEmpty);
  });

  testWidgets('the halves of a day have their own switch', (tester) async {
    final holder = await show(
      tester,
      value: berlin(2026, 12, 28, 9),
      hasHalves: true,
    );
    expect(field(tester), '9:00');
    await tester.tap(find.text('PM'));
    await tester.pumpAndSettle();
    expect(holder.value, berlin(2026, 12, 28, 21));
    // It holds for what is typed next.
    await type(tester, '3:30');
    expect(holder.value, berlin(2026, 12, 28, 15, 30));
    // What says it itself wins, and turns the switch.
    await type(tester, '10:15 am');
    expect(holder.value, berlin(2026, 12, 28, 10, 15));
    await tester.testTextInput.receiveAction(TextInputAction.done);
    await tester.pumpAndSettle();
    expect(field(tester), '10:15');
    await type(tester, '12');
    expect(holder.value, berlin(2026, 12, 28, 0));
    await type(tester, '2');
    await type(tester, '21:15');
    expect(holder.value, berlin(2026, 12, 28, 21, 15));
  });

  testWidgets('nothing moves under a finger, whatever is said', (tester) async {
    _tooEarly = (_) => 'Too early, and that on several lines ' * 4;
    now = DateTime.utc(2027, 3, 27, 10);
    await show(tester, most: const Duration(days: 20));
    final next = find.bySemanticsLabel('Later');
    final before = tester.getRect(next);
    void check(String what) =>
        expect(tester.getRect(next), before, reason: what);
    await type(tester, '9:');
    expect(warning(tester), 'Not a time');
    check('unreadable');
    await type(tester, '9:00');
    expect(warning(tester), startsWith('Too early'));
    check('too early');
    // The room is that of the longest text, and no more.
    expect(
      tester.getRect(find.byType(AppDateTimeField)).bottom,
      tester.getRect(find.textContaining('Too early')).bottom,
    );
    await type(tester, '2:30');
    await tester.tap(dayOf('2027-03-28'));
    await tester.pumpAndSettle();
    expect(find.textContaining('becomes'), findsOneWidget);
    check('missing');
    await tester.tap(next);
    await tester.pumpAndSettle();
    expect(find.text('2027-4'), findsOneWidget);
    check('the last month');
  });

  testWidgets(
    'above the keyboard what is said about a time can be read',
    variant: TargetPlatformVariant.only(TargetPlatform.iOS),
    (tester) async {
      tester.view
        ..devicePixelRatio = 1
        ..physicalSize = const Size(346, 300);
      addTearDown(tester.view.reset);
      await show(tester);
      await tester.ensureVisible(find.byType(EditableText));
      await tester.tap(find.byType(EditableText));
      await tester.pumpAndSettle();
      await type(tester, '9:');
      expect(tester.getRect(find.text('Not a time')).bottom, lessThan(301));
    },
  );

  testWidgets('the week begins where it should', (tester) async {
    Future<void> check(int first, String head, String day) async {
      await tester.pumpWidget(const SizedBox());
      await show(tester, value: berlin(2026, 12, 28, 9), firstWeekday: first);
      expect(
        tester.getCenter(find.text(head)).dx,
        closeTo(tester.getCenter(dayOf(day)).dx, 0.5),
      );
      final columns = [
        for (var i = 1; i <= 7; i++) tester.getCenter(find.text('W$i')).dx,
      ];
      expect(columns.reduce((a, b) => a < b ? a : b), columns[first - 1]);
    }

    await check(DateTime.monday, 'W5', '2026-12-25');
    await check(DateTime.sunday, 'W7', '2026-12-27');
    await check(DateTime.saturday, 'W6', '2026-12-26');
  });

  testWidgets(
    'days are large enough for fingers',
    variant: const TargetPlatformVariant({
      TargetPlatform.iOS,
      TargetPlatform.android,
    }),
    (tester) async {
      final semantics = tester.ensureSemantics();
      for (final hasHalves in [true, false]) {
        await show(
          tester,
          value: berlin(2026, 12, 28, 9),
          hasHalves: hasHalves,
        );
        await expectLater(tester, meetsGuideline(iOSTapTargetGuideline));
        final size = tester.getSize(dayOf('2026-12-29'));
        expect(size.width, greaterThanOrEqualTo(AppControlSizes.touch));
        expect(size.height, greaterThanOrEqualTo(AppControlSizes.touch));
      }
      semantics.dispose();
    },
  );

  testWidgets('with reduced motion a month is there at once', (tester) async {
    await show(
      tester,
      value: berlin(2026, 12, 28, 9),
      settings: const AppearanceSettings(reduceMotion: true),
    );
    await tester.tap(find.bySemanticsLabel('Later'));
    await tester.pump();
    await tester.pump();
    final fade = tester.widget<Opacity>(
      find
          .ancestor(of: dayOf('2027-01-05'), matching: find.byType(Opacity))
          .last,
    );
    expect(fade.opacity, 1);
  });

  for (final brightness in Brightness.values) {
    testWidgets('holds large text, ${brightness.name}', (tester) async {
      for (final direction in TextDirection.values) {
        for (final scale in [1.3, 2.0]) {
          await tester.pumpWidget(const SizedBox());
          await show(
            tester,
            value: berlin(2026, 12, 28, 9),
            hasHalves: true,
            direction: direction,
            settings: AppearanceSettings(
              brightness: brightness,
              textScale: scale,
            ),
          );
          expect(tester.takeException(), isNull);
        }
      }
    });
  }
}
