// SPDX-License-Identifier: AGPL-3.0-or-later
import 'dart:ffi';
import 'dart:io';

import 'package:ffi/ffi.dart';

/// Whether this build may use the data protection keychain.
///
/// On the Mac that takes the entitlement `keychain-access-groups`, which only
/// a build signed with a provisioning profile can carry. The signature is
/// asked, not the Keychain: a Keychain that fails once must never lead to
/// weaker storage.
bool mayUseKeychain() =>
    Platform.isIOS ||
    Platform.isMacOS && hasEntitlement('keychain-access-groups');

/// Whether the signature of the running program carries [name]. Mac only.
bool hasEntitlement(String name) {
  final security = DynamicLibrary.open(
    '/System/Library/Frameworks/Security.framework/Security',
  );
  final createTask = security
      .lookupFunction<
        Pointer<Void> Function(Pointer<Void>),
        Pointer<Void> Function(Pointer<Void>)
      >('SecTaskCreateFromSelf');
  final copyValue = security
      .lookupFunction<
        Pointer<Void> Function(Pointer<Void>, Pointer<Void>, Pointer<Void>),
        Pointer<Void> Function(Pointer<Void>, Pointer<Void>, Pointer<Void>)
      >('SecTaskCopyValueForEntitlement');
  final createString = security
      .lookupFunction<
        Pointer<Void> Function(Pointer<Void>, Pointer<Utf8>, Uint32),
        Pointer<Void> Function(Pointer<Void>, Pointer<Utf8>, int)
      >('CFStringCreateWithCString');
  final release = security
      .lookupFunction<
        Void Function(Pointer<Void>),
        void Function(Pointer<Void>)
      >('CFRelease');
  const utf8 = 0x08000100;
  return using((arena) {
    Pointer<Void> owned(Pointer<Void> object) {
      if (object != nullptr) arena.onReleaseAll(() => release(object));
      return object;
    }

    final task = owned(createTask(nullptr));
    final key = owned(
      createString(nullptr, name.toNativeUtf8(allocator: arena), utf8),
    );
    if (task == nullptr || key == nullptr) return false;
    return owned(copyValue(task, key, nullptr)) != nullptr;
  });
}
