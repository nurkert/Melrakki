// SPDX-License-Identifier: AGPL-3.0-or-later
import 'dart:async';

import 'package:app_core/app_core.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';

import '../controls/app_button.dart';
import '../controls/app_pressable.dart';
import '../controls/app_segmented.dart';
import '../icons/app_icon.dart';
import '../icons/icons.g.dart';
import '../theme/app_theme.dart';
import '../tokens.g.dart';
import 'app_text_field.dart';
import 'app_text_input.dart';

/// Texts of an [AppDateTimeField], in the language and the habits of the user.
typedef AppDateTimeTexts = ({
  /// Read aloud for the month.
  String day,

  /// The name of the field for the time.
  String time,
  String earlierMonth,
  String laterMonth,

  /// The name of a month with its year.
  String Function(CalendarDay month) month,

  /// Short, for the head of a column. From 1, a Monday, to 7.
  String Function(int weekday) weekday,

  /// A day as it is read aloud.
  String Function(
    CalendarDay day, {
    required bool isPossible,
    required bool isToday,
  })
  spokenDay,

  /// A time as it stands in the field, without the half of the day.
  String Function(ClockTime clock) clock,

  /// The names of the two halves of a day. Null where people count to 24.
  ({String morning, String afternoon})? halves,

  /// Asks for a time and shows one. It stands quietly below the field, and is
  /// a warning below what cannot be read.
  String unreadable,
  String Function(DateTime earliest) tooEarly,
  String Function(DateTime latest) tooLate,

  /// Of the time that does not exist on that day, and the moment it becomes,
  /// which in some zones lies on the next day.
  String Function(ClockTime wish, DateTime becomes, {required bool isNextDay})
  skipped,

  /// Of the time that is there two times. The first one counts.
  String Function(ClockTime clock) twice,
});

enum _Reason { unreadable, tooEarly, tooLate }

typedef _Problem = ({_Reason reason, String text});

/// A moment ahead: a month to choose the day from, and the time as text.
///
/// The arrow keys, Page Up and Page Down, Home and End move through the days
/// and choose the one they reach, so that nobody confirms another day than the
/// one with the ring.
///
/// What stands there and what [onChanged] said last are the same within a
/// second, also when time passes, the clock is set or the zone changes. Whoever
/// acts on the value still compares it with the clock at that moment.
class AppDateTimeField extends StatefulWidget {
  const AppDateTimeField({
    super.key,
    required this.value,
    required this.onChanged,
    required this.now,
    required this.least,
    required this.most,
    required this.firstWeekday,
    required this.texts,
    this.limit,
    this.onSubmitted,
    this.zone = LocalZone.system,
  }) : assert(least < most),
       assert(firstWeekday >= 1 && firstWeekday <= 7);

  /// Null begins with the first possible day and no time.
  final DateTime? value;

  /// Null while what stands there is no possible time, also when it stops
  /// being one because time passes.
  final ValueChanged<DateTime?> onChanged;

  /// The clock that counts, which need not be the one of this device.
  final DateTime Function() now;

  /// How far ahead it has to be, and can be at most.
  final Duration least;
  final Duration most;

  /// From 1, a Monday, to 7.
  final int firstWeekday;
  final AppDateTimeTexts texts;

  /// Why it ends where it does. Always there, or the days and the arrows would
  /// move when it comes with the last month.
  final String? limit;

  /// After Enter in the field, if the time is possible.
  final ValueChanged<DateTime>? onSubmitted;
  final LocalZone zone;

  @override
  State<AppDateTimeField> createState() => _AppDateTimeFieldState();
}

class _AppDateTimeFieldState extends State<AppDateTimeField>
    with SingleTickerProviderStateMixin, WidgetsBindingObserver {
  static const _cells = 6 * DateTime.daysPerWeek;

  static double get _rowHeight => isTouchPlatform ? AppControlSizes.touch : 38;

  final _text = TextEditingController();
  final _time = FocusNode();
  final _block = GlobalKey();
  final _message = GlobalKey();
  final _days = [for (var i = 0; i < _cells; i++) FocusNode()];
  final _earlier = FocusNode(canRequestFocus: false, skipTraversal: true);
  final _later = FocusNode(canRequestFocus: false, skipTraversal: true);

  /// The new month comes in from the side it lies on.
  late final _turn = AnimationController(vsync: this, value: 1);
  int _side = 1;

  late CalendarDay _day;
  late CalendarDay _month;

  /// What was typed. It stays while the day changes, also over a day that does
  /// not have it. Null if it cannot be read.
  ClockTime? _wish;

  /// What an hour up to 12 means. Follows the time once somebody is done.
  bool _isAfternoon = false;

  /// A moment from outside, exactly, until somebody changes it.
  DateTime? _given;
  DateTime? _reported;

  /// Whether a problem is said. Not while somebody is still typing.
  bool _isChecked = false;

  /// The problem as it was read aloud. The time it names moves on with every
  /// minute, and nobody wants to hear that each time.
  _Problem? _told;

  /// Where the keyboard is going, until the next frame.
  CalendarDay? _cursor;
  Timer? _pause;
  Timer? _revealing;
  Timer? _second;

  /// What depends on the clock and the zone, as it was drawn last.
  late Object _drawn;

  @override
  void initState() {
    super.initState();
    _reported = widget.value;
    if (widget.value case final value?) {
      _take(value);
    } else {
      _day = _firstDay;
      _month = _day.monthStart;
    }
    _time.addListener(_onFocus);
    WidgetsBinding.instance.addObserver(this);
    _drawn = _surroundings;
    _second = Timer.periodic(const Duration(seconds: 1), (_) => _look());
    // It may have passed before this was opened.
    _afterFrame(_report);
  }

  @override
  void didUpdateWidget(AppDateTimeField old) {
    super.didUpdateWidget(old);
    if (widget.value case final value?
        when value != old.value && value != _reported) {
      _reported = value;
      _take(value);
    } else if ((widget.texts.halves == null) != (old.texts.halves == null)) {
      // "9:00" in the afternoon would now read as the morning.
      _write();
    }
    _afterFrame(() {
      _look();
      _report();
    });
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _pause?.cancel();
    _revealing?.cancel();
    _second?.cancel();
    _turn.dispose();
    _text.dispose();
    for (final node in [_time, _earlier, _later, ..._days]) {
      node.dispose();
    }
    super.dispose();
  }

  void _afterFrame(VoidCallback act) =>
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) act();
      });

  /// Whole minutes, because nobody can type more.
  static const _step = Duration.millisecondsPerMinute;

  DateTime get _earliest {
    final at = widget.now().add(widget.least).millisecondsSinceEpoch;
    return DateTime.fromMillisecondsSinceEpoch((at / _step).ceil() * _step);
  }

  DateTime get _latest {
    final at = widget.now().add(widget.most).millisecondsSinceEpoch;
    return DateTime.fromMillisecondsSinceEpoch(at ~/ _step * _step);
  }

  CalendarDay get _firstDay => widget.zone.read(_earliest).$1;
  CalendarDay get _lastDay => widget.zone.read(_latest).$1;

  /// What stands there now, possible or not.
  ({DateTime time, WallCase kind})? get _moment => switch ((_given, _wish)) {
    (final given?, _) => (time: given, kind: WallCase.once),
    (_, final wish?) => widget.zone.find(_day, wish),
    _ => null,
  };

  _Problem? get _problem {
    final texts = widget.texts;
    final moment = _moment;
    if (moment == null) {
      return (reason: _Reason.unreadable, text: texts.unreadable);
    }
    final (earliest, latest) = (_earliest, _latest);
    if (moment.time.isBefore(earliest)) {
      return (reason: _Reason.tooEarly, text: texts.tooEarly(earliest));
    }
    // Of a moment from outside the seconds do not count.
    return moment.time.difference(latest).inMinutes > 0
        ? (reason: _Reason.tooLate, text: texts.tooLate(latest))
        : null;
  }

  void _take(DateTime value) {
    final (day, clock) = widget.zone.read(value);
    _given = value;
    _day = day;
    _month = _nearest(day).monthStart;
    _wish = clock;
    _isChecked = true;
    _pause?.cancel();
    _write();
  }

  /// The time in the usual form. A missing one shows what it becomes, but not
  /// beside a day on which that is not.
  void _write() {
    final moment = _moment;
    if (moment == null) return;
    final (day, at) = widget.zone.read(moment.time);
    final clock = day == _day ? at : _wish!;
    _isAfternoon = clock.hour >= 12;
    final text = widget.texts.clock(clock);
    if (text == _text.text) return;
    _text.value = TextEditingValue(
      text: text,
      selection: TextSelection.collapsed(offset: text.length),
    );
  }

  void _report() {
    final time = _problem == null ? _moment!.time : null;
    if (time == _reported) return;
    _reported = time;
    widget.onChanged(time);
  }

  Object get _surroundings {
    final now = widget.now();
    return (
      _earliest,
      _latest,
      widget.zone.read(now).$1,
      widget.zone.offsetAt(now),
      switch (_moment) {
        (:final time, kind: _) => widget.zone.read(time),
        null => null,
      },
    );
  }

  /// Time passes while somebody thinks, a clock is set, or the device comes to
  /// another zone.
  void _look() {
    if (_given case final given?
        when widget.zone.read(given) != (_day, _wish)) {
      // The moment stays, and the clocks there show another time for it. What
      // was typed is the other way around: the text stays and means the time
      // of the new zone.
      _take(given);
    }
    final surroundings = _surroundings;
    if (surroundings == _drawn) return;
    _drawn = surroundings;
    final cell = _days.indexWhere((node) => node.hasFocus);
    final keys = cell < 0 ? null : _firstCell.addDays(cell);
    final month = _month;
    setState(() {
      // A month that is over cannot be left by its arrows.
      final (first, last) = (_firstDay.monthStart, _lastDay.monthStart);
      if (_month < first) _month = first;
      if (_month > last) _month = last;
    });
    _report();
    // A day that is over gives the keyboard to the first one that is left.
    if (keys != null && (month != _month || !_isPossible(keys))) {
      _moveKeys(_stop);
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    // The timer stood still while the device slept.
    if (state == AppLifecycleState.resumed) _look();
  }

  @override
  void didChangeMetrics() => _reveal();

  /// Above the keyboard of a phone, what is said about the time counts as much
  /// as the time. The field itself moves its mark into view first, and only
  /// that.
  void _reveal() {
    _revealing?.cancel();
    _revealing = Timer(AppDurations.press, () {
      final block = _block.currentContext?.findRenderObject();
      final message = _message.currentContext?.findRenderObject();
      if (!_time.hasFocus || block is! RenderBox || message is! RenderBox) {
        return;
      }
      // Without the room that is kept below it.
      final end = message.localToGlobal(
        Offset(0, message.size.height),
        ancestor: block,
      );
      block.showOnScreen(
        rect: Offset.zero & Size(block.size.width, end.dy + _edge),
        duration: AppTheme.of(context).duration(AppDurations.fast),
        curve: Curves.easeOutCubic,
      );
    });
  }

  /// A dialog fades its content over this height.
  static const _edge = 22.0;

  void _onFocus() {
    if (!_time.hasFocus) return _finish(isLeft: true);
    // On a phone too, what is typed takes the place of what is there. A second
    // tap sets the mark within it.
    _afterFrame(() {
      if (!_time.hasFocus) return;
      _text.selection = TextSelection(
        baseOffset: 0,
        extentOffset: _text.text.length,
      );
    });
    _reveal();
  }

  void _finish({bool isLeft = false}) {
    _pause?.cancel();
    setState(() {
      // Whoever only passes by has done nothing wrong.
      _isChecked = !isLeft || _text.text.isNotEmpty;
      _write();
    });
    _reveal();
  }

  void _onTyped(String text) {
    _pause?.cancel();
    if (text.isNotEmpty) {
      _pause = Timer(AppDurations.hint, () {
        setState(() => _isChecked = true);
        _reveal();
      });
    }
    setState(() {
      _isChecked = false;
      _given = null;
      _wish = readClock(
        text,
        isAfternoon: widget.texts.halves == null ? null : _isAfternoon,
      );
    });
    _report();
  }

  void _onSubmitted(String _) {
    _finish();
    _report();
    if (_reported case final time?) widget.onSubmitted?.call(time);
  }

  void _onHalf(bool isAfternoon) {
    setState(() {
      _isAfternoon = isAfternoon;
      if (_wish case final wish?) {
        _given = null;
        _wish = (
          hour: wish.hour % 12 + (isAfternoon ? 12 : 0),
          minute: wish.minute,
        );
        _isChecked = true;
        _write();
      }
    });
    _report();
  }

  void _choose(CalendarDay day, {bool takesKeys = false}) {
    setState(() {
      if (day != _day) {
        _day = day;
        _given = null;
        if (_text.text.isNotEmpty) _isChecked = true;
        _write();
      }
      _show(day.monthStart);
    });
    _report();
    if (takesKeys) _moveKeys(day);
  }

  void _show(CalendarDay month) {
    if (month == _month) return;
    _side = month > _month ? 1 : -1;
    _month = month;
    _turn.duration = AppTheme.of(context).duration(AppDurations.fast);
    unawaited(_turn.forward(from: 0));
  }

  void _turnTo(CalendarDay month) {
    final hadKeys = _days.any((node) => node.hasFocus);
    final button = month > _month ? _later : _earlier;
    setState(() => _show(month));
    // The button that led to the end stops working, and the keyboard must not
    // get lost with it.
    final isLast =
        month == _firstDay.monthStart || month == _lastDay.monthStart;
    if (hadKeys || button.hasFocus && isLast) _moveKeys(_stop);
  }

  void _moveKeys(CalendarDay day) {
    _cursor = day;
    // Until then the day may have no place, or cannot take the keyboard.
    _afterFrame(() {
      if (_cursor != day) return;
      _cursor = null;
      // Another moment from outside may have led to another month.
      final cell = day.daysSince(_firstCell);
      if (cell >= 0 && cell < _cells) _days[cell].requestFocus();
    });
  }

  CalendarDay get _firstCell =>
      _month.addDays(-((_month.weekday - widget.firstWeekday) % 7));

  /// The possible day closest to [day].
  CalendarDay _nearest(CalendarDay day) {
    final (first, last) = (_firstDay, _lastDay);
    return day < first
        ? first
        : day > last
        ? last
        : day;
  }

  bool _isPossible(CalendarDay day) => !(day < _firstDay) && !(day > _lastDay);

  /// The one day at which the Tab key stops. Of the month that is shown, or
  /// the next arrow key would lead out of it again.
  CalendarDay get _stop {
    if (_isPossible(_day) && _day.monthStart == _month) return _day;
    return _month < _firstDay ? _firstDay : _month;
  }

  KeyEventResult _onKey(FocusNode node, KeyEvent event) {
    if (event is KeyUpEvent) return KeyEventResult.ignored;
    final keys = HardwareKeyboard.instance;
    if (keys.isControlPressed ||
        keys.isMetaPressed ||
        keys.isAltPressed ||
        keys.isShiftPressed) {
      return KeyEventResult.ignored;
    }
    final cell = _days.indexWhere((node) => node.hasFocus);
    if (cell < 0 && _cursor == null) return KeyEventResult.ignored;
    final from = _cursor ?? _firstCell.addDays(cell);
    final ahead = Directionality.of(context) == TextDirection.rtl ? -1 : 1;
    final column = (from.weekday - widget.firstWeekday) % 7;
    final to = switch (event.logicalKey) {
      LogicalKeyboardKey.arrowRight => from.addDays(ahead),
      LogicalKeyboardKey.arrowLeft => from.addDays(-ahead),
      LogicalKeyboardKey.arrowDown => from.addDays(7),
      LogicalKeyboardKey.arrowUp => from.addDays(-7),
      LogicalKeyboardKey.home => from.addDays(-column),
      LogicalKeyboardKey.end => from.addDays(6 - column),
      LogicalKeyboardKey.pageDown => from.addMonths(1),
      LogicalKeyboardKey.pageUp => from.addMonths(-1),
      _ => null,
    };
    if (to == null) return KeyEventResult.ignored;
    _choose(_nearest(to), takesKeys: true);
    return KeyEventResult.handled;
  }

  Widget _head(AppThemeData theme) {
    final texts = widget.texts;
    final (first, last) = (_firstDay.monthStart, _lastDay.monthStart);
    Widget button(FocusNode node, String label, int by) {
      final month = _month.addMonths(by);
      final isThere = !(month < first) && !(month > last);
      return Focus(
        focusNode: node,
        canRequestFocus: false,
        skipTraversal: true,
        child: AppIconButton(
          icon: AppIcon(
            by < 0 ? AppIcons.back : AppIcons.chevron,
            mirrored: true,
          ),
          label: label,
          touch: isTouchPlatform,
          onPressed: isThere ? () => _turnTo(month) : null,
        ),
      );
    }

    return Row(
      children: [
        Expanded(
          child: Padding(
            padding: const EdgeInsetsDirectional.only(start: 14),
            child: Semantics(
              header: true,
              liveRegion: true,
              // One line of the same height for every month, or the days and the
              // arrows would move with the length of its name.
              child: SizedBox(
                height: MediaQuery.textScalerOf(context)
                    .scale(AppTextSizes.title * 1.5),
                child: FittedBox(
                  fit: BoxFit.scaleDown,
                  alignment: AlignmentDirectional.centerStart,
                  child: Text(
                    texts.month(_month),
                    style: theme.text(
                      AppTextSizes.title,
                      weight: FontWeight.w600,
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
        button(_earlier, texts.earlierMonth, -1),
        const SizedBox(width: 4),
        button(_later, texts.laterMonth, 1),
      ],
    );
  }

  Widget _cell(AppThemeData theme, int index, CalendarDay today) {
    final colors = theme.colors;
    final day = _firstCell.addDays(index);
    final isPossible = _isPossible(day);
    final isChosen = day == _day;
    final isToday = day == today;
    final color = isChosen
        ? colors.onAccent
        : day.monthStart == _month
        ? colors.text
        : colors.textMuted;
    _days[index].skipTraversal = day != _stop;
    return AppPressable(
      focusNode: _days[index],
      label: widget.texts.spokenDay(
        day,
        isPossible: isPossible,
        isToday: isToday,
      ),
      selected: isChosen,
      minSize: _rowHeight,
      onPressed: isPossible ? () => _choose(day) : null,
      builder: (context, state) => Container(
        width: isTouchPlatform ? 40 : 34,
        height: isTouchPlatform ? 40 : 34,
        decoration: BoxDecoration(
          color: isChosen
              ? colors.accent
              : state.hovered || state.pressed
              ? colors.hover
              : null,
          shape: BoxShape.circle,
        ),
        child: Stack(
          alignment: Alignment.center,
          children: [
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 4),
              child: FittedBox(
                fit: BoxFit.scaleDown,
                child: Text(
                  '${day.day}',
                  style: theme.text(
                    AppTextSizes.body,
                    // Weight and ground change too: colour is not the only cue.
                    weight: isChosen ? FontWeight.w700 : FontWeight.w500,
                    color: color,
                  ),
                ),
              ),
            ),
            if (isToday)
              Positioned(
                bottom: 3,
                child: Container(
                  width: 4,
                  height: 4,
                  decoration: BoxDecoration(
                    color: color,
                    shape: BoxShape.circle,
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }

  Widget _grid(AppThemeData theme) {
    final today = widget.zone.read(widget.now()).$1;
    Widget row(Widget Function(int column) cell) => Row(
      children: [
        for (var column = 0; column < DateTime.daysPerWeek; column++)
          Expanded(child: cell(column)),
      ],
    );
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: [
        // Every day is read with its weekday.
        ExcludeSemantics(
          child: Padding(
            padding: const EdgeInsets.symmetric(vertical: 6),
            child: row(
              (column) => Padding(
                padding: const EdgeInsets.symmetric(horizontal: 3),
                child: FittedBox(
                  fit: BoxFit.scaleDown,
                  child: Text(
                    widget.texts.weekday(
                      (widget.firstWeekday - 1 + column) % 7 + 1,
                    ),
                    style: theme.text(
                      AppTextSizes.caption,
                      weight: FontWeight.w600,
                      color: theme.colors.textMuted,
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
        AnimatedBuilder(
          animation: _turn,
          builder: (context, child) => Opacity(
            opacity: _turn.value,
            child: FractionalTranslation(
              translation: Offset(
                (1 - Curves.easeOutCubic.transform(_turn.value)) *
                    0.04 *
                    (Directionality.of(context) == TextDirection.rtl
                        ? -_side
                        : _side),
                0,
              ),
              child: child,
            ),
          ),
          // Always six weeks, so that nothing below moves with the month.
          child: Column(
            children: [
              for (var week = 0; week < _cells ~/ DateTime.daysPerWeek; week++)
                SizedBox(
                  height: _rowHeight,
                  child: row(
                    (column) => _cell(
                      theme,
                      week * DateTime.daysPerWeek + column,
                      today,
                    ),
                  ),
                ),
            ],
          ),
        ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = AppTheme.of(context);
    final texts = widget.texts;
    final problem = _isChecked ? _problem : null;
    if (problem?.reason != _told?.reason) _told = problem;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: [
        Semantics(
          container: true,
          explicitChildNodes: true,
          label: texts.day,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            mainAxisSize: MainAxisSize.min,
            children: [
              _head(theme),
              Focus(
                canRequestFocus: false,
                skipTraversal: true,
                onKeyEvent: _onKey,
                child: _grid(theme),
              ),
              if (widget.limit case final limit?)
                Padding(
                  padding: const EdgeInsetsDirectional.fromSTEB(14, 6, 14, 0),
                  child: Text(
                    limit,
                    style: theme.text(
                      AppTextSizes.small,
                      color: theme.colors.textMuted,
                    ),
                  ),
                ),
            ],
          ),
        ),
        SizedBox(height: theme.space(16)),
        AppTextField(
          key: _block,
          label: texts.time,
          controller: _text,
          focusNode: _time,
          keyboardType: TextInputType.datetime,
          action: TextInputAction.done,
          error: problem?.text,
          onChanged: _onTyped,
          onSubmitted: _onSubmitted,
          beside: switch (texts.halves) {
            (:final morning, :final afternoon) => AppSegmented(
              options: {false: morning, true: afternoon},
              value: (_wish?.hour ?? (_isAfternoon ? 12 : 0)) >= 12,
              touch: isTouchPlatform,
              onChanged: _onHalf,
            ),
            null => null,
          },
          below: _below(problem),
        ),
      ],
    );
  }

  Widget _below(_Problem? problem) {
    final texts = widget.texts;
    final moment = _moment;
    // "2" may still become "21".
    final note = !_isChecked || problem != null
        ? null
        : switch ((moment?.kind, _wish)) {
            (WallCase.skipped, final wish?) => texts.skipped(
              wish,
              moment!.time,
              isNextDay: widget.zone.read(moment.time).$1 != _day,
            ),
            (WallCase.twice, final wish?) => texts.twice(wish),
            _ => null,
          };
    const sample = (hour: 22, minute: 30);
    return Stack(
      children: [
        // Whatever is said, by itself or after a press, nothing moves under
        // the finger that is on its way to a day.
        for (final text in [
          texts.unreadable,
          texts.tooEarly(_earliest),
          texts.tooLate(_latest),
          texts.skipped(sample, _latest, isNextDay: false),
          texts.twice(sample),
        ])
          AppFieldMessage.room(context, text),
        AppFieldMessage(
          key: _message,
          problem?.text ?? note ?? texts.unreadable,
          tone: problem != null
              ? AppFieldTone.warning
              : note != null
              ? AppFieldTone.note
              : AppFieldTone.hint,
          isNews: problem == null || problem.text == _told?.text,
        ),
      ],
    );
  }
}
