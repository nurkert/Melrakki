// SPDX-License-Identifier: AGPL-3.0-or-later
import 'package:app/src/notices/system_notices.dart';
import 'package:app_core/app_core.dart';

/// A system that only remembers what it would show.
final class FakeNotices extends SystemNotices {
  FakeNotices() : super.base();

  NoticePermission allows = NoticePermission.granted;

  /// What somebody answers to the system.
  NoticePermission answer = NoticePermission.granted;

  /// By ID, the oldest first.
  final shown = <String, NoticeWords>{};
  final calls = <String>[];

  List<String> get lines => [
    for (final words in shown.values)
      [words.title, words.text].where((t) => t.isNotEmpty).join(' | '),
  ];

  /// Somebody clicks on the notice, which goes on most systems.
  void click(String title, {bool stays = false}) {
    final id = shown.keys.firstWhere((id) => shown[id]!.title == title);
    if (!stays) shown.remove(id);
    opened.value = id;
  }

  @override
  Future<NoticePermission> permission() async => allows;

  @override
  Future<NoticePermission> ask() async {
    calls.add('ask');
    return allows = answer;
  }

  @override
  Future<void> openSettings() async => calls.add('settings');

  @override
  Future<void> show(String id, NoticeWords words, NoticeAlert alert) async {
    calls.add(alert.name);
    shown[id] = words;
  }

  @override
  Future<void> withdraw(String id) async => shown.remove(id);

  /// The system takes as long as this to withdraw everything.
  Future<void>? withdrawing;

  @override
  Future<void> withdrawAll() async {
    await withdrawing;
    shown.clear();
  }
}
