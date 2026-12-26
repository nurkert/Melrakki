// SPDX-License-Identifier: AGPL-3.0-or-later
// Renders all components to a picture for a look by eye. Not part of the
// normal tests, because system fonts differ between machines. Run with:
// flutter test tool_test/catalog_test.dart --update-goldens
import 'dart:io';

import 'package:app_ui/app_ui.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

Widget _catalog(Brightness brightness) => AppTheme(
  settings: AppearanceSettings(brightness: brightness),
  child: Builder(
    builder: (context) {
      final theme = AppTheme.of(context);
      return DefaultTextStyle.merge(
        style: const TextStyle(fontFamily: 'Catalog'),
        child: Container(
          color: theme.colors.pane,
          padding: const EdgeInsets.all(20),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              AppSegmented(
                options: const {0: 'Alle', 1: 'Persönlich', 2: 'Vorgänge'},
                value: 0,
                onChanged: (_) {},
              ),
              const SizedBox(height: 12),
              for (final (i, (name, text, look, unread)) in const [
                ('Lena Brandt', 'Bin um sieben da', ServiceLook.whatsapp, 0),
                (
                  'Mira Yılmaz',
                  'Ich bringe das Raclette mit',
                  ServiceLook.signal,
                  2,
                ),
                ('Jonas Weber', 'Perfekt, danke dir', ServiceLook.telegram, 0),
                (
                  'Stadtwerke',
                  'Rechnung Dezember, 64,20 €',
                  ServiceLook.mail,
                  12,
                ),
              ].indexed)
                AppConversationTile(
                  avatar: AppAvatar(
                    id: name,
                    name: name,
                    service: look,
                    icon: look == ServiceLook.mail ? AppIcons.bolt : null,
                    ground: i == 1 ? theme.colors.selected : null,
                  ),
                  name: name,
                  preview: text,
                  time: '18:0$i',
                  unread: unread,
                  unreadLabel: '$unread',
                  muted: i == 3,
                  mutedLabel: 'Stumm',
                  selected: i == 1,
                  onPressed: () {},
                ),
              AppSearchHit(
                avatar: const AppAvatar(id: 'Mira', name: 'Mira Yılmaz'),
                name: 'Mira Yılmaz',
                time: '18:09',
                sender: 'Du: ',
                text: 'Wer bringt das Raclette mit?',
                found: const [TextRange(start: 15, end: 23)],
                label: '',
                onPressed: () {},
              ),
              const SizedBox(height: 12),
              AppFindBar(
                controller: TextEditingController(text: 'Raclette'),
                focusNode: FocusNode(),
                label: 'Unterhaltung durchsuchen',
                count: '3 von 27',
                above: (label: '', shortcut: const [], onPressed: () {}),
                below: (label: '', shortcut: const [], onPressed: null),
                closeLabel: '',
                onChanged: (_) {},
                onClose: () {},
              ),
              const SizedBox(height: 12),
              Row(
                children: [
                  for (final keys in const [
                    ['⌘', 'K'],
                    <String>[],
                  ])
                    AppKeyRecorder(
                      label: '',
                      keys: keys,
                      noneLabel: 'keine',
                      recordingLabel: 'Taste drücken',
                      keysOf: (_) => const [],
                      isRecording: false,
                      onRecording: (_) {},
                      onCombo: (_) {},
                      onClear: () {},
                    ),
                ],
              ),
              const SizedBox(height: 16),
              Row(
                children: [
                  AppButton(
                    label: 'Senden',
                    kind: AppButtonKind.primary,
                    autofocus: true,
                    onPressed: () {},
                  ),
                  const SizedBox(width: 12),
                  AppButton(
                    label: 'Anrufen',
                    icon: AppIcon(AppIcons.phone),
                    onPressed: () {},
                  ),
                  const SizedBox(width: 12),
                  const AppButton(label: 'Aus', onPressed: null),
                ],
              ),
              const SizedBox(height: 16),
              const AppKeyCaps(['⌘', '⇧', 'F']),
              const SizedBox(height: 16),
              AppLaneTabs(
                label: 'Spuren',
                tabs: [
                  for (final (i, name) in [
                    'Unterhaltung',
                    'Kaution',
                    'Schlitten',
                  ].indexed)
                    AppLaneTab(
                      id: i,
                      name: name,
                      label: name,
                      color: theme.laneColor(i),
                      icon: i == 0 ? AppIcons.chat : AppIcons.thread,
                      letter: i == 0 ? null : name[0],
                      count: i == 2 ? 3 : 0,
                    ),
                ],
                selected: 1,
                onSelected: (_) {},
              ),
              const SizedBox(height: 16),
              Wrap(
                spacing: 10,
                runSpacing: 10,
                children: [
                  for (final icon in [
                    AppIcons.phone,
                    AppIcons.video,
                    AppIcons.play,
                    AppIcons.pause,
                    AppIcons.plus,
                    AppIcons.edit,
                    AppIcons.lock,
                    AppIcons.search,
                    AppIcons.info,
                    AppIcons.back,
                    AppIcons.close,
                    AppIcons.send,
                    AppIcons.smile,
                    AppIcons.mic,
                    AppIcons.reply,
                    AppIcons.replyAll,
                    AppIcons.forward,
                    AppIcons.archive,
                    AppIcons.shield,
                    AppIcons.moon,
                    AppIcons.box,
                    AppIcons.train,
                    AppIcons.bolt,
                    AppIcons.newspaper,
                    AppIcons.chevronDown,
                    AppIcons.rules,
                    AppIcons.group,
                    AppIcons.link,
                    AppIcons.chat,
                    AppIcons.thread,
                  ])
                    AppIcon(icon, size: 24, color: theme.colors.text),
                ],
              ),
            ],
          ),
        ),
      );
    },
  ),
);

void main() {
  testWidgets('catalog', (tester) async {
    final font = File(Platform.environment['CATALOG_FONT']!).readAsBytesSync();
    await (FontLoader(
      'Catalog',
    )..addFont(Future.value(ByteData.sublistView(font)))).load();
    tester.view
      ..physicalSize = const Size(1520, 1460)
      ..devicePixelRatio = 2;
    FocusManager.instance.highlightStrategy =
        FocusHighlightStrategy.alwaysTraditional;
    await tester.pumpWidget(
      WidgetsApp(
        color: AppColors.light.accent,
        builder: (_, _) => Row(
          children: [
            for (final b in Brightness.values.reversed)
              Expanded(child: _catalog(b)),
          ],
        ),
      ),
    );
    await tester.pumpAndSettle();
    await expectLater(
      find.byType(Row).first,
      matchesGoldenFile('build/catalog.png'),
    );
  });
}
