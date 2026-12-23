// SPDX-License-Identifier: AGPL-3.0-or-later
import 'package:flutter/foundation.dart';

typedef ChosenPicture = ({String userId, String chatId, Uint8List file});

/// The last picture that came back when nobody was there to take it. Only in
/// memory, and only while the vault is open.
final class WaitingPicture extends ValueNotifier<ChosenPicture?> {
  WaitingPicture() : super(null);

  bool _isLocked = true;

  void unlock() => _isLocked = false;

  void lock() {
    _isLocked = true;
    value = null;
  }

  void put(ChosenPicture picture) {
    if (!_isLocked) value = picture;
  }

  /// The picture that waits, once.
  ChosenPicture? take() {
    final picture = value;
    value = null;
    return picture;
  }
}
