// SPDX-License-Identifier: AGPL-3.0-or-later
import 'dart:async';
import 'dart:ui' as ui;

import 'package:app_core/app_core.dart';
import 'package:app_ui/app_ui.dart';
import 'package:flutter/widgets.dart';

import 'picture_store.dart';

/// Shows the frames of an animated picture, one after the other. Only one is in
/// memory at a time, and only while somebody can see it.
class MovingPicture extends StatefulWidget {
  const MovingPicture({
    super.key,
    required this.store,
    required this.file,
    required this.still,
    this.rounds,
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
  final bool isPlaying;
  final VoidCallback? onRest;
  final Widget Function(ui.Image image) builder;

  @override
  State<MovingPicture> createState() => _MovingPictureState();
}

class _MovingPictureState extends State<MovingPicture> {
  ui.Codec? _codec;
  ui.Image? _image;
  Timer? _timer;
  int _shown = 0;
  bool _isLoading = false;
  bool _isVisible = true;

  bool get _isMoving => mounted && widget.isPlaying && _isVisible;

  bool get _isAtRest {
    final rounds = widget.rounds;
    final frames = _codec?.frameCount;
    return rounds != null && frames != null && _shown > rounds * frames;
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    // Not below a dialog that covers it.
    _isVisible = TickerMode.valuesOf(context).enabled;
    unawaited(_next());
  }

  @override
  void didUpdateWidget(MovingPicture old) {
    super.didUpdateWidget(old);
    unawaited(_next());
  }

  Future<void> _next() async {
    if (!_isMoving || _isLoading || _isAtRest || (_timer?.isActive ?? false)) {
      return;
    }
    _isLoading = true;
    final codec = _codec ??= await widget.store.frames(widget.file);
    if (!mounted) return codec?.dispose();
    ui.FrameInfo? frame;
    try {
      frame = await codec?.getNextFrame();
    } catch (_) {
      // It stays at the last one.
    }
    _isLoading = false;
    if (frame == null) return;
    if (!mounted) return frame.image.dispose();
    setState(() {
      _image?.dispose();
      _image = frame!.image;
    });
    _shown++;
    if (_isAtRest) return widget.onRest?.call();
    // Many say nothing and mean "as usual".
    final time = frame.duration * 4 < AppDurations.press
        ? AppDurations.press
        : frame.duration;
    _timer = Timer(time, () => unawaited(_next()));
  }

  @override
  void dispose() {
    _timer?.cancel();
    _codec?.dispose();
    _image?.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => widget.builder(_image ?? widget.still);
}
