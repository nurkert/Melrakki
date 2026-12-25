// SPDX-License-Identifier: AGPL-3.0-or-later
import 'package:app_core/app_core.dart';
import 'package:app_ui/app_ui.dart';
import 'package:flutter/widgets.dart';

import '../../l10n/generated/app_localizations.dart';
import 'lane_texts.dart';
import 'lanes_controller.dart';

/// What the tabs above the field can ask for.
abstract interface class LaneActions {
  /// The field writes to this lane from now on.
  void chooseLane(LaneTab tab);
  void openLaneMenu(LaneTab tab, Rect place);

  /// The lanes that share one place.
  void openOtherLanes(List<LaneTab> tabs, Rect place);
}

/// The tabs of [lanes]. The lanes that share a place stand behind one button,
/// except for the chosen one, which is always there.
AppLaneTabs laneTabs(
  BuildContext context,
  LanesView lanes,
  LaneActions actions, {
  Key? key,
}) {
  final texts = AppLocalizations.of(context);
  final theme = AppTheme.of(context);
  final selected = lanes.selected;
  bool isHidden(LaneTab tab) =>
      tab.column == null && tab.lane != selected?.lane;
  final hidden = lanes.tabs.where(isHidden).toList();
  final byKey = {for (final tab in lanes.tabs) tab.key: tab};
  return AppLaneTabs(
    key: key,
    label: texts.lanesLabel,
    isStill: lanes.isFirst,
    tabs: [
      for (final tab in lanes.tabs)
        if (!isHidden(tab))
          AppLaneTab(
            id: tab.key,
            name: texts.laneName(lanes, tab.threadId),
            label: texts.laneSpoken(context, lanes, tab),
            color: theme.laneColor(tab.column),
            icon: tab.threadId == null ? AppIcons.chat : AppIcons.thread,
            letter: switch (tab.threadId) {
              null => null,
              final threadId => texts.laneLetter(lanes, threadId),
            },
            count: tab.unread,
          ),
    ],
    selected: lanes.tabs.isEmpty ? null : selected?.key,
    onSelected: (id) => actions.chooseLane(byKey[id]!),
    onMenu: (id, place) => actions.openLaneMenu(byKey[id]!, place),
    menuLabel: texts.actionLaneMenu,
    rest: hidden.isEmpty
        ? null
        : AppLaneRest(
            text: '+${hidden.length}',
            count: hidden.fold(0, (sum, tab) => sum + tab.unread),
            label: [
              texts.laneMore(hidden.length),
              if (hidden.fold(0, (sum, tab) => sum + tab.unread)
                  case final count when count > 0)
                texts.unread(count),
            ].join(', '),
            onPressed: (place) => actions.openOtherLanes(hidden, place),
          ),
  );
}

/// What the lane of a message looks like above it.
typedef MessageLane = ({String text, Color color, VoidCallback onPressed});

/// Null for a message of the main lane.
MessageLane? laneOf(
  BuildContext context,
  LanesView lanes,
  Message message, {
  required ValueChanged<String> onPressed,
}) {
  final threadId = message.threadId;
  if (threadId == null) return null;
  final theme = AppTheme.of(context);
  return (
    text: AppLocalizations.of(context).threadLine(lanes, threadId),
    color: theme.laneText(theme.laneColor(lanes.tabOf(threadId)?.column)),
    onPressed: () => onPressed(threadId),
  );
}
