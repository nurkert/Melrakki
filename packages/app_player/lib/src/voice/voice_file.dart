// SPDX-License-Identifier: AGPL-3.0-or-later
import 'dart:async';
import 'dart:isolate';
import 'dart:math';
import 'dart:typed_data';

import '../media_source.dart';
import '../opus/ogg_opus.dart';
import 'loudness.dart';

/// An Ogg/Opus file whose samples can be read at any place. The packed file is
/// in memory as a whole, the samples never are: a minute of them takes 11 MB.
/// All work is done in an isolate of its own. [close] has to be called.
final class VoiceFile {
  VoiceFile._(this._isolate, this._worker, this._messages, this._samples);

  /// Three hours as voices are recorded take a tenth of it.
  static const largest = 64 * 1024 * 1024;

  final Isolate _isolate;
  final SendPort _worker;
  final Stream<Object?> _messages;

  /// Of one side, 48,000 a second.
  final int _samples;
  final _waiting = <int, Completer<Object>>{};
  late final StreamSubscription<Object?> _answers;
  var _next = 0;
  Future<void>? _closing;

  Duration get duration =>
      Duration(microseconds: _samples * 1000000 ~/ opusRate);

  /// Throws a [FormatException] for what is not Ogg/Opus, and [SourceFailed].
  /// The second one also if [cancelled] completes before it is open.
  static Future<VoiceFile> open(
    MediaSource source, {
    Future<void>? cancelled,
  }) async {
    if (source.length > largest) throw const FormatException('too large');
    var isCancelled = false;
    final end = cancelled?.then<Object?>((_) => isCancelled = true);
    final file = await source.read(0, source.length);
    if (isCancelled) throw const SourceFailed();
    final port = ReceivePort();
    final messages = port.asBroadcastStream();
    final first = messages.first;
    final isolate = await Isolate.spawn(
      _work,
      (port.sendPort, TransferableTypedData.fromList([file])),
      onExit: port.sendPort,
      // Heard, so that nothing is printed.
      onError: port.sendPort,
    );
    final answer = await Future.any([first, ?end]);
    if (isCancelled || answer is! (SendPort, int)) {
      isolate.kill(priority: Isolate.immediate);
      port.close();
      if (isCancelled) throw const SourceFailed();
      throw const FormatException('not Ogg/Opus');
    }
    final voice = VoiceFile._(isolate, answer.$1, messages, answer.$2);
    voice._answers = messages.listen((message) {
      if (message is (int, Object)) {
        voice._waiting.remove(message.$1)?.complete(message.$2);
        return;
      }
      // The isolate has ended.
      port.close();
      voice._giveUp();
    });
    return voice;
  }

  /// Everything still asked for fails.
  void _giveUp() {
    final waiting = [..._waiting.values];
    _waiting.clear();
    for (final answer in waiting) {
      answer.completeError(const SourceFailed());
    }
  }

  /// [bars] values from 0 to [loudest], each for the same part of the time.
  /// Three hours take about 20 seconds on a computer. Throws a
  /// [TimeoutException] after [limit]; the work itself ends with [close].
  Future<List<int>> waveform([
    int bars = 100,
    Duration limit = const Duration(minutes: 1),
  ]) async => await _ask((bars,)).timeout(limit) as List<int>;

  /// Left and right in turn, at 48,000 a second. Silence behind the end.
  Future<Int16List> samples(Duration start, Duration length) async {
    final bytes = await _ask((
      start.inMicroseconds * opusRate ~/ 1000000,
      length.inMicroseconds * opusRate ~/ 1000000,
    ));
    return (bytes as TransferableTypedData).materialize().asInt16List();
  }

  /// The same sound for a player that cannot read Ogg. It is unpacked piece by
  /// piece while it is played.
  MediaSource get asWav => MediaSource(
    length: _wavHeader + _samples * _frame,
    type: 'audio/wav',
    read: _readWav,
  );

  Future<Uint8List> _readWav(int start, int length) async {
    final result = Uint8List(length);
    var done = 0;
    if (start < _wavHeader) {
      final header = _header(_samples * _frame);
      done = min(length, _wavHeader - start);
      result.setRange(0, done, header, start);
    }
    if (done < length) {
      final at = start + done - _wavHeader;
      final first = at ~/ _frame;
      final last = (at + length - done + _frame - 1) ~/ _frame;
      final part = await _ask((first, last - first)) as TransferableTypedData;
      result.setRange(
        done,
        length,
        part.materialize().asUint8List(),
        at - first * _frame,
      );
    }
    return result;
  }

  Future<Object> _ask(Record question) {
    if (_closing != null) return Future.error(const SourceFailed());
    final answer = _waiting[++_next] = Completer();
    _worker.send((_next, question));
    return answer.future;
  }

  /// Everything still asked for fails at once, also what would be ready a
  /// moment later. Completes when the memory is free. If the work does not end
  /// within [patience], it is cut off.
  Future<void> close({Duration patience = const Duration(milliseconds: 800)}) =>
      _closing ??= () async {
        final ended = _messages.firstWhere(
          (message) => message == null,
          orElse: () => null,
        );
        _worker.send(null);
        _giveUp();
        final timer = Timer(
          patience,
          () => _isolate.kill(priority: Isolate.immediate),
        );
        await ended;
        timer.cancel();
        await _answers.cancel();
      }();
}

/// Two channels with two bytes each.
const _frame = 4;
const _wavHeader = 44;

Uint8List _header(int size) {
  const rate = opusRate;
  final header = ByteData(_wavHeader)
    ..setUint32(0, 0x52494646) // RIFF
    ..setUint32(4, 36 + size, Endian.little)
    ..setUint32(8, 0x57415645) // WAVE
    ..setUint32(12, 0x666d7420) // fmt
    ..setUint32(16, 16, Endian.little)
    ..setUint16(20, 1, Endian.little)
    ..setUint16(22, 2, Endian.little)
    ..setUint32(24, rate, Endian.little)
    ..setUint32(28, rate * _frame, Endian.little)
    ..setUint16(32, _frame, Endian.little)
    ..setUint16(34, 16, Endian.little)
    ..setUint32(36, 0x64617461) // data
    ..setUint32(40, size, Endian.little);
  return header.buffer.asUint8List();
}

Future<void> _work((SendPort, TransferableTypedData) start) async {
  final (answers, file) = start;
  final OggOpusReader reader;
  try {
    reader = OggOpusReader(file.materialize().asUint8List());
  } on FormatException {
    return; // The end of the isolate says it.
  }
  final questions = ReceivePort();
  answers.send((questions.sendPort, reader.length));
  var isOpen = true;

  Future<List<int>> waveform(int bars) async {
    // In steps of a hundredth of a second, and a second at a time: playing
    // goes on meanwhile.
    final loudness = Loudness(2 * opusRate ~/ 100);
    for (var at = 0; isOpen && at < reader.length; at += opusRate) {
      loudness.add(reader.read(at, min(opusRate, reader.length - at)));
      await Future<void>(() {});
    }
    return loudness.waveform(bars);
  }

  final running = <Future<void>>{};
  await for (final question in questions) {
    switch (question) {
      case (final int id, (final int bars,)):
        late final Future<void> work;
        work = waveform(bars).then((result) {
          // Not half of it.
          if (isOpen) answers.send((id, result));
          running.remove(work);
        });
        running.add(work);
      case (final int id, (final int from, final int count)):
        final samples = reader.read(from, count);
        answers.send((id, TransferableTypedData.fromList([samples])));
      default:
        questions.close();
    }
  }
  isOpen = false;
  await Future.wait(running);
  reader.close();
}
