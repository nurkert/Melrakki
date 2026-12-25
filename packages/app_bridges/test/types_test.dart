// SPDX-License-Identifier: AGPL-3.0-or-later
import 'package:app_bridges/app_bridges.dart';
import 'package:test/test.dart';

void main() {
  test('unknown fields stay hidden, others only where they are secret', () {
    expect(FieldKind.values.where((kind) => kind.isHidden), {
      FieldKind.password,
      FieldKind.token,
      FieldKind.unknown,
    });
  });

  test('a bot can never say that nobody answered', () {
    expect(FailReason.values.where((reason) => !reason.isFromBot), {
      FailReason.lost,
      FailReason.noAnswer,
      FailReason.unreachable,
      FailReason.chatNotSafe,
      FailReason.notUnderstood,
    });
  });

  test('a failure names its reason, not the text of the bridge', () {
    final failure = BridgeFailure(FailReason.expired, BridgeText('secret'));
    expect('$failure', 'BridgeFailure(expired)');
  });
}
