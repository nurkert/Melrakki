// SPDX-License-Identifier: AGPL-3.0-or-later
import 'dart:async';
import 'dart:ui' as ui;

import 'package:app_core/app_core.dart';
import 'package:app_ui/app_ui.dart';
import 'package:flutter/rendering.dart' show RenderAbstractViewport;
import 'package:flutter/widgets.dart';

import 'flash_guard.dart';
import 'picture_store.dart';

/// Shows the frames of an animated picture, one after the other. Only one is in
/// memory at a time, and only while somebody can see it: not below a dialog, not
/// outside the part of a list that shows, not while the app is hidden.
///
/// Only a few play at once, see [MovingPlaces]. One that comes back into view
/// begins again, but its rounds and its time go on.
///
/// It never flashes more often than [FlashGuard] allows.
class MovingPicture extends StatefulWidget {
  const MovingPicture({
    super.key,
    required this.store,
    required this.file,
    required this.still,
    required this.pixels,
    this.rounds,
    this.longest,
    this.isPlaying = true,
    this.isAsked = false,
    this.onRest,
    this.onWait,
    required this.builder,
  });

  final PictureStore store;
  final AttachmentFile file;

  /// The first frame, until the next one is here.
  final ui.Image still;

  /// Its frames are drawn with at most so many on a side.
  final int pixels;

  /// After so many rounds it comes to rest. Null goes on.
  final int? rounds;

  /// It also comes to rest after this time, wherever it is then.
  final Duration? longest;
  final bool isPlaying;

  /// Somebody wants to see this one, so it does not wait for others.
  final bool isAsked;

  /// Also if it cannot go on.
  final VoidCallback? onRest;

  /// Whether it stands still until others have played.
  final ValueChanged<bool>? onWait;
  final Widget Function(ui.Image image) builder;

  @override
  State<MovingPicture> createState() => _MovingPictureState();
}

class _MovingPictureState extends State<MovingPicture> {
  FlashGuard? _guard;
  late final AppLifecycleListener _lifecycle;
  ui.Codec? _codec;
  ui.Image? _image;

  /// Is here, but has to wait.
  ui.Image? _held;
  Timer? _timer;
  int _shown = 0;
  int? _frames;

  /// Its next frame could not be read.
  bool _isBroken = false;
  bool _isWaiting = false;

  /// How long it has played, without what it stood still.
  Duration _time = Duration.zero;
  bool _isLoading = false;
  bool _isVisible = true;
  bool _isHidden = false;
  bool _isLooking = false;
  ScrollPosition? _list;

  bool get _isMoving =>
      mounted && widget.isPlaying && _isVisible && !_isHidden && _isInView;

  bool get _isAtRest {
    final frames = _frames;
    if (_isBroken) return true;
    if (widget.longest case final longest? when _time >= longest) return true;
    final rounds = widget.rounds;
    return rounds != null && frames != null && _shown > rounds * frames;
  }

  /// A list also builds what is a little outside of it.
  bool get _isInView {
    final box = context.findRenderObject();
    if (box is! RenderBox || !box.attached || !box.hasSize) return true;
    final view = RenderAbstractViewport.maybeOf(box);
    if (view is! RenderBox || !(view as RenderBox).hasSize) return true;
    return MatrixUtils.transformRect(
      box.getTransformTo(view),
      Offset.zero & box.size,
    ).overlaps(Offset.zero & (view as RenderBox).size);
  }

  static bool _hides(AppLifecycleState? state) => switch (state) {
    AppLifecycleState.hidden ||
    AppLifecycleState.paused ||
    AppLifecycleState.detached => true,
    _ => false,
  };

  @override
  void initState() {
    super.initState();
    _isHidden = _hides(WidgetsBinding.instance.lifecycleState);
    _lifecycle = AppLifecycleListener(
      onStateChange: (state) {
        _isHidden = _hides(state);
        unawaited(_next());
      },
    );
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    // Not below a dialog that covers it.
    _isVisible = TickerMode.valuesOf(context).enabled;
    final list = Scrollable.maybeOf(context)?.position;
    if (list != _list) {
      _list?.removeListener(_onScroll);
      _list = list?..addListener(_onScroll);
    }
    unawaited(_next());
  }

  @override
  void didUpdateWidget(MovingPicture old) {
    super.didUpdateWidget(old);
    unawaited(_next());
  }

  /// It may have come into view, once the list has moved.
  void _onScroll() {
    if (_isLooking || (_timer?.isActive ?? false)) return;
    _isLooking = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _isLooking = false;
      if (mounted) unawaited(_next());
    });
  }

  /// As large as it is on the screen, also where it was made larger there.
  Size? get _size {
    final box = context.findRenderObject();
    if (box is! RenderBox || !box.attached || !box.hasSize) return null;
    return MatrixUtils.transformRect(
      box.getTransformTo(null),
      Offset.zero & box.size,
    ).size;
  }

  void _setWaiting({required bool isWaiting}) {
    if (isWaiting == _isWaiting) return;
    _isWaiting = isWaiting;
    // It can be told while the list is built.
    scheduleMicrotask(() {
      if (mounted) widget.onWait?.call(_isWaiting);
    });
  }

  /// Gives back what it holds. The last frame stays.
  void _leave() {
    if (_isLoading) return;
    widget.store.places.leave(_onPlace);
    _codec?.dispose();
    _codec = null;
  }

  void _onPlace() => unawaited(_next());

  Future<void> _next() async {
    if (_isLoading || (_timer?.isActive ?? false)) return;
    if (!_isMoving || _isAtRest) {
      _setWaiting(isWaiting: false);
      return _leave();
    }
    final hasPlace = widget.store.places.take(
      _onPlace,
      isAsked: widget.isAsked,
    );
    _setWaiting(isWaiting: !hasPlace);
    if (!hasPlace) return;
    _isLoading = true;
    final ground = AppTheme.of(context).colors.window;
    final codec = _codec ??= await widget.store.frames(
      widget.file,
      longest: widget.pixels,
    );
    if (!mounted) return codec?.dispose();
    _frames ??= codec?.frameCount;
    final guard = _guard ??= FlashGuard(
      side: FlashGuard.sideFor(_size ?? Size.zero),
    );
    ui.FrameInfo? frame;
    FrameLook? look;
    try {
      frame = await codec?.getNextFrame();
      if (frame != null && mounted) {
        look = await lookOf(frame.image, ground, side: guard.side);
      }
    } catch (_) {
      // It stays at the last one.
    }
    _isLoading = false;
    if (!mounted) return frame?.image.dispose();
    if (frame == null || look == null) {
      frame?.image.dispose();
      _isBroken = true;
      _leave();
      return widget.onRest?.call();
    }
    final wait = guard.waitFor(look, at: _time, shown: _size);
    if (wait == Duration.zero) return _show(frame, look);
    _held = frame.image;
    _timer = Timer(wait, () {
      _held = null;
      _time += wait;
      _show(frame!, look!);
    });
  }

  void _show(ui.FrameInfo frame, FrameLook look) {
    _guard!.show(look, at: _time);
    setState(() {
      _image?.dispose();
      _image = frame.image;
    });
    _shown++;
    // Many say nothing and mean "as usual".
    var time = frame.duration * 4 < AppDurations.press
        ? AppDurations.press
        : frame.duration;
    // One frame can say that it stands for minutes.
    if (widget.longest case final longest? when _time + time > longest) {
      time = longest - _time;
    }
    if (_isAtRest) return _rest();
    _timer = Timer(time, () {
      _time += time;
      _isAtRest ? _rest() : unawaited(_next());
    });
  }

  void _rest() {
    _leave();
    widget.onRest?.call();
  }

  @override
  void dispose() {
    _list?.removeListener(_onScroll);
    _lifecycle.dispose();
    _timer?.cancel();
    widget.store.places.leave(_onPlace);
    _codec?.dispose();
    _image?.dispose();
    _held?.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => widget.builder(_image ?? widget.still);
}
