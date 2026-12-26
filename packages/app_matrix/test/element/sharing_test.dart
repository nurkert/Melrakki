// SPDX-License-Identifier: AGPL-3.0-or-later
@Timeout(Duration(minutes: 6))
library;

import 'dart:convert';

import 'package:app_core/app_core.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:matrix/matrix.dart';

import '../support/element.dart';
import '../support/homeserver.dart';
import '../support/own_app.dart';
import '../support/sharing.dart';
import '../support/storage.dart';

const _chat = '!first:example.org';

/// What Element makes of an account that shares state between our devices:
/// sh tool/with_homeserver.sh sh tool/with_element.sh sh tool/check_element.sh
void main() {
  if (!isElementThere) {
    test('Element', () {}, skip: 'ELEMENT is not set');
    return;
  }
  setUpAll(loadLibrary);

  /// Whether Element goes on asking to verify this device, which it has just
  /// done. It always asks for a moment, longer on a busy computer. Now and then
  /// it never notices that it is done until it is loaded again, and that also
  /// without anything of ours.
  Future<bool> staysUnverified(ElementWeb element) async {
    Future<(bool, bool)> look() async {
      final hints = [
        for (final line in await element.notices(typePrefix))
          if (line.startsWith('alert: ')) line,
      ];
      const first = 'alert: Verify this device';
      return (hints.isNotEmpty, hints.any((hint) => hint.startsWith(first)));
    }

    try {
      return await eventually(
        'a hint other than to verify this device',
        () async => await look() == (true, false) ? false : null,
      );
    } on StateError {
      if (await look() == (true, true)) return true;
      rethrow;
    }
  }

  /// What Element shows at each step, for an account with or without sharing.
  /// Null if it [staysUnverified].
  Future<Map<String, List<String>>?> tryLive({required bool shares}) async {
    final name = await register('alice');
    final alice = await signedIn(name);
    final client = alice.sdkClient!;
    final recovery = await alice.createIdentity();
    final bob = await signedIn(await register('bob'));
    await bob.createIdentity();
    final chat = await alice.createChat([bob.identity!.userId]);
    await enter(bob.sdkClient!, RoomId(chat));

    Future<Map<String, Object?>> stored(String type) =>
        client.getAccountData(client.userID!, type);

    SharingDevice? device;
    SharingKey? key;
    if (shares) {
      key = await SharingKey.create(
        client,
        await SharingKey.unlock(client, recovery),
      );
      device = SharingDevice(client, key)..change(_chat, 'Grüße');
      addTearDown(device.close);
      await device.exchange();
      expect(device.fault, isNull);
    }

    var entry = shares ? await stored(sharedKeyType) : null;

    /// Our entries are as we left them, and still open.
    Future<void> isUntouched() async {
      if (!shares) return;
      expect(jsonEncode(await stored(sharedKeyType)), jsonEncode(entry));
      expect(
        (await stored('m.secret_storage.key.${key!.id}'))['mac'],
        isNotNull,
      );
      expect((await SharingKey.kept(client))!.bytes, key!.bytes);
      final state = await device!.readServer();
      expect(state.records[_chat]!.value, {'text': 'Grüße'});
    }

    final shown = <String, List<String>>{};
    final element = await ElementWeb.start();
    List<String> tidy(Iterable<String> lines) => [
      for (final line in lines)
        line.replaceAll(name, 'alice').replaceAll(RegExp('bob-[0-9]+'), 'bob'),
    ];
    Future<void> note(String step) async {
      // Hints come a moment later.
      await Future<void>.delayed(const Duration(seconds: 5));
      await element.look('${shares ? 'with' : 'without'}-$step');
      shown[step] = tidy(await element.notices(typePrefix));
      await isUntouched();
    }

    /// Everything that it would say at this step. Of its hints it shows only
    /// one at a time, in an order that is chance.
    Future<void> noteAll(String step) async {
      shown['hints, $step'] = [
        ...{...await element.putAwayHints()},
      ]..sort();
      shown['settings, $step'] = tidy(
        const LineSplitter().convert(await element.encryptionPage()),
      );
      // Every session has its own.
      final page = shown['settings, $step']!;
      for (final what in ['Session ID:', 'Session key:']) {
        page[page.indexOf(what) + 1] = 'something';
      }
      await isUntouched();
    }

    expect(await element.signIn(name), isTrue);
    await element.confirmWithKey(recovery);
    if (await staysUnverified(element)) return null;
    await note('signed in');
    await element.reload();
    await note('loaded again');

    final newKey = await element.changeRecoveryKey();
    await note('new recovery key');
    await noteAll('new recovery key');
    if (shares) {
      // A new device cannot open our key with it, until one that has it stores
      // it again.
      await eventually(
        'the new recovery key',
        () async =>
            client.encryption!.ssss.defaultKeyId !=
                (entry!['encrypted']! as Map).keys.single
            ? true
            : null,
      );
      final opened = await SharingKey.unlock(client, newKey);
      expect(await SharingKey.read(client, opened), isNull);
      await key!.storeFor(client, opened);
      entry = await stored(sharedKeyType);
    }
    // In both cases, because Element tells of new devices.
    final tablet = await signedIn(name);
    await tablet.ownIdentity.reaches(IdentityState.unconfirmed);
    await tablet.ownIdentity.confirmWithKey(newKey);
    if (shares) {
      final there = tablet.sdkClient!;
      final read = await eventually(
        'the key',
        () async =>
            SharingKey.read(there, await SharingKey.unlock(there, newKey)),
      );
      expect(read.bytes, key!.bytes);
    }
    // Else it is chance whether it calls the tablet new after the reset.
    await element.reload();
    await note('key stored again');
    await noteAll('key stored again');

    await element.resetIdentity();
    await note('reset');
    // Which of its hints comes first after a reset is chance, also without
    // anything of ours. So all of them count, and not the one on top.
    shown['reset']!.removeWhere(
      (line) => line.startsWith(RegExp('alert: |heading: ')),
    );
    await noteAll('reset');
    expect(shown['hints, reset'], isNotEmpty);
    await note('hints put away');
    if (shares) await alice.ownIdentity.reaches(IdentityState.changed);
    return shown;
  }

  /// With a new account if it was the chance of Element. If it were our doing it
  /// would be so each time.
  Future<Map<String, List<String>>> live({required bool shares}) async {
    for (var i = 0; i < 3; i++) {
      if (await tryLive(shares: shares) case final shown?) return shown;
      // ignore: avoid_print
      print('Element stays unverified, ${shares ? 'with' : 'without'} sharing');
    }
    fail('Element stays unverified each time, with sharing: $shares');
  }

  test('Element shows the same with and without shared state', () async {
    final without = await live(shares: false);
    final withIt = await live(shares: true);
    // What docs/prototypes/12 says.
    // ignore: avoid_print
    print(const JsonEncoder.withIndent(' ').convert(without));
    expect(withIt, without);
    expect('$withIt', isNot(contains('shows ')));
  });
}
