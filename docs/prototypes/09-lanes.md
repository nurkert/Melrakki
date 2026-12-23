# Prototype 9: lanes

**Verdict: go** for lanes painted per row, with round bends inside rows. Two rules of the design need a decision, see "Open for the design".

## Question

Can every row of a virtualized list paint its own piece of the lanes, with 10,000 rows of random height, paging and late messages, without seams, scroll jumps or slow frames?

## Setup

- MacBook with Apple M1 Max, 10 cores, 32 GB, built-in 120 Hz display, macOS (Darwin 27.0.0), Xcode 27.3. Other agents were building at the same time.
- Flutter 3.50.2 (Dart 3.14.2) for the Mac table below; first measured on 3.44.8 (Dart 3.12.2). Profile mode, Impeller on Metal, window 1440 × 900 at 2×. No third-party packages.
- Linux: Debian trixie container (arm64), Xvfb, Mesa 25.0.7 llvmpipe, 1×. Skia with Flutter 3.44.8, Impeller with 3.50.2.
- Code: `prototypes/graphics/`; how to rerun it is in its README. All messages are invented.
- Test chat: one service as the trunk plus three side lanes at a time, threads and topics, gaps, cards; 1 to 80 words per message. Four columns plus "+N".

## Measurements

Mac, Flutter 3.50.2, one run after the lane fixes below. Times in ms as median / 99th percentile / maximum. "Graph" is the time to paint all lanes on the interface thread.

| Run | Frames | Interface thread | Raster thread | Graph | Within 8.3 ms |
|---|---|---|---|---|---|
| 10,000 rows, 3000 px/s | 2402 | 0.38 / 0.72 / 0.86 | 0.71 / 0.82 / 3.25 | 0.10 / 0.14 / 0.32 | 100 % |
| Same without lanes | 2401 | 0.27 / 0.62 / 0.68 | 0.57 / 0.67 / 3.49 | | 100 % |
| Paging and 10 late messages/s, 4000 px/s | 2401 | 0.43 / 1.35 / 1.73 | 0.72 / 0.84 / 2.34 | 0.09 / 0.13 / 0.31 | 100 % |
| 10 late messages/s at rest, 10,000 rows | 1201 | 0.11 / 1.00 / 1.40 | 0.73 / 0.83 / 0.87 | 0 / 0.10 / 0.13 | 100 % |
| Flings by touch events | 1201 | 0.40 / 0.76 / 0.87 | 0.72 / 0.81 / 0.88 | 0.10 / 0.14 / 0.17 | 100 % |
| Grow, select, isolate, send | 1201 | 0.39 / 0.54 / 0.69 | 0.72 / 0.84 / 2.47 | 0.13 / 0.19 / 0.25 | 100 % |

The first two rows join two rounds and show the higher value of both. The run on 3.44.8, before the fixes, gave nearly the same: also 100 % everywhere, and at most 0.33 ms for the graph.

| Criterion | Result |
|---|---|
| No visible seam | **Passed.** 730 row borders in 100 screenshots at random fractional offsets: none. Screenshots also inspected by eye, light, dark and phone width |
| No scroll jump | **Passed.** 3,600 frames with 279 late messages and paging: the reading row deviated by less than 10⁻¹² px. Widget tests page through 2,000 rows and add 300 late messages at random places |
| 99 % of frames within 8.3 ms | **Passed.** 100 % in every run |
| Graph at most 1 ms | **Passed.** Painting takes at most 0.32 ms. With against without lanes, the medians differ by 0.11 ms on the interface thread, which includes finding the lanes of a row, and by about 0.14 ms on the raster thread |

The timed paging run grew the list from 200 to 1,414 rows; the runs with 10,000 rows had all of them loaded.

**Linux:** on both versions 711 borders without a seam, no jump, and the graph takes about 0.1 ms (median). The frame times come from a software renderer and say nothing about a real graphics card: 37 to 89 % within 8.3 ms on 3.44.8, none on 3.50.2, where Flutter draws with Impeller (median 37 to 50 ms on the raster thread).

**Does the seam check work?** Tried on 3.44.8 only. Without the 1 px overlap it reports all 711 borders on Linux and fails in the widget tests. On the Mac it finds none even then: most likely Impeller's multisampling hides them. Seams would therefore show up only on Linux and other Skia systems. The check allows 2 of 255 steps per channel, because the software renderer is off by one where a colour covers itself.

## Late messages that shape a lane

The first version drew wrong graphs when a finish, a thread root or an opening message arrived late, and its random test left these messages out. All three are fixed:

| Arrives late | Now |
|---|---|
| Finish, with later messages in the lane | The lane stays open and the row shows a plain node. Before, the later rows had no lane |
| Finish, after the last message | Closes the lane, also when the lane was known only from older history and had ended quietly |
| Thread root | The thread forks there and no longer runs on above it |
| Opening message | The lane starts there |
| Opening message or root with a later time than the lane's first message | The lane starts at its first message, or a new message is placed after the known root |
| Message older than a lane of one finished row | The check moves down to it; the lane does not reopen |

The tests now require exactly one node per message, in its own lane. The random test makes about a third of all opening, finishing and root messages late and compares the start and end of every lane with arrival in order. Two more tests use any order of arrival, and random messages that contradict each other. Each of the errors above, the random test and the test with any order failed on the old code. The contradicting messages were added after the fix; that test fails when parts of the fix are removed.

## What the next stage must know

**Derivation** (`lane_map.dart`, pure Dart)

- Do not store anything per row. Keep spans (lane, column, start, end) per column, sorted and disjoint, and answer a row by one binary search per column. Paging and late messages then never recompute rows.
- "Loading older history never changes rows" only holds if a lane **knows whether its start is loaded**. If not, it is drawn up to the oldest loaded row. The app must store "first message of the lane" (no `References`, no loaded thread root).
- A lane found only in older history ends quietly at its last message. Whether it is still open must come from the database.
- Late messages: one older than its lane's start is placed right after that start; one after a finish opens a new stretch. A lane that ended quietly runs on when it gets a new message.
- To keep every message inside its lane, each span also knows its oldest and newest message.
- A late message can change rows that are already shown: a lane can start lower, end elsewhere, or move to another column if its own was taken meanwhile. Heights stay the same. Only paging leaves every existing row unchanged.
- Do not insert a message older than the oldest loaded row; paging will bring it. The prototype does not check this.
- The main service needs column 0 reserved. Otherwise the lane heard from first takes it after a restart.
- Anything that depends on the neighbouring row, such as grouping by sender or the six-hour gap, can change a row's height when a message arrives late. Gaps are therefore rows of their own; the prototype does not group messages.

**Drawing**

- A row reserves room for a bend (22 px below the node) even without one, so a thread that starts later changes no height.
- Rows reach 1 px into their neighbours, and heights are rounded up to whole physical pixels. This requires **opaque** colours: fading a lane mixes it with the background instead of using transparency.
- On phones, corners inside rows have radius 9, not 11: columns are 18 apart and a bend needs two corners. The curves into the tabs keep 11.
- The fade at the lower edge is a gradient of the background colour above the list, not a mask.

**List** (`timeline_view.dart`)

- `CustomScrollView` with `center`: the list grows away from an anchor row. Only a message between the anchor and the visible rows needs a new anchor. Jumping to any of 10,000 rows lays out fewer than 80.
- Three traps, each with a test: a running fling follows absolute offsets and undoes a new origin on its next tick; scrolling in the same frame is not laid out yet and gets lost; the old scroll limits apply until the next layout.
- `anchor` must be 1 normally and 0 near the start of the history, or empty space can be scrolled into view.

## Open for the design

1. **"No crossings" cannot always hold.** A thread that forks from column 1 to column 3 has to pass column 2, and connectors cross lanes, as in the draft. The prototype leaves a small gap in the crossed lane, like a bridge.
2. **Forks:** the draft uses slanted curves; the prototype follows `DESIGN.md` with two round corners.
3. Lanes in the shared "+N" column are neutral, but their bubbles keep the lane's colour. Choose one.

## Not tested

- iPhone, Android, Windows, Linux with a real graphics card, a 60 Hz or slow machine.
- Images that load late and change a row's height, editing, reactions, text selection, 130 % text, right-to-left text, screen readers.
- Very short chats that do not fill the window, and resizing the window while reading history.
- The motion only through single frames and frame times, not by a person watching it.
- Screenshots come from Flutter's own renderer (`toImage`), not from the display.
- Late opening, finishing and root messages in the timed runs; they are covered by tests of the lane logic only.
- Real room data. Time on the graphics card was measured for the whole screen only, see prototype 8.
