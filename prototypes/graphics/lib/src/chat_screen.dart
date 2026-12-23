// SPDX-License-Identifier: AGPL-3.0-or-later
import 'package:flutter/widgets.dart';

import 'glass/glass_surface.dart';
import 'lanes/lane_geometry.dart';
import 'lanes/lane_motion.dart';
import 'lanes/lane_overlay.dart';
import 'lanes/lane_painter.dart';
import 'lanes/lane_row.dart';
import 'lanes/model.dart';
import 'lanes/row_graph.dart';
import 'lanes/timeline.dart';
import 'lanes/timeline_view.dart';
import 'tokens.dart';

/// One chat with lanes, floating header and composer.
class ChatScreen extends StatefulWidget {
  const ChatScreen({
    super.key,
    required this.timeline,
    this.loadOlder,
    this.tokens = Tokens.light,
    this.geometry = const LaneGeometry.desktop(),
    this.glass = GlassLevel.refraction,
    this.showGraph = true,
    this.showGlass = true,
    this.contentBehindComposer = false,
    this.shareBackdrop = true,
  });

  final Timeline timeline;
  final Future<List<Message>> Function()? loadOlder;
  final Tokens tokens;
  final LaneGeometry geometry;
  final GlassLevel glass;

  /// Switches for the measurements.
  final bool showGraph, showGlass, contentBehindComposer, shareBackdrop;

  @override
  State<ChatScreen> createState() => ChatScreenState();
}

class ChatScreenState extends State<ChatScreen> with TickerProviderStateMixin {
  static const _composer = 54.0, _margin = 18.0, _tab = 34.0, _tabGap = 7.0;
  static const _header = 54.0, _headerTop = 8.0;

  final GlobalKey<TimelineViewState> list = GlobalKey();
  final MountedRows rows = MountedRows();
  final GlobalKey _overlay = GlobalKey();
  final BackdropKey _backdrop = BackdropKey();
  final Map<String, GlobalKey> _tabs = {};
  late final LaneMotion motion;
  late LanePainter _painter;

  int get _columns => widget.timeline.lanes.maxColumns + 1;
  bool get _hasTabs => widget.timeline.lanes.open.length > 1;

  @override
  void initState() {
    super.initState();
    motion = LaneMotion(
      this,
      selected: widget.timeline.lanes.open.firstOrNull?.lane.id,
    );
    _painter = _newPainter();
  }

  LanePainter _newPainter() => LanePainter(
    tokens: widget.tokens,
    geometry: widget.geometry,
    motion: motion,
  );

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    motion.reduced = MediaQuery.disableAnimationsOf(context);
  }

  @override
  void didUpdateWidget(ChatScreen oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.tokens != widget.tokens ||
        oldWidget.geometry != widget.geometry) {
      _painter = _newPainter();
    }
  }

  @override
  void dispose() {
    motion.dispose();
    super.dispose();
  }

  /// Adds a message; reply tabs may appear or disappear with it.
  TimelineItem insert(Message message) {
    late TimelineItem item;
    setState(() => item = list.currentState!.insert(message));
    return item;
  }

  /// The open lanes as they have tabs. All lanes in the shared column share
  /// one tab.
  List<RowLane> get _open {
    final seen = <int>{};
    return [
      for (final lane in widget.timeline.lanes.tail.lanes)
        if (seen.add(lane.column)) lane,
    ];
  }

  @override
  Widget build(BuildContext context) {
    final open = _hasTabs ? _open : const <RowLane>[];
    _tabs.removeWhere((id, _) => !open.any((lane) => lane.lane == id));
    final foot = _margin + _composer + (_hasTabs ? _tab + _tabGap : 0.0);
    final turn = widget.geometry.turnHeight(open.length);
    return DefaultTextStyle(
      style: TextStyle(
        color: widget.tokens.ink,
        fontSize: Tokens.fontBody,
        height: 1.36,
        fontFamily: '.AppleSystemUIFont',
        fontFamilyFallback: const ['Inter', 'DejaVu Sans'],
      ),
      child: ColoredBox(
        color: widget.tokens.base,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 24),
          child: Stack(
            fit: StackFit.expand,
            children: [
              // The newest row ends above the fade.
              _list(foot + turn + LaneOverlay.fade),
              _overlayLayer(foot, turn),
              if (_hasTabs) _tabStrip(open),
              if (widget.showGlass) ..._floating(),
            ],
          ),
        ),
      ),
    );
  }

  Widget _list(double tail) => TimelineView(
    key: list,
    timeline: widget.timeline,
    rows: rows,
    topPadding: _headerTop + _header + 34,
    loadOlder: widget.loadOlder,
    buildRow: _row,
    tailHeight: tail,
    buildTail: (context) => LaneRow(
      id: 'tail',
      graph: widget.showGraph ? widget.timeline.lanes.tail : null,
      columns: _columns,
      painter: _painter,
      mounted: MountedRows(),
      pixelRatio: MediaQuery.devicePixelRatioOf(context),
    ),
  );

  Widget _overlayLayer(double foot, double turn) => IgnorePointer(
    child: RepaintBoundary(
      child: _LateOverlay(
        build: () => CustomPaint(
          key: _overlay,
          painter: LaneOverlay(
            box: _overlay,
            painter: _painter,
            timeline: widget.timeline,
            rows: rows,
            tabs: _tabs,
            pinTop: _headerTop + _header + 22,
            bottom: widget.contentBehindComposer
                ? (foot: 0, turn: -34)
                : (foot: foot, turn: turn),
            showGraph: widget.showGraph,
            // The scroll controller exists once the list is built.
            scroll: list.currentState!.controller,
          ),
          size: Size.infinite,
        ),
      ),
    ),
  );

  Widget _row(BuildContext context, TimelineItem item) {
    final tokens = widget.tokens;
    final message = item.message;
    final muted = TextStyle(color: tokens.mut, fontSize: Tokens.fontCaption);
    return LaneRow(
      id: item.id,
      graph: widget.showGraph ? widget.timeline.graphOf(item) : null,
      columns: _columns,
      painter: _painter,
      mounted: rows,
      pixelRatio: MediaQuery.devicePixelRatioOf(context),
      mine: message.mine && !item.isGap,
      isGap: item.isGap,
      nodeOffset: message.card ? 28 : 22,
      caption: item.isGap
          ? Text('Later', style: muted)
          : message.caption == null
          ? null
          : Text(message.caption!, style: muted),
      body: item.isGap
          ? null
          : RepaintBoundary(child: _Bubble(message, tokens)),
    );
  }

  Widget _tabStrip(List<RowLane> open) => Positioned(
    left: 0,
    right: 0,
    bottom: _margin + _composer + _tabGap,
    height: _tab,
    child: ListenableBuilder(
      listenable: motion,
      builder: (context, _) => Row(
        spacing: 6,
        children: [
          for (final lane in open)
            _LaneTab(
              lane: lane,
              tokens: widget.tokens,
              symbol: _tabs.putIfAbsent(lane.lane, GlobalKey.new),
              inset: widget.geometry.first - 10,
              selected: motion.selected == lane.lane,
              onTap: () => motion.select(lane.lane),
            ),
        ],
      ),
    ),
  );

  List<Widget> _floating() {
    GlassSurface glass(Widget child) => GlassSurface(
      tokens: widget.tokens,
      level: widget.glass,
      backdrop: widget.shareBackdrop ? _backdrop : null,
      child: Align(
        alignment: Alignment.centerLeft,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 18),
          child: child,
        ),
      ),
    );
    return [
      Positioned(
        top: _headerTop,
        left: 0,
        right: 0,
        height: _header,
        child: glass(
          const Text(
            'Cabin in January',
            style: TextStyle(
              fontSize: Tokens.fontTitle,
              fontWeight: FontWeight.w700,
            ),
          ),
        ),
      ),
      Positioned(
        left: 0,
        right: 0,
        bottom: _margin,
        height: _composer,
        child: glass(
          Text('Message', style: TextStyle(color: widget.tokens.mut)),
        ),
      ),
    ];
  }
}

/// Builds its child one frame later, when the list below it is mounted.
class _LateOverlay extends StatefulWidget {
  const _LateOverlay({required this.build});
  final Widget Function() build;

  @override
  State<_LateOverlay> createState() => _LateOverlayState();
}

class _LateOverlayState extends State<_LateOverlay> {
  bool _ready = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) setState(() => _ready = true);
    });
  }

  @override
  Widget build(BuildContext context) =>
      _ready ? widget.build() : const SizedBox.expand();
}

class _Bubble extends StatelessWidget {
  const _Bubble(this.message, this.tokens);
  final Message message;
  final Tokens tokens;

  @override
  Widget build(BuildContext context) {
    final lane = tokens.lane(message.lane.color);
    final color = message.card
        ? tokens.card
        : message.mine
        ? lane
        : Color.lerp(tokens.card, lane, tokens.laneTrace)!;
    const round = Radius.circular(Tokens.radiusXl);
    const tail = Radius.circular(Tokens.radiusXs);
    return DecoratedBox(
      decoration: BoxDecoration(
        color: color,
        borderRadius: BorderRadius.only(
          topLeft: round,
          topRight: round,
          bottomLeft: message.mine || message.card ? round : tail,
          bottomRight: message.mine ? tail : round,
        ),
      ),
      child: Padding(
        padding: message.card
            ? const EdgeInsets.fromLTRB(20, 18, 20, 20)
            : const EdgeInsets.fromLTRB(16, 9, 16, 10),
        child: Text(
          message.text,
          style: message.mine ? TextStyle(color: tokens.on) : null,
        ),
      ),
    );
  }
}

class _LaneTab extends StatelessWidget {
  const _LaneTab({
    required this.lane,
    required this.tokens,
    required this.symbol,
    required this.inset,
    required this.selected,
    required this.onTap,
  });

  final RowLane lane;
  final Tokens tokens;
  final Key symbol;

  /// Puts the first symbol exactly below the first column.
  final double inset;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final color = tokens.lane(lane.color);
    final shared = lane.color == RowLane.neutral;
    return GestureDetector(
      onTap: onTap,
      child: DecoratedBox(
        decoration: BoxDecoration(
          color: selected ? color : tokens.faded(color, .12),
          borderRadius: BorderRadius.circular(17),
        ),
        child: Padding(
          padding: EdgeInsets.fromLTRB(inset, 7, 14, 7),
          child: Row(
            spacing: 7,
            children: [
              DecoratedBox(
                key: symbol,
                decoration: BoxDecoration(
                  color: selected ? tokens.on : color,
                  shape: BoxShape.circle,
                ),
                child: SizedBox.square(
                  dimension: 20,
                  child: Center(
                    child: Text(
                      shared ? '+' : lane.label.characters.first,
                      style: TextStyle(
                        color: selected ? color : tokens.on,
                        fontSize: 11,
                        height: 1,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                  ),
                ),
              ),
              Text(
                shared ? 'More' : lane.label,
                style: TextStyle(
                  color: selected ? tokens.on : tokens.ink,
                  height: 1,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
