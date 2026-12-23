// SPDX-License-Identifier: AGPL-3.0-or-later
import 'package:flutter/widgets.dart';

import 'lane_row.dart';
import 'model.dart';
import 'timeline.dart';

/// A virtualized list of rows that never jumps.
///
/// The list grows away from an anchor row in both directions (`center` of the
/// scroll view). Rows added beyond the visible part therefore move nothing.
/// Only when a row is added between the anchor and the visible part does the
/// anchor move to a visible row, and the scroll offset with it.
class TimelineView extends StatefulWidget {
  const TimelineView({
    super.key,
    required this.timeline,
    required this.rows,
    required this.buildRow,
    required this.buildTail,
    required this.tailHeight,
    this.topPadding = 0,
    this.loadOlder,
  });

  final Timeline timeline;
  final MountedRows rows;
  final Widget Function(BuildContext, TimelineItem) buildRow;

  /// Space below the newest row, where the lanes run on to the reply tabs.
  final WidgetBuilder buildTail;
  final double tailHeight;
  final double topPadding;

  /// Called while the upper end is near. Returns an empty page at the start of
  /// the chat.
  final Future<List<Message>> Function()? loadOlder;

  @override
  State<TimelineView> createState() => TimelineViewState();
}

class TimelineViewState extends State<TimelineView> {
  static const _loadAhead = 4000.0;

  /// With fewer rows than this above the anchor the list hangs from its top,
  /// otherwise it stands on its bottom. Either way there is no empty space.
  static const _nearStart = 60;

  late final ScrollController controller = _AnchorController(
    initialScrollOffset: widget.tailHeight,
  );
  final GlobalKey _center = GlobalKey();
  final GlobalKey _view = GlobalKey();

  /// Index of the first row below the anchor line.
  late int _split = widget.timeline.items.length;

  /// Where the anchor line lies in the view: 0 is the top, 1 the bottom.
  double _anchor = 1;
  bool _loading = false, _complete = false;

  Timeline get _timeline => widget.timeline;
  RenderBox get _box => _view.currentContext!.findRenderObject()! as RenderBox;

  @override
  void initState() {
    super.initState();
    controller.addListener(_loadIfNear);
  }

  @override
  void didUpdateWidget(TimelineView oldWidget) {
    super.didUpdateWidget(oldWidget);
    final grown = widget.tailHeight - oldWidget.tailHeight;
    if (grown != 0 && atBottom) controller.position.correctBy(grown);
  }

  @override
  void dispose() {
    controller.dispose();
    super.dispose();
  }

  bool get atBottom => controller.position.extentAfter < 1;

  /// Adds a live or late message. What the reader sees stays in place; at the
  /// lower end the list follows a new message.
  TimelineItem insert(Message message) {
    final follow = atBottom;
    final visible = _lowestVisible();
    late TimelineItem item;
    setState(() {
      final before = _timeline.items.length;
      item = _timeline.insert(message);
      final added = _timeline.items.length - before;
      final index = _timeline.indexOf(item);
      final row = visible == null ? 0 : _indexOf(visible.id);
      if (index < _split) _split += added;
      final between = index < _split ? index > row : index <= row;
      if (visible != null && between) _anchorTo(visible, row);
    });
    if (follow && item == _timeline.items.last) {
      WidgetsBinding.instance.addPostFrameCallback((_) => toBottom());
    }
    return item;
  }

  Future<void> toBottom() => controller.animateTo(
    controller.position.maxScrollExtent,
    duration: const Duration(milliseconds: 300),
    curve: Curves.easeOutCubic,
  );

  /// Shows a row at once, however far away, by making it the anchor. Nothing
  /// between here and there is laid out.
  void jumpTo(TimelineItem item) {
    final position = controller.position;
    position.jumpTo(position.pixels); // Ends a running fling.
    setState(() => _hang(_timeline.indexOf(item), _box.size.height / 2));
  }

  void _anchorTo(RenderLaneRow row, int index) {
    _hang(index, _topOf(row));
  }

  /// Upper edge of a row in the view. The row is still where the last layout
  /// put it; scrolling since then in the same frame must not get lost.
  double _topOf(RenderLaneRow row) =>
      row.localToGlobal(Offset.zero, ancestor: _box).dy -
      (controller.position as _AnchorPosition).sinceLayout;

  /// Makes the row at [index] the anchor, with its upper edge at [top].
  void _hang(int index, double top) {
    _split = index;
    _anchor = index < _nearStart ? 0 : 1;
    final position = controller.position as _AnchorPosition;
    position.moveOrigin(_box.size.height * _anchor - top - position.pixels);
  }

  int _indexOf(String id) => _timeline.indexOfId(id);

  RenderLaneRow? _lowestVisible() {
    RenderLaneRow? lowest;
    var lowestTop = double.negativeInfinity;
    for (final row in widget.rows.all) {
      if (row.isGap || !row.attached || !row.hasSize) continue;
      final top = _topOf(row);
      if (top < _box.size.height && top > lowestTop) {
        lowest = row;
        lowestTop = top;
      }
    }
    return lowest;
  }

  Future<void> _loadIfNear() async {
    final load = widget.loadOlder;
    if (load == null || _loading || _complete) return;
    if (controller.position.extentBefore > _loadAhead) return;
    _loading = true;
    final page = await load();
    _loading = false;
    if (!mounted) return;
    _complete = page.isEmpty;
    if (_complete) return;
    final visible = _anchor == 0 ? _lowestVisible() : null;
    setState(() {
      final before = _timeline.items.length;
      _timeline.prepend(page);
      _split += _timeline.items.length - before;
      // The list no longer hangs from its top, so the offset is measured from
      // the other edge now.
      if (visible != null) {
        _anchorTo(visible, _indexOf(visible.id));
      }
    });
  }

  Widget _row(BuildContext context, int index) {
    final item = _timeline.items[index];
    return KeyedSubtree(
      key: ValueKey(item.id),
      child: widget.buildRow(context, item),
    );
  }

  int? _find(Key key, int Function(int index) toChild, int first, int end) {
    final index = _indexOf((key as ValueKey<String>).value);
    return index >= first && index < end ? toChild(index) : null;
  }

  @override
  Widget build(BuildContext context) {
    final count = _timeline.items.length;
    final split = _split;
    return CustomScrollView(
      key: _view,
      controller: controller,
      center: _center,
      anchor: _anchor,
      slivers: [
        SliverToBoxAdapter(child: SizedBox(height: widget.topPadding)),
        SliverList(
          delegate: SliverChildBuilderDelegate(
            (context, i) => _row(context, split - 1 - i),
            childCount: split,
            findChildIndexCallback: (key) =>
                _find(key, (index) => split - 1 - index, 0, split),
          ),
        ),
        SliverList(
          key: _center,
          delegate: SliverChildBuilderDelegate(
            (context, i) => _row(context, split + i),
            childCount: count - split,
            findChildIndexCallback: (key) =>
                _find(key, (index) => index - split, split, count),
          ),
        ),
        SliverToBoxAdapter(
          child: SizedBox(
            height: widget.tailHeight,
            child: Builder(builder: widget.buildTail),
          ),
        ),
      ],
    );
  }
}

class _AnchorController extends ScrollController {
  _AnchorController({super.initialScrollOffset});

  @override
  ScrollPosition createScrollPosition(
    ScrollPhysics physics,
    ScrollContext context,
    ScrollPosition? oldPosition,
  ) => _AnchorPosition(
    physics: physics,
    context: context,
    initialPixels: initialScrollOffset,
    oldPosition: oldPosition,
  );
}

class _AnchorPosition extends ScrollPositionWithSingleContext {
  _AnchorPosition({
    required super.physics,
    required super.context,
    super.initialPixels,
    super.oldPosition,
  });

  bool _originMoved = false;
  double? _laidOut;

  /// Scrolled distance that no layout has seen yet.
  double get sinceLayout => _laidOut == null ? 0 : pixels - _laidOut!;

  /// Counts offsets from another row without moving anything on the screen.
  /// A drag is relative and just goes on. A fling follows absolute offsets, so
  /// it is shifted too; otherwise its next tick would undo the change.
  void moveOrigin(double delta) {
    _originMoved = true;
    if (_laidOut != null) _laidOut = _laidOut! + delta;
    correctBy(delta);
    if (activity case final _Fling fling) fling.shift += delta;
  }

  @override
  void goBallistic(double velocity) {
    final simulation = physics.createBallisticSimulation(this, velocity);
    if (simulation == null) return goIdle();
    beginActivity(
      _Fling(
        this,
        simulation,
        context.vsync,
        activity?.shouldIgnorePointer ?? true,
      ),
    );
  }

  // Until the next layout the known limits still belong to the old origin.
  @override
  double applyBoundaryConditions(double value) =>
      _originMoved ? 0 : super.applyBoundaryConditions(value);

  @override
  bool applyContentDimensions(double minScrollExtent, double maxScrollExtent) {
    _originMoved = false;
    final done = super.applyContentDimensions(minScrollExtent, maxScrollExtent);
    _laidOut = pixels;
    return done;
  }
}

class _Fling extends BallisticScrollActivity {
  _Fling(
    super.delegate,
    super.simulation,
    super.vsync,
    super.shouldIgnorePointer,
  );

  double shift = 0;

  @override
  bool applyMoveTo(double value) => super.applyMoveTo(value + shift);
}
