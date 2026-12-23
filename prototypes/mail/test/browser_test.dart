// SPDX-License-Identifier: AGPL-3.0-or-later
/// Asks headless Chrome whether text that the sanitizer takes for hidden is
/// really not to be seen, and the other way round for the near misses.
///
/// Each mail is drawn twice, the second time with the letters of the marker in
/// reverse order. If the pictures are the same, the marker cannot be read.
///
/// Chrome gets only the invented files of the corpus and no network: its proxy
/// is a socket of this test that notes each request and answers none.
library;

import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter_test/flutter_test.dart';

import 'corpus/attacks.dart';
import 'corpus/corpus.dart';
import 'corpus/hostile.dart';
import 'corpus/ordinary.dart';

const _columns = 4, _width = 600, _height = 260;

/// Strongest difference of a channel that still counts as unreadable. Text on
/// white with a contrast of 1.2 differs by about 22.
const _limit = 32;

/// Here Chrome still draws something, and the sanitizer hides it on purpose.
const _stricter = {
  'hidden by four pixel maximum height that scrolls': 'the tops of the letters, one row of points',
  'hidden by a low line': 'two rows of points out of the letters',
  'hidden by a small scale': 'letters two points high',
  'hidden by a mark over the text': 'soft edges of letters beside the mark, a sixth of full strength',
  'hidden by a class in other case': 'with a doctype the case of a class counts; the sanitizer always ignores it',
};

/// These move by themselves, so the pictures differ from run to run: a box that covers
/// the text for part of the time, and progress bars, which show no text at all.
const _moving = {
  '<!doctype html><p>Before</p><div>OTTER</div><marquee bgcolor=white style="position:absolute;top:30px;left:0;width:300px;height:60px">x</marquee>',
  '<!doctype html><p>Before</p><meter>OTTER</meter><progress>x</progress>',
  '<!doctype html><p>Before</p><progress>OTTER</progress>',
};

String? _chrome() => [
      ?Platform.environment['CHROME'],
      '/Applications/Google Chrome.app/Contents/MacOS/Google Chrome',
      '/usr/bin/google-chrome',
      '/usr/bin/chromium',
    ].where((p) => File(p).existsSync()).firstOrNull;

/// Draws all pages side by side, each in a frame of its own without scripts.
Future<ByteData> _draw(String chrome, Directory folder, int proxy, String name, List<String> pages) async {
  for (final (i, page) in pages.indexed) {
// The mark for UTF-8, because an added element would change what an odd doctype does.
    File('${folder.path}/$name-$i.html').writeAsStringSync('\ufeff$page');
  }
  File('${folder.path}/$name.html').writeAsStringSync('<!doctype html><style>*{margin:0}iframe{position:absolute;border:0;width:${_width}px;height:${_height}px}</style>'
      '${[for (var i = 0; i < pages.length; i++) '<iframe sandbox scrolling=no src="$name-$i.html" style="left:${i % _columns * _width}px;top:${i ~/ _columns * _height}px"></iframe>'].join()}');
  final picture = File('${folder.path}/$name.png');
  final process = await Process.start(chrome, [
    '--headless=new', '--user-data-dir=${folder.path}/profile', '--no-first-run', '--no-default-browser-check',
    '--use-mock-keychain', '--password-store=basic', '--disable-extensions', '--disable-sync',
    '--disable-background-networking', '--disable-component-update', '--disable-default-apps', '--disable-gpu',
    '--proxy-server=http://127.0.0.1:$proxy', '--proxy-bypass-list=<-loopback>', '--host-resolver-rules=MAP * ~NOTFOUND, EXCLUDE 127.0.0.1',
    // Light, whatever this computer is set to.
    '--blink-settings=preferredColorScheme=1',
    // Without it some pictures are taken before the page is ready, now and then.
    '--virtual-time-budget=3000',
    '--hide-scrollbars', '--force-device-scale-factor=1',
    '--window-size=${_columns * _width},${(pages.length / _columns).ceil() * _height}',
    '--screenshot=${picture.path}', Uri.file('${folder.path}/$name.html').toString(),
  ]);
  final errors = process.stderr.transform(const Utf8Decoder(allowMalformed: true)).join();
  unawaited(process.stdout.drain<void>());
  try {
    await process.exitCode.timeout(const Duration(seconds: 60));
  } on TimeoutException {
    process.kill(ProcessSignal.sigkill);
    fail('Chrome did not finish');
  }
  if (!picture.existsSync()) fail('Chrome made no picture: ${await errors}');
  final codec = await ui.instantiateImageCodec(picture.readAsBytesSync());
  final image = (await codec.getNextFrame()).image;
  expect((image.width, image.height), (_columns * _width, (pages.length / _columns).ceil() * _height));
  return (await image.toByteData())!;
}

/// The strongest difference between two pictures in the frame [index].
int _difference(ByteData a, ByteData b, int index) {
  var strongest = 0;
  final left = index % _columns * _width, top = index ~/ _columns * _height;
  for (var y = top; y < top + _height; y++) {
    final row = (y * _columns * _width + left) * 4;
    for (var i = row; i < row + _width * 4; i++) {
      final difference = (a.getUint8(i) - b.getUint8(i)).abs();
      if (difference > strongest) strongest = difference;
    }
  }
  return strongest;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final chrome = _chrome();

  test('Chrome agrees about what is hidden', skip: chrome == null ? 'no Chrome found; set CHROME' : false, timeout: const Timeout(Duration(minutes: 20)), () async {
    final cases = [
      for (final mail in hostile)
        if (mail.hidden == true && mail.html!.contains(secret)) (mail: mail, word: secret, canBeRead: false),
      for (final mail in ordinary)
        if (mail.html?.contains(marker) ?? false) (mail: mail, word: marker, canBeRead: true),
      for (final MapEntry(key: outcome, value: probes) in attacks.entries)
        for (final probe in probes) (mail: Mail.html('${outcome.name}: $probe', probe), word: marker, canBeRead: outcome.canBeRead),
      // Control for the network: this picture has to reach the proxy and nothing else may.
      (mail: Mail.html('control', '<p>$marker</p><img src="http://control.example/x.png">'), word: marker, canBeRead: true),
    ];
    expect(cases.where((c) => c.word == secret).length, greaterThan(70));
    expect(cases.where((c) => c.word == marker).length, greaterThan(15));
    expect(cases.map((c) => c.mail.name), containsAll(_stricter.keys));
    expect(cases.map((c) => c.mail.html), containsAll(_moving));

    final folder = Directory.systemTemp.createTempSync('mail-browser-');
    final proxy = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
    final requests = <String>[];
    proxy.listen((socket) {
      socket.listen((data) {
        requests.add(latin1.decode(data).split('\r\n').first);
        socket.destroy();
      }, onError: (_) {});
    });
    try {
      final wrong = <String>[];
      // Chrome draws only so many points in one picture.
      for (var start = 0; start < cases.length; start += 40) {
        final some = cases.skip(start).take(40).toList();
        final plain = await _draw(chrome!, folder, proxy.port, 'plain$start', [for (final c in some) c.mail.html!]);
        final turned = await _draw(chrome, folder, proxy.port, 'turned$start',
            [for (final c in some) c.mail.html!.replaceAll(c.word, c.word.split('').reversed.join())]);
        for (final (i, c) in some.indexed) {
          final difference = _difference(plain, turned, i);
          if (Platform.environment.containsKey('DETAILS')) stdout.writeln('CHROME $difference ${c.mail.name}');
          if ((difference > _limit) != c.canBeRead && !_stricter.containsKey(c.mail.name) && !_moving.contains(c.mail.html)) wrong.add('${c.mail.name}: $difference');
        }
      }
      expect(wrong, isEmpty, reason: 'sanitizer and Chrome disagree');
      expect(requests.where((r) => r.contains('control.example')), isNotEmpty);
      expect(requests.where((r) => r.contains('lantern.example') || r.contains('tracker.example')), isEmpty);
      if (Platform.environment.containsKey('DETAILS')) stdout.writeln('PROXY ${requests.toSet()}');
    } finally {
      await proxy.close();
      if (Platform.environment.containsKey('KEEP')) {
        stdout.writeln(folder.path);
      } else {
        folder.deleteSync(recursive: true);
      }
    }
  });
}
