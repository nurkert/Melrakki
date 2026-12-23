// SPDX-License-Identifier: AGPL-3.0-or-later
import 'dart:async';
import 'dart:io';

import 'package:app_vault/app_vault.dart';
import 'package:app_vault/src/lock/time_since_boot.dart';
import 'package:fake_async/fake_async.dart';
import 'package:flutter_test/flutter_test.dart';

class FakeTarget implements LockTarget {
  final calls = <String>[];

  /// Set to make [suspend] take until it completes.
  Completer<void>? suspending;

  @override
  Future<void> suspend() async {
    calls.add('suspend');
    await suspending?.future;
  }

  @override
  Future<void> resume() async => calls.add('resume');

  @override
  Future<void> lock() async => calls.add('lock');
}

/// A computer with both clocks. [run] passes time while the app runs.
class FakeComputer {
  FakeComputer(this.async);

  final FakeAsync async;
  DateTime now = DateTime.utc(2030);
  Duration uptime = Duration.zero;
  Duration? idle;

  void run(Duration time) {
    const step = Duration(seconds: 1);
    for (var passed = Duration.zero; passed < time; passed += step) {
      now = now.add(step);
      uptime += step;
      if (idle case final before?) idle = before + step;
      async.elapse(step);
    }
  }

  /// Time passes, but timers do not run. The second clock should.
  void sleep(Duration time, {bool uptimeRuns = false}) {
    now = now.add(time);
    if (uptimeRuns) uptime += time;
  }
}

void main() {
  late FakeTarget target;
  setUp(() => target = FakeTarget());

  void simulate(
    LockPolicy policy,
    void Function(FakeComputer computer, AutoLock lock) body, {
    bool reportsIdle = false,
  }) => fakeAsync((async) {
    final computer = FakeComputer(async);
    final lock = AutoLock(
      target,
      policy: policy,
      now: () => computer.now,
      uptime: () => computer.uptime,
      systemIdle: reportsIdle ? () => computer.idle : null,
    );
    body(computer, lock);
    async.flushMicrotasks();
  });

  const second = Duration(seconds: 1);
  const minute = Duration(minutes: 1);

  for (final (policy, limit) in [
    (LockPolicy.personal, minute * 5),
    (LockPolicy.workplace, minute),
  ]) {
    test('locks ${limit.inMinutes} min after the last use', () {
      simulate(policy, (computer, lock) {
        computer.run(limit - second);
        lock.used();
        computer.run(limit - second);
        expect(target.calls, isEmpty);
        expect(lock.mayShow, isTrue);
        computer.run(second);
        expect(target.calls, ['lock']);
        expect(lock.isLocked, isTrue);
        expect(lock.mayShow, isFalse);
        computer.run(limit * 2);
        lock.used();
        expect(target.calls, ['lock']);
      });
    });
  }

  test('work in other programs keeps a private computer open', () {
    simulate(LockPolicy.personal, reportsIdle: true, (computer, lock) {
      for (var i = 0; i < 60; i++) {
        computer.idle = Duration.zero;
        computer.run(minute);
      }
      expect(target.calls, isEmpty);
      computer.run(minute * 4 - second);
      expect(target.calls, isEmpty);
      computer.run(second);
      expect(target.calls, ['lock']);
    });
  });

  test('the workplace profile ignores work in other programs', () {
    simulate(LockPolicy.workplace, reportsIdle: true, (computer, lock) {
      computer.idle = Duration.zero;
      computer.run(minute);
      expect(target.calls, ['lock']);
    });
  });

  test('without a report of the system the last use of the app counts', () {
    simulate(LockPolicy.personal, reportsIdle: true, (computer, lock) {
      computer.run(minute * 5);
      expect(target.calls, ['lock']);
    });
  });

  test('locks at once when told to, and only once', () {
    simulate(LockPolicy.personal, (computer, lock) {
      unawaited(lock.lock());
      unawaited(lock.lock());
      expect(lock.mayShow, isFalse);
      computer.run(second);
      expect(target.calls, ['lock']);
    });
  });

  group('after sleep', () {
    for (final uptimeRuns in [true, false]) {
      test('the click that wakes it locks, uptime runs: $uptimeRuns', () {
        simulate(LockPolicy.personal, reportsIdle: true, (computer, lock) {
          computer
            ..run(second)
            ..sleep(minute * 5, uptimeRuns: uptimeRuns)
            ..idle = Duration.zero;
          lock.used();
          computer.run(second);
          expect(target.calls, ['lock']);
        });
      });
    }

    test('the timer locks even if mouse and keyboard are in use', () {
      simulate(LockPolicy.personal, reportsIdle: true, (computer, lock) {
        computer
          ..sleep(minute * 60)
          ..idle = Duration.zero
          ..run(minute * 3);
        expect(target.calls, ['lock']);
      });
    });
  });

  group('clock changes', () {
    test('set back by an hour locks, by seconds does not', () {
      simulate(LockPolicy.personal, (computer, lock) {
        computer.now = computer.now.subtract(second * 5);
        lock.used();
        computer.run(second);
        expect(target.calls, isEmpty);
        computer.now = computer.now.subtract(const Duration(hours: 1));
        lock.used();
        computer.run(second);
        expect(target.calls, ['lock']);
      });
    });

    test('set back while asleep does not hide the sleep', () {
      simulate(LockPolicy.personal, (computer, lock) {
        unawaited(lock.background());
        computer.run(second);
        computer
          ..sleep(minute * 60)
          ..now = computer.now.subtract(minute * 70);
        bool? shown;
        unawaited(lock.foreground().then((value) => shown = value));
        computer.async.flushMicrotasks();
        expect(shown, isFalse);
        expect(target.calls, ['suspend', 'lock']);
      });
    });

    test('set back by less than it slept locks as well', () {
      simulate(LockPolicy.personal, (computer, lock) {
        unawaited(lock.background());
        computer
          ..run(second)
          ..sleep(minute * 480, uptimeRuns: true)
          ..now = computer.now.subtract(minute * 478);
        bool? shown;
        unawaited(lock.foreground().then((value) => shown = value));
        computer.async.flushMicrotasks();
        expect(shown, isFalse);
        expect(target.calls, ['suspend', 'lock']);
      });
    });

    test('small steps back gain no time', () {
      simulate(LockPolicy.workplace, (computer, lock) {
        for (var i = 0; i < 6; i++) {
          computer.now = computer.now.subtract(second * 9);
          computer.run(second * 10);
        }
        expect(target.calls, ['lock']);
      });
    });

    test('set forward locks', () {
      simulate(LockPolicy.personal, (computer, lock) {
        computer.now = computer.now.add(const Duration(days: 1));
        computer.run(minute * 3);
        expect(target.calls, ['lock']);
      });
    });
  });

  group('in the background of a phone', () {
    test('files close at once; a short absence needs no unlock', () {
      simulate(LockPolicy.personal, (computer, lock) {
        unawaited(lock.background());
        expect(lock.mayShow, isFalse);
        computer
          ..run(second)
          ..sleep(minute * 4);
        lock.used(); // Hidden, so this is no use.
        bool? shown;
        unawaited(lock.foreground().then((value) => shown = value));
        expect(lock.mayShow, isFalse, reason: 'not before the check');
        computer.async.flushMicrotasks();
        expect(shown, isTrue);
        expect(lock.mayShow, isTrue);
        expect(target.calls, ['suspend', 'resume']);
        computer.run(minute * 5 - second);
        expect(target.calls, hasLength(2));
        computer.run(second);
        expect(target.calls.last, 'lock');
      });
    });

    test('a long absence locks before anything is shown', () {
      simulate(LockPolicy.personal, (computer, lock) {
        unawaited(lock.background());
        computer.run(second);
        computer.sleep(minute * 5);
        bool? shown;
        unawaited(lock.foreground().then((value) => shown = value));
        computer.async.flushMicrotasks();
        expect(shown, isFalse);
        expect(lock.mayShow, isFalse);
        expect(target.calls, ['suspend', 'lock']);
      });
    });

    test('a phone that lets the app run locks there after the limit', () {
      simulate(LockPolicy.workplace, (computer, lock) {
        unawaited(lock.background());
        computer.run(minute);
        expect(target.calls, ['suspend', 'lock']);
        unawaited(lock.foreground());
        computer.run(second);
        expect(target.calls, ['suspend', 'lock']);
        unawaited(lock.background());
        computer.run(second);
        expect(target.calls, ['suspend', 'lock']);
      });
    });

    test('back and away again while files close shows nothing', () {
      simulate(LockPolicy.personal, (computer, lock) {
        target.suspending = Completer();
        unawaited(lock.background());
        bool? shown;
        unawaited(lock.foreground().then((value) => shown = value));
        unawaited(lock.background());
        computer.async.flushMicrotasks();
        expect(shown, isNull);
        target.suspending!.complete();
        computer.async.flushMicrotasks();
        expect(shown, isFalse);
        expect(lock.mayShow, isFalse);
        expect(target.calls, ['suspend', 'suspend']);
      });
    });
  });

  test('works with the real clocks', () async {
    final lock = AutoLock(
      target,
      policy: const LockPolicy(
        Duration(milliseconds: 50),
        countsSystemUse: false,
      ),
    );
    expect(lock.isLocked, isFalse);
    expect(lock.uptime, same(timeSinceBoot));
    await Future<void>.delayed(const Duration(milliseconds: 200));
    expect(target.calls, ['lock']);
  });

  test('the clock that cannot be set counts sleep', () async {
    // What the system says, sleep included.
    final Duration expected;
    if (Platform.isMacOS) {
      final text = Process.runSync('sysctl', ['-n', 'kern.boottime']).stdout;
      final seconds = RegExp(r'sec = (\d+)').firstMatch('$text')!.group(1)!;
      expected = DateTime.now().difference(
        DateTime.fromMillisecondsSinceEpoch(int.parse(seconds) * 1000),
      );
    } else if (Platform.isLinux) {
      final text = File('/proc/uptime').readAsStringSync().split(' ').first;
      expected = Duration(milliseconds: (double.parse(text) * 1000).round());
    } else {
      return markTestSkipped('no second source');
    }
    final actual = timeSinceBoot();
    // The clock of the system is corrected now and then, by seconds per day.
    final tolerance = const Duration(seconds: 5) + expected * 0.001;
    expect((actual - expected).abs(), lessThan(tolerance));
    await Future<void>.delayed(const Duration(milliseconds: 20));
    expect(
      timeSinceBoot() - actual,
      greaterThanOrEqualTo(const Duration(milliseconds: 20)),
    );
  });
}
