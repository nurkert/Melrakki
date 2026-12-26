// SPDX-License-Identifier: AGPL-3.0-or-later
import 'dart:async';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:app_core/app_core.dart';
import 'package:app_matrix/pictures.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../chats/session_providers.dart';

/// Which picture it is, and how large it was opened.
typedef PictureName = ({
  String chatId,
  String messageKey,
  AttachmentPart part,
  int longest,
});

/// A picture that is ready to be drawn. Whoever got it disposes it; the memory
/// goes once nobody has it any more.
final class OpenedPicture {
  OpenedPicture(this.image, {this.isMoving = false});

  final ui.Image image;

  /// It is the first of several frames, see [PictureStore.frames].
  final bool isMoving;

  int get _bytes => image.width * image.height * 4;

  OpenedPicture _copy() => OpenedPicture(image.clone(), isMoving: isMoving);

  void dispose() => image.dispose();
}

/// Somebody who waits for a picture, see [PictureStore.open].
final class PictureRequest {
  PictureRequest._(
    this._name,
    this._file,
    this._maxPixels,
    this._isKept,
    this._isOwn,
    this._onDone,
  );

  final PictureName _name;
  final AttachmentFile _file;
  final int _maxPixels;
  final bool _isKept;
  final bool _isOwn;
  final void Function(OpenedPicture? picture) _onDone;
  bool _isCancelled = false;

  /// Nobody waits any more, for example because it left the screen.
  void cancel() => _isCancelled = true;
}

/// Whose turn it is to move. Each animation holds a frame of up to 16 MB for its
/// decoder, however small its file is, so a chat full of them would fill the
/// memory.
final class MovingPlaces {
  static const _most = 4;
  final _taken = <VoidCallback>{};
  final _waiting = <VoidCallback>{};

  /// Whether somebody may play now, whose [onFree] is called otherwise when it
  /// is time to ask again. One that [isAsked] for by a press always may.
  bool take(VoidCallback onFree, {bool isAsked = false}) {
    if (_taken.contains(onFree)) return true;
    if (!isAsked && _taken.length >= _most) {
      _waiting.add(onFree);
      return false;
    }
    _waiting.remove(onFree);
    return _taken.add(onFree);
  }

  /// Also for one that no longer waits.
  void leave(VoidCallback onFree) {
    _waiting.remove(onFree);
    if (!_taken.remove(onFree)) return;
    for (final next in _waiting.take(math.max(0, _most - _taken.length))) {
      scheduleMicrotask(next);
    }
  }
}

/// Opens the pictures of messages, one after the other, and keeps those that
/// were seen last as long as there is room. Everything goes with the lock.
///
/// The one that was asked for last comes first: that is where somebody looks
/// who scrolls fast.
final class PictureStore {
  PictureStore({this.room = 64 * 1024 * 1024, this.openCodec = openPicture});

  /// Bytes of opened pictures that are kept without being on the screen. About
  /// two screens of them, and little beside what the system takes for the app.
  final int room;

  @visibleForTesting
  final Future<ui.Codec> Function(
    AttachmentFile file, {
    required int longest,
    int maxPixels,
  })
  openCodec;

  final places = MovingPlaces();

  /// The one that was used last at the end.
  final _kept = <PictureName, OpenedPicture>{};
  final _colours = <String, ui.Image?>{};
  final _waiting = <PictureRequest>[];
  int _bytes = 0;
  bool _isOpening = false;
  bool _isClosed = false;

  /// All sizes that are asked for, so that a slightly wider window does not
  /// open everything again.
  static const _steps = [256, 512, 1024, 2048, 4096, 8192];

  static int stepFor(double pixels) =>
      _steps.firstWhere((s) => s >= pixels, orElse: () => _steps.last);

  /// The number of bytes that are kept.
  @visibleForTesting
  int get bytes => _bytes;

  /// The picture if it is still there: then it can be drawn at once.
  OpenedPicture? find(PictureName name) {
    final kept = _kept.remove(name);
    if (kept == null) return null;
    _kept[name] = kept;
    return kept._copy();
  }

  /// The best size of a picture that is there, to begin with.
  OpenedPicture? findAny(String chatId, String messageKey) {
    PictureName? best;
    for (final name in _kept.keys) {
      if (name.chatId == chatId &&
          name.messageKey == messageKey &&
          (best == null || name.longest > best.longest)) {
        best = name;
      }
    }
    return best == null ? null : find(best);
  }

  /// Calls [onDone] with the picture, or with null if it is none. Not if the
  /// request was cancelled. A very large one is not worth keeping: it would
  /// push out everything else. One that [isOwn] was chosen by the user and may
  /// be larger, see [ownPicture].
  PictureRequest open(
    PictureName name,
    AttachmentFile file, {
    int maxPixels = 50 * 1000 * 1000,
    bool isKept = true,
    bool isOwn = false,
    required void Function(OpenedPicture? picture) onDone,
  }) {
    final request = PictureRequest._(
      name,
      file,
      maxPixels,
      isKept,
      isOwn,
      onDone,
    );
    if (!_isClosed) {
      _waiting.add(request);
      unawaited(_work());
    }
    return request;
  }

  Future<void> _work() async {
    if (_isOpening) return;
    _isOpening = true;
    // What was asked for in the same moment belongs to the same screen.
    await Future<void>.delayed(Duration.zero);
    while (_waiting.isNotEmpty && !_isClosed) {
      final request = _waiting.removeLast();
      if (request._isCancelled) continue;
      var picture = find(request._name);
      if (picture == null) {
        picture = await _open(request);
        if (_isClosed) {
          picture?.dispose();
          break;
        }
        if (picture != null && request._isKept) {
          _keep(request._name, picture._copy());
        }
      }
      request._isCancelled ? picture?.dispose() : request._onDone(picture);
    }
    _isOpening = false;
  }

  Future<OpenedPicture?> _open(PictureRequest request) async {
    ui.Codec? codec;
    try {
      if (request._isOwn) {
        final (:image, :isMoving) = await ownPicture(
          request._file,
          longest: request._name.longest,
        );
        return OpenedPicture(image, isMoving: isMoving);
      }
      codec = await openCodec(
        request._file,
        longest: request._name.longest,
        maxPixels: request._maxPixels,
      );
      final frame = await codec.getNextFrame();
      return OpenedPicture(frame.image, isMoving: codec.frameCount > 1);
    } catch (_) {
      // Whatever is wrong with it, it is not drawn.
      return null;
    } finally {
      codec?.dispose();
    }
  }

  void _keep(PictureName name, OpenedPicture picture) {
    final old = _kept.remove(name);
    if (old != null) {
      _bytes -= old._bytes;
      old.dispose();
    }
    _kept[name] = picture;
    _bytes += picture._bytes;
    while (_bytes > room && _kept.length > 1) {
      final first = _kept.keys.first;
      final gone = _kept.remove(first)!;
      _bytes -= gone._bytes;
      gone.dispose();
    }
  }

  /// Every frame of an animation, at most [longest] pixels on a side. The caller
  /// disposes it.
  Future<ui.Codec?> frames(AttachmentFile file, {required int longest}) async {
    try {
      return await openCodec(file, longest: longest);
    } catch (_) {
      return null;
    }
  }

  /// The colours of a blurhash, if they were made before. They stay here: do
  /// not dispose them.
  ui.Image? colours(String blurhash) => _colours[blurhash];

  /// Makes them. Null if it is no blurhash.
  Future<ui.Image?> makeColours(String blurhash) async {
    if (_colours.containsKey(blurhash)) return _colours[blurhash];
    ui.Image? image;
    try {
      image = await blurhashPicture(blurhash);
    } catch (_) {
      // Then the place stays plain.
    }
    if (_isClosed) {
      image?.dispose();
      return null;
    }
    if (_colours[blurhash] case final made?) {
      image?.dispose();
      return made;
    }
    return _colours[blurhash] = image;
  }

  /// The system needs memory: what is on the screen stays.
  void shrink() {
    for (final picture in _kept.values) {
      picture.dispose();
    }
    _kept.clear();
    _bytes = 0;
  }

  void close() {
    _isClosed = true;
    _waiting.clear();
    shrink();
    for (final image in _colours.values) {
      image?.dispose();
    }
    _colours.clear();
  }
}

final class _MemoryPressure with WidgetsBindingObserver {
  _MemoryPressure(this._onPressure) {
    WidgetsBinding.instance.addObserver(this);
  }

  final VoidCallback _onPressure;

  @override
  void didHaveMemoryPressure() => _onPressure();

  void dispose() => WidgetsBinding.instance.removeObserver(this);
}

/// Lives as long as the vault is open and somebody is signed in.
final pictureStoreProvider = Provider<PictureStore>((ref) {
  ref.watch(userIdProvider);
  final store = PictureStore();
  final pressure = _MemoryPressure(store.shrink);
  ref.onDispose(() {
    pressure.dispose();
    store.close();
  });
  return store;
});
