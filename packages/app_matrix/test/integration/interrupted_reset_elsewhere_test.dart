// SPDX-License-Identifier: AGPL-3.0-or-later
@Timeout(Duration(minutes: 5))
library;

import 'package:flutter_test/flutter_test.dart';

import '../support/homeserver.dart';
import '../support/interrupted_identity.dart';
import '../support/test_accounts.dart';

void main() {
  if (homeserver == null) {
    test('Synapse', () {}, skip: 'HOMESERVER is not set');
    return;
  }
  testInterrupted('elsewhere', TestAccounts());
}
