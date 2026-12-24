// SPDX-License-Identifier: AGPL-3.0-or-later
import 'dart:async';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:app_core/app_core.dart';
import 'package:app_player/app_player.dart';
// The rest of the real player runs in these tests, only the system is played.
// ignore: implementation_imports
import 'package:app_player/src/player_channel.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

import 'fake_account.dart';
import 'fake_attachments.dart';
import 'media_chat.dart';

/// The player of the system, which opens everything at once and is silent. The
/// time only passes when the test says so.
final class FakeSound {
  FakeSound(this.tester) {
    PlayerChannel.forget();
    _messenger.setMockMethodCallHandler(_channel, _handle);
    addTearDown(() => _messenger.setMockMethodCallHandler(_channel, null));
  }

  static const _channel = MethodChannel('app/player');
  TestDefaultBinaryMessenger get _messenger =>
      tester.binding.defaultBinaryMessenger;

  final WidgetTester tester;
  final calls = <String>[];

  /// How long what is opened next is, and its picture.
  Duration length = const Duration(seconds: 42);
  Size size = Size.zero;

  /// The colours of the first picture, from left to right.
  List<Color> picture = const [];

  /// Why nothing can be opened, in the words of the native side.
  String? reason;

  /// The last one that was opened.
  int? id;
  int _position = 0;

  late final microphone = FakeMicrophone();

  AppPlayer open() => AppPlayer(microphone: () => microphone);

  Future<Object?> _handle(MethodCall call) async {
    final values = call.arguments as Map<Object?, Object?>?;
    final id = values?['id'] as int?;
    if (call.method != 'position') {
      calls.add([call.method, ?values?['ms'], ?values?['value']].join(' '));
    }
    switch (call.method) {
      case 'reset':
        return true;
      case 'open':
        this.id = id;
        _position = 0;
        scheduleMicrotask(() => unawaited(_opened(id!)));
        return 100 + id!;
      case 'seek':
        _position = values!['ms']! as int;
        return null;
      case 'position':
        return _position;
      case 'picture' when picture.isNotEmpty:
        return _picture();
      default:
        return null;
    }
  }

  Map<String, Object?> _picture() {
    final width = size.width.round(), height = size.height.round();
    final row = [
      for (var x = 0; x < width; x++)
        picture[x * picture.length ~/ width].toARGB32() | 0xFF000000,
    ];
    final pixels = Uint32List(width * height);
    for (var y = 0; y < height; y++) {
      pixels.setAll(y * width, row);
    }
    return {
      'width': width,
      'height': height,
      'row': width * 4,
      'isBgra': true,
      'pixels': pixels.buffer.asUint8List(),
    };
  }

  Future<void> _opened(int id) async {
    if (reason case final reason?) {
      return tell('failed', {'reason': reason});
    }
    await tell('ready', {
      'ms': length.inMilliseconds,
      'width': size.width,
      'height': size.height,
      'turns': 0,
    });
    if (!size.isEmpty) await tell('picture');
  }

  Future<void> tell(
    String event, [
    Map<String, Object?> values = const {},
  ]) async {
    await _messenger.handlePlatformMessage(
      _channel.name,
      const StandardMethodCodec().encodeMethodCall(
        MethodCall(event, {'id': id, ...values}),
      ),
      (_) {},
    );
  }

  /// It has played up to here.
  Future<void> playTo(Duration place) async {
    _position = place.inMilliseconds;
    for (var i = 0; i < 3; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }
  }

  Future<void> end() async {
    await tell('ended');
    await tester.pump();
  }
}

/// Gives what [speak] says.
final class FakeMicrophone implements SampleSource {
  bool isAllowed = true;
  bool isThere = true;

  /// The system still asks.
  Completer<void>? asking;
  final calls = <String>[];
  StreamController<Uint8List>? _samples;
  final _interruptions = StreamController<void>.broadcast(sync: true);
  int _spoken = 0;

  bool get isOn => _samples != null && !_samples!.isClosed;

  /// So long somebody speaks, once louder and once quieter.
  void speak(Duration length) {
    const rate = 48000;
    final count = rate * length.inMilliseconds ~/ 1000;
    final samples = Int16List(count);
    for (var i = 0; i < count; i++) {
      final t = (_spoken + i) / rate;
      final words =
          0.15 + 0.85 * math.pow(math.sin(t * 2.1) * math.sin(t * 0.7 + 1), 2);
      samples[i] = (math.sin(t * 2 * math.pi * 220) * words * 16000).round();
    }
    _spoken += count;
    _samples?.add(samples.buffer.asUint8List());
  }

  void interrupt() => _interruptions.add(null);

  @override
  Stream<void> get interruptions => _interruptions.stream;

  @override
  Future<bool> requestPermission() async {
    calls.add('ask');
    await asking?.future;
    return isAllowed;
  }

  @override
  Future<Stream<Uint8List>> start() async {
    calls.add('start');
    if (!isThere) throw StateError('no device');
    return (_samples = StreamController(sync: true)).stream;
  }

  @override
  Future<void> pause() async => calls.add('pause');

  @override
  Future<void> resume() async => calls.add('resume');

  @override
  Future<void> stop() async {
    calls.add('stop');
    unawaited(_samples?.close());
  }
}

/// How a voice looks, with [seed] for another one.
List<int> spokenWave(int seed) => [
  for (var i = 0; i < 100; i++)
    (AttachmentContent.loudest *
            (0.12 +
                0.88 *
                    math.pow(
                      math.sin(i * 0.9 + seed) * math.cos(i * 0.23 + seed * 2),
                      2,
                    )))
        .round()
        .clamp(0, AttachmentContent.loudest),
];

/// A voice message, whose sound nobody hears.
MediaMessage spoken(
  Duration length, {
  String sender = mira,
  required DateTime time,
  int seed = 1,
  List<int>? waveform,
  Delivery? delivery,
  bool cameUnencrypted = false,
  Map<AttachmentPart, AttachmentStatus> states = const {},
}) => (
  message: message(
    '',
    sender: sender,
    time: time,
    delivery: delivery,
    content: AttachmentContent(
      kind: AttachmentKind.voice,
      name: 'voice.m4a',
      size: 91000,
      duration: length,
      waveform: waveform ?? spokenWave(seed),
      cameUnencrypted: cameUnencrypted,
    ),
  ),
  files: {
    AttachmentPart.full: FakeFile(
      Uint8List(91000),
      kind: AttachmentKind.voice,
      type: 'audio/mp4',
    ),
  },
  states: states,
);

/// Something to hear or see that is no voice message.
MediaMessage played(
  MediaMessage of, {
  required AttachmentKind kind,
  required String type,
}) => (
  message: of.message,
  files: {
    ...of.files,
    AttachmentPart.full: FakeFile(Uint8List(2000), kind: kind, type: type),
  },
  states: of.states,
);
