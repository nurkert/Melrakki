// SPDX-License-Identifier: AGPL-3.0-or-later
import 'dart:async';
import 'dart:typed_data';

import 'package:app_player/src/voice/sample_source.dart';

/// Gives generated samples.
final class FakeMicrophone implements SampleSource {
  FakeMicrophone({
    this.isAllowed = true,
    this.isThere = true,
    this.asking,
    this.starting,
  });

  final bool isAllowed;
  final bool isThere;

  /// The system still asks for the permission.
  final Future<void>? asking;

  /// Holds [start] back.
  final Future<void>? starting;
  final calls = <String>[];
  StreamController<Uint8List>? samples;
  final _interruptions = StreamController<void>.broadcast(sync: true);
  var resumes = true;

  void speak(Int16List samples, {int piece = 3333}) {
    // What comes after the end is lost, as in the real one.
    bool isOpen() => !this.samples!.isClosed;
    final bytes = samples.buffer.asUint8List();
    for (var at = 0; isOpen() && at < bytes.length; at += piece) {
      this.samples!.add(
        bytes.sublist(at, at + piece < bytes.length ? at + piece : null),
      );
    }
  }

  void interrupt() => _interruptions.add(null);

  @override
  Stream<void> get interruptions => _interruptions.stream;

  @override
  Future<bool> requestPermission() async {
    await asking;
    return isAllowed;
  }

  @override
  Future<Stream<Uint8List>> start() async {
    await starting;
    calls.add('start');
    if (!isThere) throw StateError('no device');
    return (samples = StreamController(sync: true)).stream;
  }

  @override
  Future<void> pause() async => calls.add('pause');

  @override
  Future<void> resume() async {
    calls.add('resume');
    if (!resumes) throw StateError('no device');
  }

  @override
  Future<void> stop() async {
    calls.add('stop');
    // Like the real one, it hands out what is left first.
    unawaited(samples?.close());
  }
}
