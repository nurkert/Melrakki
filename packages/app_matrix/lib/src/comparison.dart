// SPDX-License-Identifier: AGPL-3.0-or-later
import 'dart:async';

import 'package:app_core/app_core.dart';
import 'package:matrix/encryption.dart';
import 'package:matrix/matrix.dart';

import 'careful_encryption.dart';
import 'quiet.dart';

/// What a comparison has proven, and the device whose owner is to be asked for.
typedef ComparisonResult = ({bool isProven, DeviceKeys? asksAbout});

/// A comparison of the SDK. Its own word is not enough: it also calls one done
/// in which it skipped the key that matters. [_check] looks at what is proven.
final class MatrixComparison implements IdentityComparison {
  MatrixComparison(
    this._request, {
    required this.isOwnDevice,
    required this._check,
    required this._setOwner,
    required this._onEnded,
  }) {
    _request.onUpdate = _update;
    _limit = Timer(_longest, () => unawaited(cancel()));
    _update();
  }

  /// As the SDK, which looks at it only when something arrives.
  static const _longest = Duration(minutes: 10);

  /// How long the other side has to begin. It can also offer to scan a code,
  /// and would wait until its user chooses.
  static const _patience = Duration(seconds: 3);

  static const _mismatches = {
    'm.key_mismatch',
    'm.mismatched_sas',
    'm.mismatched_commitment',
  };

  final KeyVerification _request;
  final Future<ComparisonResult> Function(KeyVerification request) _check;
  final Future<void> Function(DeviceKeys device, {required bool isMine})
  _setOwner;
  final void Function(MatrixComparison) _onEnded;
  final _states = StreamController<ComparisonState>.broadcast();
  late final Timer _limit;
  Timer? _start;
  DeviceKeys? _asksAbout;

  @override
  final bool isOwnDevice;

  @override
  ComparisonState state = ComparisonState.waiting;

  @override
  List<ComparisonPicture> pictures = const [];

  @override
  List<int> numbers = const [];

  @override
  String get userId => _request.userId;

  @override
  String? get deviceId => _request.deviceId == '*' ? null : _request.deviceId;

  @override
  String get deviceName => cleanName(
    _request
            .client
            .userDeviceKeys[_request.userId]
            ?.deviceKeys[_request.deviceId]
            ?.deviceDisplayName ??
        '',
  );

  @override
  bool get asksOwner => _asksAbout != null;

  @override
  Stream<ComparisonState> get states => _states.stream;

  void _update() {
    if (_states.isClosed) return;
    switch (_request.state) {
      case KeyVerificationState.askAccept:
        _show(ComparisonState.asked);
      case KeyVerificationState.askChoice:
        _show(ComparisonState.waiting);
        _start ??= Timer(_patience, () {
          if (_request.state != KeyVerificationState.askChoice || _hasBegun) {
            return;
          }
          // The pictures depend on who has sent the start. The SDK takes it for
          // the one who asked, and both sides would see others.
          _request.startedVerification = true;
          unawaited(_request.continueVerification(EventTypes.Sas));
        });
      case KeyVerificationState.askSSSS:
        // Nobody types the recovery key here. [_check] notices what is missing.
        // The SDK notes what comes next only after it has told this.
        unawaited(
          Future(() => _request.openSSSS(skip: true))
              .onError((_, _) => cancel()),
        );
      case KeyVerificationState.askSas:
        if (_request.sasTypes.contains('emoji')) {
          pictures = [
            for (final emoji in _request.sasEmojis)
              (index: emoji.number, symbol: emoji.emoji),
          ];
        } else {
          numbers = _request.sasNumbers;
        }
        _show(ComparisonState.comparing);
      case KeyVerificationState.waitingSas:
        _show(ComparisonState.checking);
      case KeyVerificationState.done:
        unawaited(_finish());
      case KeyVerificationState.error:
        _end(
          _mismatches.contains(_request.canceledCode)
              ? ComparisonState.mismatch
              : ComparisonState.cancelled,
        );
      case KeyVerificationState.waitingAccept ||
          KeyVerificationState.showQRSuccess ||
          KeyVerificationState.confirmQRScan:
        _show(ComparisonState.waiting);
    }
  }

  /// Whether the other side has begun. The SDK goes on asking for a choice until
  /// the keys are there, and a second start would end the comparison.
  bool get _hasBegun =>
      _request.lastStep == EventTypes.KeyVerificationStart ||
      _request.sasTypes.isNotEmpty;

  var _isChecked = false;

  Future<void> _finish() async {
    if (_isChecked) return;
    _isChecked = true;
    _show(ComparisonState.checking);
    final result = await _check(_request)
        .onError((_, _) => (isProven: false, asksAbout: null));
    // Cancelled meanwhile: nobody is there to answer.
    if (_states.isClosed) return;
    _asksAbout = result.asksAbout;
    _end(
      result.isProven ? ComparisonState.confirmed : ComparisonState.mismatch,
    );
  }

  void _show(ComparisonState value) {
    if (state == value || _states.isClosed) return;
    state = value;
    _states.add(value);
  }

  void _end(ComparisonState value) {
    if (_states.isClosed) return;
    _show(value);
    _limit.cancel();
    _start?.cancel();
    unawaited(_states.close());
    _onEnded(this);
  }

  void _require(ComparisonState expected) {
    if (state != expected) {
      throw const AccountException(AccountFailure.wrongState);
    }
  }

  @override
  Future<void> accept() => quietly(() {
    _require(ComparisonState.asked);
    return _request.acceptVerification();
  });

  @override
  Future<void> answer({required bool isSame}) => quietly(() {
    _require(ComparisonState.comparing);
    if (!isSame) return _request.rejectSas();
    // It may have come after the other side named its keys.
    final keys = _request.client.userDeviceKeys[_request.userId];
    return keys == null || hasDeviceNamedAsIdentity(keys)
        ? _request.cancel('m.key_mismatch')
        : _request.acceptSas();
  });

  @override
  Future<void> setOwner({required bool isMine}) => quietly(() async {
    final device = _asksAbout;
    if (device == null) throw const AccountException(AccountFailure.wrongState);
    await _setOwner(device, isMine: isMine);
    _asksAbout = null;
  });

  @override
  Future<void> cancel() => quietly(() async {
    if (_states.isClosed) return;
    // Shown first: telling the other side can take as long as it wants.
    _request.onUpdate = null;
    _end(ComparisonState.cancelled);
    if (!_request.isDone) await _request.cancel('m.user');
  });
}
