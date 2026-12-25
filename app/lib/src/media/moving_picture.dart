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
/// It never flashes more often than [FlashGuard] allows.
class MovingPicture extends StatefulWidget {
  const MovingPicture({
    super.key,
    required this.store,
    required this.file,
    required this.still,
    this.rounds,
    this.longest,
    this.isPlaying = true,
    this.onRest,
    required this.builder,
  });

  final PictureStore store;
  final AttachmentFile file;

  /// The first frame, until the next one is here.
  final ui.Image still;

  /// After so many rounds it comes to rest. Null goes on.
  final int? rounds;

  /// It also comes to rest after this time, wherever it is then.
  final Duration? longest;
  final bool isPlaying;
  final VoidCallback? onRest;
  final Widget Function(ui.Image image) builder;

  @override
  State<MovingPicture> createState() => _MovingPictureState();
}

class _MovingPictureState extends State<MovingPicture> {
  final _guard = FlashGuard();
  late final AppLifecycleListener _lifecycle;
  ui.Codec? _codec;
  ui.Image? _image;

  /// Is here, but has to wait.
  ui.Image? _held;
  Timer? _timer;
  int _shown = 0;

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
    final frames = _codec?.frameCount;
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

  Future<void> _next() async {
    if (!_isMoving || _isLoading || _isAtRest || (_timer?.isActive ?? false)) {
      return;
    }
    _isLoading = true;
    final ground = AppTheme.of(context).colors.window;
    final codec = _codec ??= await widget.store.frames(widget.file);
    if (!mounted) return codec?.dispose();
    ui.FrameInfo? frame;
    FrameLook? look;
    try {
      frame = await codec?.getNextFrame();
      if (frame != null) look = await lookOf(frame.image, ground);
    } catch (_) {
      // It stays at the last one.
    }
    _isLoading = false;
    if (frame == null) return;
    if (!mounted || look == null) return frame.image.dispose();
    final wait = _guard.waitFor(look, at: _time);
    if (wait == Duration.zero) return _show(frame, look);
    _held = frame.image;
    _timer = Timer(wait, () {
      _held = null;
      _time += wait;
      _show(frame!, look!);
    });
  }

  void _show(ui.FrameInfo frame, FrameLook look) {
    _guard.show(look, at: _time);
    setState(() {
      _image?.dispose();
      _image = frame.image;
    });
    _shown++;
    // Many say nothing and mean "as usual".
    final time = frame.duration * 4 < AppDurations.press
        ? AppDurations.press
        : frame.duration;
    if (_isAtRest) return widget.onRest?.call();
    _timer = Timer(time, () {
      _time += time;
      _isAtRest ? widget.onRest?.call() : unawaited(_next());
    });
  }

  @override
  void dispose() {
    _list?.removeListener(_onScroll);
    _lifecycle.dispose();
    _timer?.cancel();
    _codec?.dispose();
    _image?.dispose();
    _held?.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => widget.builder(_image ?? widget.still);
}
