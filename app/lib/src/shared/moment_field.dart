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
        skipped: (wish, becomes, {required isNextDay}) => texts.momentSkipped(
          clock(wish),
          isNextDay ? when(becomes) : clock(zone.read(becomes).$2),
        ),
        twice: (time) => texts.momentTwice(clock(time)),
      ),
    );
  }
}

/// The day on which a week begins, from 1, a Monday, to 7. The app knows its
/// [language] only, so the region comes from the [device]: from its first
/// locale in that language, or from its first one, because somebody in Paris
/// who reads English still lives in Paris.
@visibleForTesting
int firstWeekday(String language, List<Locale> device) {
  final code = Locale(language.split('_').first).languageCode;
  final region =
      (device.where((locale) => locale.languageCode == code).firstOrNull ??
              device.firstOrNull)
          ?.countryCode;
  if (region == null || region.isEmpty) {
    return DateFormat.EEEE(language).dateSymbols.FIRSTDAYOFWEEK + 1;
  }
  return _sunday.contains(region)
      ? DateTime.sunday
      : _saturday.contains(region)
      ? DateTime.saturday
      : region == 'MV'
      ? DateTime.friday
      : DateTime.monday;
}

/// From the week data of the Unicode CLDR, as macOS 27 has it. intl knows only
/// some regions, and not those where a language is foreign.
final _sunday =
    'AG AS BD BR BS BT BW BZ CA CN CO DM DO ET GT GU HK HN ID IL IN IS JM JO '
            'JP KE KH KR LA MH MM MO MT MX MZ NI NP PA PE PH PK PR PT PY SA SG '
            'SV TH TT TW UM US VE VI WS YE ZA ZW'
        .split(' ')
        .toSet();
final _saturday = 'AF BH DJ EG IQ IR KW LY OM QA SD SY'.split(' ').toSet();
