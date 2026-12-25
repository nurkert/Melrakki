// SPDX-License-Identifier: AGPL-3.0-or-later
import 'dart:async';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:app/l10n/generated/app_localizations.dart';
import 'package:app/src/app.dart';
import 'package:app/src/media/file_drops.dart';
import 'package:app/src/start/app_controller.dart';
import 'package:app/src/start/environment.dart';
import 'package:app/src/start/local_store.dart';
import 'package:app/src/start/system_links.dart';
import 'package:app_core/app_core.dart';
import 'package:app_matrix/pictures.dart' show isOpeningPicture;
import 'package:app_player/app_player.dart';
import 'package:app_ui/app_ui.dart';
import 'package:app_vault/app_vault.dart';
import 'package:app_vault/testing_vault.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite_common/sqlite_api.dart';

import 'fake_account.dart';
import 'fake_browser.dart';
import 'fake_notices.dart';
import 'fake_sound.dart';
import 'fake_system_files.dart';

const testPassphrase = 'four invented test words';

const phone = Size(390, 844);
const desktop = Size(1280, 800);
const macControls = Rect.fromLTRB(19, 19, 79, 33);

/// The whole app with a real vault in a temporary folder and an invented
/// account behind it.
final class AppTester {
  AppTester._(this.tester, this.root);

  static Future<AppTester> create(WidgetTester tester) async {
    final root = Directory.systemTemp.createTempSync('app-');
    final app = AppTester._(tester, root);
    addTearDown(() async {
      await tester.pumpWidget(const SizedBox());
      if (app.container != null) await app.lock();
      // One picture after the other is opened, also across tests.
      await app.until(() => !isOpeningPicture);
      await tester.runAsync(() async {
        app.container?.dispose();
        await app.computerLocks.close();
        if (root.existsSync()) root.deleteSync(recursive: true);
      });
    });
    return app;
  }

  final WidgetTester tester;
  final Directory root;

  /// Null acts like Linux or an unsigned Mac build.
  TestDeviceKeys? deviceKeys;
  DateTime Function() now = DateTime.now;
  FakeAccount account = FakeAccount();

  /// Called for each opening of the vault, because a closed account is gone.
  FakeAccount Function()? newAccount;

  /// What the account was told to be on, each time it was opened.
  final accountProfiles = <DeviceProfile>[];

  /// What every account finds again, see [FakeAccount.storedDrafts].
  final storedDrafts = <String, Map<String, Draft>>{};

  /// Opening the account waits for this.
  Future<void> Function()? beforeAccount;
  Object? vaultError;
  AccountFailure? accountError;
  // Closed at the end of the test.
  // ignore: close_sinks
  final computerLocks = StreamController<void>.broadcast();
  bool suspendsInBackground = false;

  /// Links given to the browser, and whether it takes them.
  final opened = <Uri>[];
  bool opens = true;

  /// The picture that somebody chooses, and links from other apps.
  Uint8List? picked;

  /// Instead of [picked], for a choice that takes its time.
  Future<Uint8List?>? picking;
  final links = SystemLinks.silent();
  final browser = FakeBrowser();
  final notices = FakeNotices();

  /// Files from the system and to it.
  final files = FakeSystemFiles();
  final drops = FileDrops.silent();

  /// Plays and records without a sound. Null is the real one, which has no
  /// system here.
  FakeSound? sound;

  /// Null is the real one.
  Duration Function()? uptime;
  DateTime Function()? clock;
  Stopwatch Function() newStopwatch = Stopwatch.new;

  /// Null is the one of the profile.
  LockPolicy? policy;

  /// Whether the first page offers the workplace profile. Not in released
  /// builds, so not here either.
  bool offersWorkplace = false;
  ProviderContainer? container;

  /// What the runner says about the window. The default on a Mac has the
  /// system's three buttons in the corner, so every test runs around them.
  Map<String, Object?>? window = defaultTargetPlatform == TargetPlatform.macOS
      ? {
          'drag': true,
          'systemControls': [
            macControls.left,
            macControls.top,
          ].followedBy([macControls.right, macControls.bottom]).toList(),
        }
      : null;
  static const _window = MethodChannel('app/window');
  final windowCalls = <MethodCall>[];

  AppController? get controller =>
      container?.read(appControllerProvider.notifier);
  AppPhase get phase => container!.read(appControllerProvider);

  Directory get vaultFolder => Directory('${root.path}/vault');

  Future<Vault> _vault() =>
      testVault(vaultFolder, deviceKeys: deviceKeys, now: () => now());

  /// Creates a vault without the screens and returns its recovery key.
  /// Without [fill] it is like one that was used before there were profiles.
  Future<String> createVault({
    bool deviceSlot = false,
    Future<void> Function(Database main)? fill,
  }) async => (await tester.runAsync(() async {
    final vault = await _vault();
    final key = vault.newRecoveryKey();
    final session = await vault.create(
      recoveryKey: key.confirm(key.text)!,
      passphrase: testPassphrase,
      deviceSlot: deviceSlot,
      fill: fill ?? LocalStore.open,
    );
    await session.lock();
    await vault.release();
    return key.text;
  }))!;

  Future<void> start({
    Locale locale = const Locale('en'),
    Size size = desktop,
    double textScale = 1,
    Brightness brightness = Brightness.light,
    AppEnvironment? environment,
  }) async {
    tester.view
      ..devicePixelRatio = 2
      ..physicalSize = size * 2;
    tester.platformDispatcher
      ..textScaleFactorTestValue = textScale
      ..platformBrightnessTestValue = brightness;
    addTearDown(tester.view.reset);
    addTearDown(tester.platformDispatcher.clearAllTestValues);
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(_window, (
      call,
    ) async {
      windowCalls.add(call);
      return call.method == 'state' ? window : null;
    });
    addTearDown(
      () => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        _window,
        null,
      ),
    );
    container = ProviderContainer(
      overrides: [
        environmentProvider.overrideWithValue(
          environment ??
              AppEnvironment(
                loadLibraries: () async {},
                openVault: (_) async =>
                    vaultError == null ? _vault() : throw vaultError!,
                openAccount: (profile, _, _) async {
                  accountProfiles.add(profile);
                  await beforeAccount?.call();
                  if (accountError case final failure?) {
                    throw AccountException(failure);
                  }
                  final next = newAccount?.call() ?? account;
                  return account = next
                    ..storedDrafts = (storedDrafts..addAll(next.storedDrafts));
                },
                brightnessFile: () async => File('${root.path}/brightness'),
                openLink: (address) async {
                  opened.add(address);
                  return opens;
                },
                pickPicture: () async => await picking ?? picked,
                links: links,
                browserGate: browser,
                notices: notices,
                files: files,
                drops: drops,
                openPlayer: sound?.open ?? AppPlayer.new,
                uptime: () => (uptime ?? timeSinceBoot)(),
                now: () => (clock ?? DateTime.now)(),
                newStopwatch: newStopwatch,
                policy: policy,
                offersWorkplace: offersWorkplace,
                computerLocks: computerLocks.stream,
                suspendsInBackground: suspendsInBackground,
              ),
        ),
      ],
    );
    await _show(App(locale: locale));
    // Files are not read in the time of a test.
    await tester.runAsync(
      () => precacheImage(
        const AssetImage('linux/icons/app-256.png'),
        tester.element(find.byType(App)),
      ),
    );
    await until(() => phase is! Starting);
  }

  Future<void> _show(Widget child) => tester.pumpWidget(
    RepaintBoundary(
      key: _boundary,
      child: UncontrolledProviderScope(
        container: container!,
        child: DefaultTextStyle(
          // Without a font of its own, a text in a test is drawn as boxes.
          style: Platform.environment['PICTURES'] == null
              ? const TextStyle()
              : _pictureStyle,
          child: child,
        ),
      ),
    ),
  );

  /// Shows [screen] alone and from right to left, after [start]. No language
  /// of the app is written that way yet.
  Future<void> showMirrored(Widget screen) async {
    await _show(
      WidgetsApp(
        color: AppColors.light.accent,
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        debugShowCheckedModeBanner: false,
        builder: (_, _) => Directionality(
          textDirection: TextDirection.rtl,
          child: AppTheme(
            // The window has it in the app.
            child: Builder(
              builder: (context) => ColoredBox(
                color: AppTheme.of(context).colors.window,
                child: Overlay.wrap(child: screen),
              ),
            ),
          ),
        ),
      ),
    );
    await settle();
  }

  /// Lets files and the vault work until [condition] holds, then settles.
  Future<void> until(bool Function() condition) async {
    for (var i = 0; !condition(); i++) {
      if (i > 500) fail('waited too long');
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 10)),
      );
      await tester.pump(const Duration(milliseconds: 10));
    }
    await settle();
  }

  /// A few frames: longer than every animation, but a spinner never ends.
  Future<void> settle() async {
    for (var i = 0; i < 9; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }
  }

  Future<void> unlock() async {
    await tester.enterText(find.byType(EditableText), testPassphrase);
    await tester.testTextInput.receiveAction(TextInputAction.done);
    await until(() => phase is Unlocked || phase is AccountNotOpened);
  }

  /// Locks and waits until every file is closed.
  Future<void> lock() async {
    var isClosed = false;
    unawaited(controller!.lock());
    unawaited(controller!.closed.whenComplete(() => isClosed = true));
    await until(() => isClosed);
  }

  Future<void> tap(Finder finder) async {
    await tester.ensureVisible(finder);
    await tester.tap(finder);
    await settle();
  }

  Future<void> press(String label) =>
      tap(find.widgetWithText(AppButton, label));

  final _boundary = GlobalKey();

  /// Writes what is on the screen to the folder in PICTURES, for looking at.
  /// [isCut] says that a scrolled edge cuts through something to press.
  Future<void> picture(String name, {bool isCut = false}) async {
    // A finger needs room on every screen.
    if (isTouchPlatform && !isCut) {
      await expectLater(
        tester,
        meetsGuideline(iOSTapTargetGuideline),
        reason: name,
      );
    }
    final folder = Platform.environment['PICTURES'];
    if (folder == null) return;
    final boundary =
        _boundary.currentContext!.findRenderObject()! as RenderRepaintBoundary;
    void repaint(RenderObject object) {
      object
        ..markNeedsPaint()
        ..visitChildren(repaint);
      // Fields do not take the font from around them.
      if (object is RenderEditable) {
        object.text = TextSpan(style: _pictureStyle, children: [?object.text]);
      }
    }

    // Tests also draw shadows as lines, and check that at the end.
    debugDisableShadows = false;
    repaint(boundary);
    await tester.pump();
    // The letters are narrower now. A field that had to be moved to show its end
    // would still be moved, and cut the beginning of a text that fits.
    void straighten(RenderObject object) {
      if (object case RenderEditable(offset: final ScrollPosition position)
          when position.pixels > position.maxScrollExtent) {
        position.jumpTo(position.maxScrollExtent);
      }
      object.visitChildren(straighten);
    }

    straighten(boundary);
    await tester.pump();
    debugDisableShadows = true;
    await tester.runAsync(() async {
      final image = await boundary.toImage(pixelRatio: 2);
      final data = await image.toByteData(format: ui.ImageByteFormat.png);
      File('$folder/$name.png').writeAsBytesSync(data!.buffer.asUint8List());
      image.dispose();
    });
  }
}

/// Real letters for [AppTester.picture]; tests otherwise draw boxes.
Future<void> loadPictureFont() async {
  for (final (variable, family) in [
    ('PICTURE_FONT', _pictureFont),
    // For keys to compare, see AppKeySheet.
    ('PICTURE_KEY_FONT', 'Menlo'),
    ('PICTURE_EMOJI_FONT', _emojiFont),
  ]) {
    final path = Platform.environment[variable];
    if (path == null) continue;
    final bytes = File(path).readAsBytesSync();
    await (FontLoader(
      family,
    )..addFont(Future.value(ByteData.sublistView(bytes)))).load();
  }
}

const _pictureFont = 'picture';
const _emojiFont = 'picture emoji';
const _pictureStyle = TextStyle(
  fontFamily: _pictureFont,
  fontFamilyFallback: [_emojiFont],
);
