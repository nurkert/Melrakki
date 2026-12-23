// SPDX-License-Identifier: AGPL-3.0-or-later
import 'package:app_core/app_core.dart';
import 'package:flutter_test/flutter_test.dart';

Matcher failsWith(AccountFailure failure) => throwsA(
  isA<AccountException>().having((e) => e.failure, 'failure', failure),
);

/// Refused, and it is known why.
Matcher failsBecause(RefusalReason reason) => throwsA(
  isA<AccountException>()
      .having((e) => e.failure, 'failure', AccountFailure.refused)
      .having((e) => e.reason, 'reason', reason),
);
