// SPDX-License-Identifier: AGPL-3.0-or-later

/// Ogg/Opus in memory, by Xiph's own libraries: libopusenc writes, opusfile
/// reads. No call takes a path. Blocking, so use it in an isolate of its own.
library;

import 'dart:ffi';
import 'dart:math';
import 'dart:typed_data';

import 'package:ffi/ffi.dart';

typedef _Handle = Pointer<Void>;

final class OpusLibrary {
  OpusLibrary(String path) : _library = DynamicLibrary.open(path);

  final DynamicLibrary _library;

  late final _commentsCreate = _library
      .lookupFunction<_Handle Function(), _Handle Function()>(
        'ope_comments_create',
      );
  late final _commentsDestroy = _library
      .lookupFunction<Void Function(_Handle), void Function(_Handle)>(
        'ope_comments_destroy',
      );
  late final _create = _library
      .lookupFunction<
        _Handle Function(_Handle, Int32, Int, Int, Pointer<Int>),
        _Handle Function(_Handle, int, int, int, Pointer<Int>)
      >('ope_encoder_create_pull');
  late final _control = _library
      .lookupFunction<
        Int Function(_Handle, Int, VarArgs<(Int32,)>),
        int Function(_Handle, int, int)
      >('ope_encoder_ctl');
  late final _write = _library
      .lookupFunction<
        Int Function(_Handle, Pointer<Int16>, Int),
        int Function(_Handle, Pointer<Int16>, int)
      >('ope_encoder_write');
  late final _getPage = _library
      .lookupFunction<
        Int Function(_Handle, Pointer<Pointer<Uint8>>, Pointer<Int32>, Int),
        int Function(_Handle, Pointer<Pointer<Uint8>>, Pointer<Int32>, int)
      >('ope_encoder_get_page');
  late final _drain = _library
      .lookupFunction<Int Function(_Handle), int Function(_Handle)>(
        'ope_encoder_drain',
      );
  late final _destroy = _library
      .lookupFunction<Void Function(_Handle), void Function(_Handle)>(
        'ope_encoder_destroy',
      );
  late final _openMemory = _library
      .lookupFunction<
        _Handle Function(Pointer<Uint8>, Size, Pointer<Int>),
        _Handle Function(Pointer<Uint8>, int, Pointer<Int>)
      >('op_open_memory');
  late final _readStereo = _library
      .lookupFunction<
        Int Function(_Handle, Pointer<Int16>, Int),
        int Function(_Handle, Pointer<Int16>, int)
      >('op_read_stereo');
  late final _free = _library
      .lookupFunction<Void Function(_Handle), void Function(_Handle)>(
        'op_free',
      );

  /// Samples at 48 kHz, two channels in turn. Throws [FormatException] for
  /// what is not Ogg/Opus; a damaged file ends where nothing more is found.
  /// Stops after [longest], so a small file cannot fill the memory.
  Int16List decode(
    Uint8List file, {
    Duration longest = const Duration(minutes: 30),
  }) {
    final data = malloc<Uint8>(max(1, file.length));
    final error = malloc<Int>();
    const room = 11520;
    final samples = malloc<Int16>(room);
    var handle = nullptr as _Handle;
    try {
      data.asTypedList(file.length).setAll(0, file);
      handle = _openMemory(data, file.length, error);
      if (handle == nullptr) throw const FormatException('not Ogg/Opus');
      final limit = longest.inMilliseconds * 48 * 2;
      final parts = <Int16List>[];
      var length = 0, failures = 0;
      while (length < limit) {
        final read = _readStereo(handle, samples, room);
        if (read == 0) break;
        if (read < 0) {
          // A hole or a damaged link; the library goes on behind it.
          if (++failures > 100) break;
          continue;
        }
        parts.add(Int16List.fromList(samples.asTypedList(read * 2)));
        length += read * 2;
      }
      final all = Int16List(length);
      var at = 0;
      for (final part in parts) {
        all.setAll(at, part);
        at += part.length;
      }
      return all;
    } finally {
      if (handle != nullptr) _free(handle);
      malloc
        ..free(samples)
        ..free(error)
        ..free(data);
    }
  }
}

/// Takes samples as they come from the microphone and gives finished pages.
final class OpusRecorder {
  OpusRecorder(this._library, {int rate = 48000, int bitrate = 24000})
    : _comments = _library._commentsCreate() {
    final error = malloc<Int>();
    _encoder = _library._create(_comments, rate, 1, 0, error);
    malloc.free(error);
    if (_encoder == nullptr) throw StateError('no encoder');
    const setBitrate = 4002;
    if (_library._control(_encoder, setBitrate, bitrate) != 0) {
      throw StateError('bitrate refused');
    }
  }

  final OpusLibrary _library;
  final _Handle _comments;
  late final _Handle _encoder;
  final _file = BytesBuilder();

  /// Loudness from 0 to 1, once per [add].
  final levels = <double>[];

  void add(Int16List samples) {
    if (samples.isEmpty) return;
    final native = malloc<Int16>(samples.length);
    native.asTypedList(samples.length).setAll(0, samples);
    final failed = _library._write(_encoder, native, samples.length) != 0;
    malloc.free(native);
    if (failed) throw StateError('encoding failed');
    levels.add(loudness(samples));
    _collect(0);
  }

  /// The whole file. The recorder cannot be used afterwards.
  Uint8List finish() {
    _library._drain(_encoder);
    _collect(1);
    cancel();
    return _file.takeBytes();
  }

  void cancel() {
    _library
      .._destroy(_encoder)
      .._commentsDestroy(_comments);
  }

  void _collect(int flush) {
    final page = malloc<Pointer<Uint8>>();
    final length = malloc<Int32>();
    while (_library._getPage(_encoder, page, length, flush) != 0) {
      _file.add(page.value.asTypedList(length.value));
    }
    malloc
      ..free(page)
      ..free(length);
  }
}

/// Root mean square, 0 to 1.
double loudness(Int16List samples, [int start = 0, int? end]) {
  end ??= samples.length;
  if (end <= start) return 0;
  var sum = 0.0;
  for (var i = start; i < end; i++) {
    sum += samples[i] * samples[i];
  }
  return sqrt(sum / (end - start)) / 32768;
}

/// [count] bars for the picture of a voice message.
List<double> waveform(Int16List samples, int count) => [
  for (var i = 0; i < count; i++)
    loudness(
      samples,
      samples.length * i ~/ count,
      samples.length * (i + 1) ~/ count,
    ),
];

/// Decoded samples as a WAV file in memory, for systems that cannot read Ogg.
Uint8List wav(Int16List samples, {int channels = 2, int rate = 48000}) {
  final bytes = samples.lengthInBytes;
  final header = ByteData(44)
    ..setUint32(0, 0x52494646)
    ..setUint32(4, 36 + bytes, Endian.little)
    ..setUint32(8, 0x57415645)
    ..setUint32(12, 0x666d7420)
    ..setUint32(16, 16, Endian.little)
    ..setUint16(20, 1, Endian.little)
    ..setUint16(22, channels, Endian.little)
    ..setUint32(24, rate, Endian.little)
    ..setUint32(28, rate * channels * 2, Endian.little)
    ..setUint16(32, channels * 2, Endian.little)
    ..setUint16(34, 16, Endian.little)
    ..setUint32(36, 0x64617461)
    ..setUint32(40, bytes, Endian.little);
  return Uint8List(44 + bytes)
    ..setAll(0, header.buffer.asUint8List())
    ..setAll(44, samples.buffer.asUint8List(samples.offsetInBytes, bytes));
}
