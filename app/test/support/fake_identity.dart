// SPDX-License-Identifier: AGPL-3.0-or-later
import 'dart:async';

import 'package:app_core/app_core.dart';

const testRecoveryKey =
    'EsTc 5rr1 4rDH 1xYz 9kLm 8pQr 7sTu 6vWx 5aBc 4dEf 3gHj 2kMn';

const allDone = IdentityStatus(
  state: IdentityState.confirmed,
  backup: BackupState.active,
  takesKey: true,
  hasSecrets: true,
);

/// An identity without a server. Everything it answers can be set.
final class FakeIdentity implements OwnIdentity {
  IdentityStatus _status = allDone;
  final _statuses = StreamController<IdentityStatus>.broadcast();
  final _requests = StreamController<IdentityComparison>.broadcast();
  final calls = <String>[];

  /// What the next call fails with.
  AccountFailure? failure;

  /// What the next set-up fails with in the middle, and what is left then.
  (AccountFailure, IdentityStatus)? interruption;

  /// Asked for before a change is made, as by a server that wants it.
  ApprovalRequest? approval;

  /// What a device is left as when its sign-out fails.
  OwnDevice? left;
  String? approved;
  PersonIdentity? person;
  FakeComparison comparison = FakeComparison();
  List<OwnDevice> known = [];

  @override
  IdentityStatus get status => _status;
  set status(IdentityStatus value) => _statuses.add(_status = value);

  @override
  Stream<IdentityStatus> get statuses => _statuses.stream;

  @override
  Stream<IdentityComparison> get requests => _requests.stream;
  void ask(FakeComparison comparison) => _requests.add(comparison);

  void _call(String name) {
    calls.add(name);
    final now = failure;
    failure = null;
    if (now != null) throw AccountException(now);
  }

  Future<void> _approve(Approve approve) async {
    if (approval case final request?) {
      approved = await approve(request);
      if (approved == null) {
        throw const AccountException(AccountFailure.cancelled);
      }
    }
  }

  @override
  Future<void> refresh() async => _call('refresh');

  @override
  Future<IdentitySetup> begin({bool replace = false}) async {
    _call('begin $replace');
    return FakeSetup(this);
  }

  @override
  Future<void> forgetShownKey() async {
    if (status.shownKey != ShownKey.worthless) return;
    calls.add('forgetShownKey');
    status = status.copyWith(shownKey: ShownKey.none);
  }

  @override
  Future<void> confirmWithKey(String keyOrPassphrase) async {
    _call('confirmWithKey $keyOrPassphrase');
    status = allDone;
  }

  @override
  Future<void> renewBackup(String keyOrPassphrase) async {
    _call('renewBackup $keyOrPassphrase');
    status = allDone;
  }

  @override
  Future<IdentityComparison> compareDevice([String? deviceId]) async {
    _call('compareDevice $deviceId');
    return comparison;
  }

  @override
  PersonIdentity? personIn(String chatId) => person;

  @override
  Future<IdentityComparison> comparePerson(String chatId) async {
    _call('comparePerson $chatId');
    return comparison;
  }

  @override
  Future<List<OwnDevice>> devices() async {
    _call('devices');
    return known;
  }

  @override
  Future<void> setOwner(String id, {required bool isMine}) async {
    _call('setOwner $id $isMine');
    known = [
      for (final device in known)
        device.id != id
            ? device
            : OwnDevice(
                id: id,
                name: device.name,
                lastUse: device.lastUse,
                isThis: device.isThis,
                isConfirmed: device.isConfirmed,
                canCompare: device.canCompare,
                isFull: isMine,
                asksOwner: !isMine,
              ),
    ];
  }

  @override
  Future<void> signOutDevice(String id, {required Approve approve}) async {
    _call('signOutDevice $id');
    try {
      await _approve(approve);
    } catch (_) {
      if (left case final left?) {
        known = [for (final device in known) device.id == id ? left : device];
      }
      rethrow;
    }
    known = [
      for (final device in known)
        if (device.id != id) device,
    ];
  }

  Future<void> close() async {
    await _statuses.close();
    await _requests.close();
  }
}

final class FakeSetup implements IdentitySetup {
  FakeSetup(this._identity);

  final FakeIdentity _identity;

  @override
  bool isOver = false;

  @override
  String get recoveryKey => isOver
      ? throw const AccountException(AccountFailure.wrongState)
      : testRecoveryKey;

  @override
  Future<void> finish(String written, {required Approve approve}) async {
    // What fails here has changed nothing, as offline.
    _identity._call('finish $written');
    try {
      await _identity._approve(approve);
      if (_identity.interruption case (final failure, final left)?) {
        _identity.status = left;
        throw AccountException(failure);
      }
      _identity.status = allDone;
    } on AccountException {
      _identity.status = _identity.interruption == null
          ? _identity.status.copyWith(shownKey: ShownKey.worthless)
          : _identity.status;
      rethrow;
    } finally {
      isOver = true;
    }
  }

  @override
  void cancel() {
    if (isOver) return;
    isOver = true;
    _identity.calls.add('cancel');
  }
}

final class FakeComparison implements IdentityComparison {
  FakeComparison({
    this.userId = '@anna:example.org',
    this.isOwnDevice = true,
    this.asksOwner = false,
    this._state = ComparisonState.waiting,
    this.numbers = const [],
    this.pictures = const [
      (index: 0, symbol: '🐶'),
      (index: 34, symbol: '🔧'),
      (index: 11, symbol: '🐢'),
      (index: 35, symbol: '🎅'),
      (index: 25, symbol: '🍓'),
      (index: 63, symbol: '📌'),
      (index: 41, symbol: '💡'),
    ],
  });

  @override
  final String userId;
  @override
  final bool isOwnDevice;
  @override
  final List<int> numbers;
  @override
  final List<ComparisonPicture> pictures;
  ComparisonState _state;
  final _states = StreamController<ComparisonState>.broadcast();
  final calls = <String>[];

  @override
  bool asksOwner;

  /// What the next answer about the owner fails with.
  AccountFailure? failure;

  @override
  Future<void> setOwner({required bool isMine}) async {
    if (failure case final now?) {
      failure = null;
      throw AccountException(now);
    }
    calls.add('setOwner $isMine');
    asksOwner = false;
  }

  @override
  String? get deviceId => 'OTHER';

  @override
  String get deviceName => 'Work computer';

  @override
  ComparisonState get state => _state;
  set state(ComparisonState value) => _states.add(_state = value);

  @override
  Stream<ComparisonState> get states => _states.stream;

  @override
  Future<void> accept() async {
    calls.add('accept');
    state = ComparisonState.waiting;
  }

  @override
  Future<void> answer({required bool isSame}) async {
    calls.add('answer $isSame');
    state = isSame ? ComparisonState.checking : ComparisonState.mismatch;
  }

  @override
  Future<void> cancel() async => calls.add('cancel');
}
