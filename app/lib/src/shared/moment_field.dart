// SPDX-License-Identifier: AGPL-3.0-or-later
import 'package:app_core/app_core.dart';
import 'package:app_ui/app_ui.dart';
import 'package:flutter/widgets.dart';
import 'package:intl/intl.dart';

import '../../l10n/generated/app_localizations.dart';
import 'chat_texts.dart';

/// Chooses a day and a time ahead, in the language of the app and the habits
/// of the device.
class MomentField extends StatelessWidget {
  const MomentField({
    super.key,
    required this.value,
    required this.onChanged,
    required this.now,
    required this.least,
    required this.most,
    this.limit,
    this.onSubmitted,
    this.zone = LocalZone.system,
  });

  /// See [AppDateTimeField].
  final DateTime? value;
  final ValueChanged<DateTime?> onChanged;
  final DateTime Function() now;
  final Duration least;
  final Duration most;
  final String? limit;
  final ValueChanged<DateTime>? onSubmitted;
  final LocalZone zone;

  @override
  Widget build(BuildContext context) {
    final texts = AppLocalizations.of(context);
    final locale = texts.localeName;
    final hasHalves = !texts.countsTo24(context);
    final symbols = DateFormat.EEEE(locale).dateSymbols;
    // A date format writes the numbers it gets, whatever the zone is.
    String clock(ClockTime clock, {bool isWhole = true}) =>
        (!hasHalves
                ? DateFormat.Hm(locale)
                : isWhole
                ? DateFormat.jm(locale)
                : DateFormat('h:mm', locale))
            .format(DateTime.utc(2000, 1, 1, clock.hour, clock.minute));
    String when(DateTime time) {
      final (day, at) = zone.read(time);
      return '${DateFormat.MMMEd(locale).format(day.asUtc)}, ${clock(at)}';
    }

    return AppDateTimeField(
      value: value,
      onChanged: onChanged,
      now: now,
      least: least,
      most: most,
      limit: limit,
      onSubmitted: onSubmitted,
      zone: zone,
      firstWeekday: firstWeekday(
        locale,
        View.of(context).platformDispatcher.locales,
      ),
      texts: (
        day: texts.momentDay,
        time: texts.momentTime,
        earlierMonth: texts.momentEarlierMonth,
        laterMonth: texts.momentLaterMonth,
        month: (month) => DateFormat.yMMMM(locale).format(month.asUtc),
        weekday: (weekday) => symbols.STANDALONESHORTWEEKDAYS[weekday % 7],
        spokenDay: (day, {required isPossible, required isToday}) {
          var name = DateFormat.yMMMMEEEEd(locale).format(day.asUtc);
          if (isToday) name = texts.momentToday(name);
          return isPossible ? name : texts.momentImpossible(name);
        },
        clock: (time) => clock(time, isWhole: false),
        halves: hasHalves
            ? (morning: symbols.AMPMS[0], afternoon: symbols.AMPMS[1])
            : null,
        unreadable: texts.momentUnreadable(clock((hour: 9, minute: 30))),
        tooEarly: (time) => texts.momentTooEarly(when(time)),
        tooLate: (time) => texts.momentTooLate(when(time)),
        skipped: (wish, becomes) =>
            texts.momentSkipped(clock(wish), clock(becomes)),
        twice: (time) => texts.momentTwice(clock(time)),
      ),
    );
  }
}

/// The day on which a week begins, from 1, a Monday, to 7. The app knows its
/// [language] only, so the region comes from the first of the [device]'s
/// locales in that language: in London a week begins on Monday, in New York on
/// Sunday. English in a region without a usual form of it, such as Germany,
/// means Monday, as ISO 8601 has it.
@visibleForTesting
int firstWeekday(String language, List<Locale> device) {
  final code = Locale(language.split('_').first).languageCode;
  final region = device
      .where((locale) => locale.languageCode == code)
      .firstOrNull
      ?.countryCode;
  final whole = region == null || region.isEmpty ? code : '${code}_$region';
  if (!DateFormat.localeExists(whole)) return DateTime.monday;
  return DateFormat.EEEE(whole).dateSymbols.FIRSTDAYOFWEEK + 1;
}
