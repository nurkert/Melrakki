// SPDX-License-Identifier: AGPL-3.0-or-later
import 'package:app_core/app_core.dart';

import '../../l10n/generated/app_localizations.dart';

extension PollTexts on AppLocalizations {
  /// Why a poll cannot be changed.
  String pollBarrierOf(PollBarrier barrier) => switch (barrier) {
    PollBarrier.voted => pollBarrierVoted,
    PollBarrier.ended => pollBarrierEnded,
    PollBarrier.unknown => pollBarrierUnknown,
  };
}
