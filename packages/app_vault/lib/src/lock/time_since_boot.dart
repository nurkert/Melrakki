// SPDX-License-Identifier: AGPL-3.0-or-later
import 'dart:ffi';
import 'dart:io';

import 'package:ffi/ffi.dart';

/// Time since the computer started, including the time it slept. Nobody can
/// set it. Dart's `Stopwatch` stands still during sleep on Apple and Linux.
Duration timeSinceBoot() => _read();

final Duration Function() _read = _find();

Duration Function() _find() {
  if (Platform.isWindows) {
    final milliseconds = DynamicLibrary.open('kernel32.dll')
        .lookupFunction<Uint64 Function(), int Function()>('GetTickCount64');
    return () => Duration(milliseconds: milliseconds());
  }
  // CLOCK_MONOTONIC_RAW on Apple, CLOCK_BOOTTIME on Linux and Android.
  final clock = Platform.isMacOS || Platform.isIOS ? 4 : 7;
  final gettime = DynamicLibrary.process()
      .lookupFunction<
        Int Function(Int, Pointer<Long>),
        int Function(int, Pointer<Long>)
      >('clock_gettime');
  return () => using((arena) {
    final time = arena<Long>(2); // struct timespec
    if (gettime(clock, time) != 0) throw StateError('no clock');
    return Duration(seconds: time[0], microseconds: time[1] ~/ 1000);
  });
}
