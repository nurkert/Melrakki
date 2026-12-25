// SPDX-License-Identifier: AGPL-3.0-or-later
import 'dart:math' as math;

import 'package:app_core/app_core.dart';
import 'package:app_ui/app_ui.dart';
import 'package:flutter/widgets.dart';

import '../../l10n/generated/app_localizations.dart';
import '../place/place_texts.dart';
import '../shared/chat_texts.dart';

/// What stands in the bubble of a [message] with a [place]. It asks nobody for
/// anything: neither for a map nor for a preview that the sender names.
AppBubbleMedia placeMedia(
  Message message,
  PlaceContent place, {
  required DateTime now,
  required List<TextRange> found,
  required VoidCallback onOpen,
}) => AppBubbleMedia(
  speaks: true,
  fades: true,
  width: (widest) => math.min(widest, AppPlaceCard.width),
  builder: (context, _) {
    final texts = AppLocalizations.of(context);
    return AppPlaceCard(
      coordinates: texts.placeCoordinates(place.point),
      text: [
        place.isOwnPlace ? texts.contentPlace : texts.placeOther,
        ?texts.placeAccuracy(place.point),
        if (timeOfPlace(message, place) case final time?)
          texts.placeAsOf(texts.moment(context, time, now)),
      ].join(' · '),
      name: place.description,
      found: found,
      onAccent: message.isMine,
      openLabel: texts.placeOpen,
      onOpen: onOpen,
    );
  },
);

/// When somebody was where they say, if that is not about when they wrote.
/// Otherwise the time of the message says it. Of any other place it says
/// nothing.
DateTime? timeOfPlace(Message message, PlaceContent place) =>
    switch (place.time) {
      final time?
          when place.isOwnPlace &&
              message.time.difference(time).abs() >= _noticeable =>
        time,
      _ => null,
    };

const _noticeable = Duration(minutes: 5);
