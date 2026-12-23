// SPDX-License-Identifier: AGPL-3.0-or-later
/// Measures how long mails of 1 MB block the interface isolate, prints the
/// numbers and ends. Run it in profile mode, see README.md.
///
/// A timer alone is no measure: macOS calls it up to 20 ms late while the
/// isolate is free. So a pause is measured in two ways without one:
/// - the isolate sends messages to itself without end; the longest time between two
///   is the longest time in which it could do nothing else;
/// - another isolate asks it something every few milliseconds, which leaves it
///   asleep in between; the longest time until an answer counts.
/// The delay of a timer is printed for comparison.
library;

import 'dart:async';
import 'dart:convert';
import 'dart:developer' show Timeline;
import 'dart:io';
import 'dart:isolate';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter/scheduler.dart';

import 'blocks.dart';
import 'mail_reader.dart';
import 'mail_view.dart';

const _size = 1 << 20;
const _runs = 5;
const _details = bool.fromEnvironment('DETAILS');

Uint8List _mail(String type, String Function(int) piece) {
  final body = StringBuffer();
  for (var i = 0; body.length < _size; i++) {
    body.write(piece(i));
  }
  final encoded = base64.encode(utf8.encode(body.toString())).replaceAllMapped(RegExp('.{76}'), (m) => '${m[0]}\r\n');
  return utf8.encode('From: a@lantern.example\r\nSubject: Large\r\nMIME-Version: 1.0\r\n'
      'Content-Type: $type; charset=utf-8\r\nContent-Transfer-Encoding: base64\r\n\r\n$encoded\r\n');
}

final _mails = {
  'newsletter': _mail('text/html', (i) => '''
<table role="presentation"><tr><td style="padding:20px;color:#333"><h2>Article $i</h2><p>A paragraph with <b>bold</b> words, <i>more</i>
and a <a href="https://lantern.example/$i">link $i</a>, long enough to need more than one line on a usual screen.</p>
<ul><li>First</li><li>Second</li></ul><img src="https://img.lantern.example/$i.jpg" alt="Picture $i"></td></tr></table>'''),
  'one table': _mail('text/html', (i) => '${i == 0 ? '<table><tr><th>No</th><th>Item</th><th>Price</th></tr>' : ''}<tr><td>$i</td><td>Invented item $i</td><td>€${i % 90}</td></tr>'),
  'one paragraph': _mail('text/html', (i) => i == 0 ? '<p>' : 'word$i <b>bold</b> '),
  'plain text': _mail('text/plain', (i) => 'Line $i of a long plain text with nothing special in it.\n'),
  'one word': _mail('text/plain', (i) => 'x' * 1000),
};

/// Sends the time to [port] every few milliseconds.
void _ask(SendPort port) => Timer.periodic(const Duration(milliseconds: 1), (_) => port.send(Timeline.now));

/// Longest pauses in microseconds while [work] runs.
Future<({T result, int busy, int answer, int timer})> _watch<T>(Future<T> Function() work, {required bool busy}) async {
  var longest = 0, answer = 0, late = 0, last = Timeline.now, beat = Timeline.now;
  final port = RawReceivePort();
  Isolate? other;
  if (busy) {
    port.handler = (_) {
      final now = Timeline.now;
      longest = math.max(longest, now - last);
      last = now;
      port.sendPort.send(null);
    };
    port.sendPort.send(null);
  } else {
    port.handler = (Object? sent) => answer = math.max(answer, Timeline.now - (sent! as int));
    other = await Isolate.spawn(_ask, port.sendPort);
  }
  beat = Timeline.now;
  final timer = Timer.periodic(const Duration(milliseconds: 1), (_) {
    final now = Timeline.now;
    late = math.max(late, now - beat);
    beat = now;
  });
  final result = await work();
  if (busy) longest = math.max(longest, Timeline.now - last);
  // Questions that are still waiting count as well.
  if (!busy) await Future<void>.delayed(const Duration(milliseconds: 5));
  timer.cancel();
  other?.kill(priority: Isolate.immediate);
  port.close();
  return (result: result, busy: longest, answer: answer, timer: late);
}

void main() => runApp(const MaterialApp(home: Material(child: _Bench())));

class _Bench extends StatefulWidget {
  const _Bench();

  @override
  State<_Bench> createState() => _BenchState();
}

class _BenchState extends State<_Bench> {
  final _scroll = ScrollController();
  final _frames = <FrameTiming>[];
  RenderedMail? _shown;

  @override
  void initState() {
    super.initState();
    SchedulerBinding.instance.addTimingsCallback(_frames.addAll);
    unawaited(_run());
  }

  /// macOS draws nothing for a window that is covered or on a dark display.
  /// Such a run measures nothing, so it ends with an error.
  Never _noFrames() {
    stdout.writeln('BENCH invalid: the window gets no frames');
    exit(3);
  }

  Future<void> _frame() => SchedulerBinding.instance.endOfFrame.timeout(const Duration(seconds: 10), onTimeout: _noFrames);

  Future<void> _run() async {
    await Future<void>.delayed(const Duration(seconds: 2));
    stdout.writeln('BENCH mail | ready ms | longest pause ms | longest answer ms | latest timer ms | longest build ms | 99 % build ms | lines');
    String ms(num us) => (us / 1000).toStringAsFixed(1);
    // What the machine does to an idle isolate; other programs show up here, too.
    Future<void> nothing() => Future<void>.delayed(const Duration(seconds: 3));
    final free = await _watch(nothing, busy: true), asleep = await _watch(nothing, busy: false);
    stdout.writeln('BENCH nothing, for comparison | - | ${ms(free.busy)} | ${ms(asleep.answer)} | ${ms(math.max(free.timer, asleep.timer))}');
    // The first pass warms up; its numbers are printed, too.
    for (final name in ['newsletter', ..._mails.keys]) {
      final ready = <int>[], pauses = <int>[], answers = <int>[], timers = <int>[], builds = <int>[];
      var lines = 0;
      for (var run = 0; run < _runs; run++) {
        _frames.clear();
        final total = Stopwatch()..start();
        final watched = await _watch(() => renderMail(_mails[name]!), busy: true);
        final mail = watched.result;
        ready.add(total.elapsedMilliseconds);
        pauses.add(watched.busy);
        timers.add(watched.timer);
        setState(() => _shown = mail);
        await _frame();
        lines = mail.lines.length;
        // Quick scrolling builds new lines in every frame.
        await _scroll
            .animateTo(30000, duration: const Duration(seconds: 2), curve: Curves.linear)
            .timeout(const Duration(seconds: 20), onTimeout: _noFrames);
        await Future<void>.delayed(const Duration(milliseconds: 1200));
        if (mail.fallback) stdout.writeln('BENCH $name fell back to source');
        builds.addAll(_frames.map((f) => f.buildDuration.inMicroseconds));
        setState(() => _shown = null);
        await _frame();
        // The same once more with a sleeping isolate; ends before anything is drawn.
        final asked = await _watch(() => renderMail(_mails[name]!), busy: false);
        answers.add(asked.answer);
        timers.add(asked.timer);
        await Future<void>.delayed(const Duration(milliseconds: 300));
      }
      builds.sort();
      if (_details) stdout.writeln('RUNS $name ready $ready pauses $pauses answers $answers timers $timers');
      stdout.writeln('BENCH $name | ${ready.reduce(math.min)}-${ready.reduce(math.max)} | ${ms(pauses.reduce(math.max))} | ${ms(answers.reduce(math.max))} | ${ms(timers.reduce(math.max))} | '
          '${ms(builds.last)} | ${ms(builds[builds.length * 99 ~/ 100])} | $lines (${builds.length} frames)');
    }
    exit(0);
  }

  @override
  Widget build(BuildContext context) => _shown == null ? const SizedBox() : MailView(_shown!, controller: _scroll);
}
