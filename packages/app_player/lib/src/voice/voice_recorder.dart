// SPDX-License-Identifier: AGPL-3.0-or-later
import 'dart:async';
import 'dart:collection';
import 'dart:isolate';
import 'dart:typed_data';

import 'package:flutter/foundation.dart';

import '../opus/ogg_opus.dart';
import 'loudness.dart';
import 'sample_source.dart';

/// A finished voice message.
final class VoiceRecording {
  const VoiceRecording(this.bytes, this.duration, this.waveform);

  /// Ogg/Opus with one channel.
  final Uint8List bytes;

  static const type = 'audio/ogg';
  final Duration duration;

  /// A hundred values from 0 to [loudest].
  final List<int> waveform;
}

enum RecorderPhase {
  /// Not begun, or waiting for the permission.
  starting,
  recording,

  /// By [VoiceRecorder.pause], or by the system, for example for a call.
  paused,

  /// Nothing more is recorded: the limit is reached or the microphone is gone.
  /// [VoiceRecorder.stop] still gives what there is.
  full,

  /// See [VoiceRecorder.problem].
  failed,

  /// Taken or thrown away.
  closed,
}

enum RecorderProblem {
  /// The user or the system does not allow the microphone.
  notAllowed,

  /// There is none, or it cannot be used now.
  noMicrophone,

  /// The recording could not be written.
  notEncoded,
}

/// Records one voice message in memory. Belongs to no widget.
final class VoiceRecorder extends ChangeNotifier {
  /// [onListening] is called right before the microphone begins or goes on,
  /// and once more when it has: nothing should be heard then.
  VoiceRecorder(
    this._source, {
    this.limit = const Duration(minutes: 15),
    this._onListening,
  }) : assert(limit > Duration.zero && limit <= longestVoice);

  /// How long a step of [levels] is.
  static const step = Duration(milliseconds: 100);
  static final _stepBytes =
      step.inMicroseconds * opusRate ~/ 1000000 * Int16List.bytesPerElement;

  final SampleSource _source;
  final Duration limit;
  final void Function()? _onListening;

  var _phase = RecorderPhase.starting;
  RecorderProblem? _problem;
  StreamSubscription<Uint8List>? _samples;
  StreamSubscription<void>? _interruptions;
  _Encoder? _encoder;
  Future<void>? _starting;
  Future<void>? _ending;
  var _isEnding = false;

  /// Bytes that do not fill a step yet.
  final _rest = BytesBuilder();
  final _loudness = Loudness(opusRate ~/ 100);
  final _levels = <double>[];
  var _recorded = 0;

  RecorderPhase get phase => _phase;

  RecorderProblem? get problem => _problem;

  /// How loud each [step] was, from 0 to 1, for a picture that grows. A
  /// listener is told of every new one.
  List<double> get levels => UnmodifiableListView(_levels);

  Duration get duration =>
      Duration(microseconds: _recorded * 1000000 ~/ opusRate);

  bool get _isOver =>
      _phase == RecorderPhase.closed || _phase == RecorderPhase.failed;

  /// Asks for the permission if needed, and begins. Look at [phase] afterwards.
  Future<void> start() => _starting ??= _start();

  Future<void> _start() async {
    // Stopped or cancelled already.
    if (_isOver) return;
    try {
      if (!await _source.requestPermission()) {
        return await _fail(RecorderProblem.notAllowed);
      }
      if (_isOver) return;
      _encoder = await _Encoder.start(
        onFailed: () => _fail(RecorderProblem.notEncoded),
      );
      if (_isOver) return await _encoder!.cancel();
      _interruptions = _source.interruptions.listen((_) {
        if (_phase == RecorderPhase.recording) _enter(RecorderPhase.paused);
      });
      _onListening?.call();
      final samples = await _source.start();
      _samples = samples.listen(
        _take,
        onError: (_) => _finishEarly(),
        onDone: _finishEarly,
      );
      // Cancelled while the microphone was starting: it began after all.
      if (_isOver) return await _source.stop();
      _enter(RecorderPhase.recording);
    } catch (_) {
      await _fail(RecorderProblem.noMicrophone);
    }
  }

  Future<void> pause() async {
    if (_phase != RecorderPhase.recording) return;
    _enter(RecorderPhase.paused);
    try {
      await _source.pause();
    } catch (_) {
      _finishEarly();
    }
  }

  Future<void> resume() async {
    if (_phase != RecorderPhase.paused) return;
    try {
      _onListening?.call();
      await _source.resume();
      if (_phase == RecorderPhase.paused) _enter(RecorderPhase.recording);
    } catch (_) {
      // What there is stays, but this microphone does not come back.
      _finishEarly();
    }
  }

  /// Ends the recording and hands it out. Null if there is nothing, if it was
  /// cancelled, or if it was never started. While the system still asks it does
  /// not wait for the answer: the microphone would begin only to end, and maybe
  /// long after everything else is closed.
  Future<VoiceRecording?> stop() async {
    if (_phase == RecorderPhase.starting) await cancel();
    if (_isOver) return null;
    final encoder = _encoder;
    if (encoder == null) {
      await cancel();
      return null;
    }
    // Before the phase changes: the last samples come while it stops.
    await _release();
    if (_isOver) return null;
    if (_rest.isNotEmpty) _encode(_rest.takeBytes());
    final duration = this.duration;
    _enter(RecorderPhase.closed);
    final bytes = await encoder.finish();
    if (bytes == null || duration == Duration.zero) return null;
    return VoiceRecording(bytes, duration, _loudness.waveform(100));
  }

  /// What there is while it is paused, to listen to it before it goes on or is
  /// sent. Null if nothing can be heard yet, or if it goes on meanwhile.
  Future<VoiceRecording?> soFar() async {
    final encoder = _encoder;
    if (encoder == null) return null;
    // A microphone hands out its last samples after the pause. Then it is
    // asked again, but not for ever, if one does not become silent.
    for (var i = 0; i < 5; i++) {
      if (!_isAtRest || _levels.isEmpty) return null;
      final duration = this.duration;
      final waveform = _loudness.waveform(100);
      final bytes = await encoder.soFar();
      if (bytes == null || !_isAtRest) return null;
      if (duration == this.duration) {
        return VoiceRecording(bytes, duration, waveform);
      }
    }
    return null;
  }

  bool get _isAtRest =>
      _phase == RecorderPhase.paused || _phase == RecorderPhase.full;

  /// Throws the recording away. Completes when the microphone is free.
  Future<void> cancel() async {
    if (!_isOver) _enter(RecorderPhase.closed);
    _rest.clear();
    _levels.clear();
    await _release();
    await _encoder?.cancel();
  }

  void _take(Uint8List bytes) {
    if (_isOver || _phase == RecorderPhase.full) return;
    _rest.add(bytes);
    if (_rest.length < _stepBytes) return;
    final all = _rest.takeBytes();
    var at = 0;
    for (; at + _stepBytes <= all.length; at += _stepBytes) {
      _encode(Uint8List.sublistView(all, at, at + _stepBytes));
      if (duration >= limit) return _finishEarly();
    }
    _rest.add(Uint8List.sublistView(all, at));
    if (!_isOver) notifyListeners();
  }

  void _encode(Uint8List bytes) {
    // Copied, because a view may begin at an odd place.
    final samples = Uint8List.fromList(
      Uint8List.sublistView(bytes, 0, bytes.length ~/ 2 * 2),
    ).buffer.asInt16List();
    _recorded += samples.length;
    _loudness.add(samples);
    _levels.add(levelOf(samples));
    _encoder?.add(samples);
  }

  void _finishEarly() {
    if (_isOver || _isEnding) return;
    _enter(RecorderPhase.full);
    unawaited(_release());
  }

  Future<void> _fail(RecorderProblem problem) async {
    if (_isOver) return;
    _problem = problem;
    _enter(RecorderPhase.failed);
    await _release();
    await _encoder?.cancel();
  }

  /// Gives the microphone back.
  Future<void> _release() => _ending ??= () async {
    // The source can end its stream while it stops.
    _isEnding = true;
    try {
      await _source.stop();
    } catch (_) {
      // It is gone already.
    }
    await _interruptions?.cancel();
    await _samples?.cancel();
  }();

  void _enter(RecorderPhase next) {
    _phase = next;
    if (next == RecorderPhase.recording) _onListening?.call();
    notifyListeners();
  }
}

/// Encodes in an isolate of its own, which also keeps the finished pages.
final class _Encoder {
  _Encoder._(this._worker, this._result, this._asked);

  final SendPort _worker;

  /// Completes when the isolate has ended.
  final Future<Uint8List?> _result;

  /// Who waits for [soFar].
  final Queue<Completer<Uint8List?>> _asked;

  static Future<_Encoder> start({required void Function() onFailed}) async {
    final port = ReceivePort();
    final ready = Completer<SendPort?>();
    final result = Completer<Uint8List?>();
    final asked = Queue<Completer<Uint8List?>>();
    Uint8List? file;
    port.listen((message) {
      switch (message) {
        case final SendPort worker:
          ready.complete(worker);
        case (final TransferableTypedData bytes,):
          asked.removeFirst().complete(bytes.materialize().asUint8List());
        case final TransferableTypedData bytes:
          file = bytes.materialize().asUint8List();
        case null:
          port.close();
          if (!ready.isCompleted) ready.complete(null);
          if (!result.isCompleted) result.complete(file);
          for (final answer in asked) {
            answer.complete(null);
          }
          asked.clear();
        default:
          onFailed();
      }
    });
    await Isolate.spawn(
      _encode,
      port.sendPort,
      onExit: port.sendPort,
      onError: port.sendPort,
    );
    final worker = await ready.future;
    if (worker == null) throw StateError('the encoder did not start');
    return _Encoder._(worker, result.future, asked);
  }

  void add(Int16List samples) => _worker.send(samples);

  Future<Uint8List?> soFar() {
    final answer = Completer<Uint8List?>();
    _asked.add(answer);
    _worker.send(null);
    return Future.any([answer.future, _result.then((_) => null)]);
  }

  Future<Uint8List?> finish() {
    _worker.send(true);
    return _result;
  }

  Future<void> cancel() {
    _worker.send(false);
    return _result;
  }
}

Future<void> _encode(SendPort answers) async {
  final writer = OggOpusWriter();
  final commands = ReceivePort();
  answers.send(commands.sendPort);
  try {
    await for (final command in commands) {
      switch (command) {
        case final Int16List samples:
          writer.add(samples);
        case null:
          answers.send((TransferableTypedData.fromList([writer.soFar()]),));
        case true:
          answers.send(TransferableTypedData.fromList([writer.finish()]));
          return;
        default:
          writer.cancel();
          return;
      }
    }
  } finally {
    commands.close();
  }
}
