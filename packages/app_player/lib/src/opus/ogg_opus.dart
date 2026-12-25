// SPDX-License-Identifier: AGPL-3.0-or-later

/// Ogg/Opus in memory. Everything here blocks, so it runs in an isolate of its
/// own: see [VoiceFile] and [VoiceRecorder].
library;

import 'dart:ffi';
import 'dart:math';
import 'dart:typed_data';

import 'package:ffi/ffi.dart';

import '../voice/voice_file.dart';
import '../voice/voice_recorder.dart';
import 'library.dart' as native;

/// The rate at which Opus is always read.
const opusRate = 48000;

/// Longer than anybody records. A damaged file can claim centuries.
const longestVoice = Duration(hours: 3);

/// Reads a file at any place. Left and right are in turn, also for a file with
/// one channel. [close] has to be called. If the isolate is ended before that,
/// its memory is freed all the same.
final class OggOpusReader implements Finalizable {
  /// Throws a [FormatException] if [file] is not Ogg/Opus.
  OggOpusReader(Uint8List file) : _file = malloc<Uint8>(max(1, file.length)) {
    _memory.attach(this, _file.cast(), detach: this);
    _file.asTypedList(file.length).setAll(0, file);
    final error = malloc<Int>();
    try {
      _handle = native.fileOpen(_file, file.length, error);
    } finally {
      malloc.free(error);
    }
    if (_handle == nullptr) {
      _memory.detach(this);
      malloc.free(_file);
      throw const FormatException('not Ogg/Opus');
    }
    _handles.attach(this, _handle, detach: this);
    _samples = malloc<Int16>(_room);
    _memory.attach(this, _samples.cast(), detach: this);
    length = native.fileTotal(_handle, -1);
    if (length <= 0 || length > longestVoice.inSeconds * opusRate) {
      close();
      throw const FormatException('no usable length');
    }
  }

  static const _room = 11520;

  /// How many samples more than wanted are unpacked at most, for what a file
  /// says wrongly about its times.
  static const _spare = opusRate;

  static final _handles = NativeFinalizer(native.fileFreeAddress);
  static final _memory = NativeFinalizer(malloc.nativeFree);

  final Pointer<Uint8> _file;
  late final native.Handle _handle;
  late final Pointer<Int16> _samples;

  /// In samples of one side.
  late final int length;

  /// The [count] samples from [start] on. What is damaged or missing is
  /// silent, so that everything behind it stays in its place. The times come
  /// from the file: one whose time stands still ends in silence, instead of
  /// being unpacked as a whole for every question.
  Int16List read(int start, int count) {
    final result = Int16List(count * 2);
    if (native.fileTell(_handle) != start &&
        native.fileSeek(_handle, start) != 0) {
      return result;
    }
    var failures = 0;
    var unpacked = 0;
    while (unpacked < count + _spare) {
      final read = native.fileRead(_handle, _samples, _room);
      // The library goes on after a hole.
      if (read < 0 && ++failures < 100) continue;
      if (read <= 0) return result;
      unpacked += read;
      final end = native.fileTell(_handle) - start;
      final from = max(0, end - read);
      final to = min(end, count);
      if (from < to) {
        result.setRange(
          from * 2,
          to * 2,
          _samples.asTypedList(read * 2),
          (from - (end - read)) * 2,
        );
      }
      if (end >= count) return result;
    }
    return result;
  }

  void close() {
    _handles.detach(this);
    _memory.detach(this);
    native.fileFree(_handle);
    malloc
      ..free(_samples)
      ..free(_file);
  }
}

/// Takes samples of one channel as they come and gives a finished file.
/// [finish] or [cancel] has to be called.
final class OggOpusWriter {
  OggOpusWriter({int bitrate = 24000}) : _comments = native.commentsCreate() {
    final error = malloc<Int>();
    _encoder = native.encoderCreate(_comments, opusRate, 1, 0, error);
    malloc.free(error);
    const setBitrate = 4002;
    const setDecisionDelay = 14000;
    if (_encoder == nullptr ||
        native.encoderControl(_encoder, setBitrate, bitrate) != 0 ||
        // Otherwise [soFar] would lack the last two seconds.
        native.encoderControl(_encoder, setDecisionDelay, 0) != 0) {
      throw StateError('the encoder did not start');
    }
  }

  final native.Handle _comments;
  late final native.Handle _encoder;
  final _file = BytesBuilder();

  void add(Int16List samples) {
    if (samples.isEmpty) return;
    final copy = malloc<Int16>(samples.length);
    copy.asTypedList(samples.length).setAll(0, samples);
    final result = native.encoderWrite(_encoder, copy, samples.length);
    malloc.free(copy);
    if (result != 0) throw StateError('encoding failed');
    _collect(flush: 0);
  }

  /// A file with everything until now but the last few milliseconds. Writing
  /// goes on after it.
  Uint8List soFar() {
    _collect(flush: 1);
    return _file.toBytes();
  }

  Uint8List finish() {
    native.encoderDrain(_encoder);
    _collect(flush: 1);
    cancel();
    return _file.takeBytes();
  }

  void cancel() {
    native.encoderDestroy(_encoder);
    native.commentsDestroy(_comments);
  }

  void _collect({required int flush}) {
    final page = malloc<Pointer<Uint8>>();
    final length = malloc<Int32>();
    while (native.encoderGetPage(_encoder, page, length, flush) != 0) {
      _file.add(page.value.asTypedList(length.value));
    }
    malloc
      ..free(page)
      ..free(length);
  }
}
