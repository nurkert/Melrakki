# <picture><source media="(prefers-color-scheme: dark)" srcset="brand/headers/design-dark.svg"><img src="brand/headers/design-light.svg" alt="Design system" width="830"></picture><rp>Design system</rp>

**Single source:** `docs/design/tokens.json`. Colors, type sizes, radii, durations and springs live only there. The clickable draft reads the file directly, the app gets generated Dart code, the website gets CSS variables. The group `site` holds what only the website needs: its landscape, the lanes over it, and text sizes that grow with the window.

## Rules

1. No screen contains its own colors, sizes, radii or durations. A lint test in CI rejects them outside `app_ui`.
2. Screens only assemble components from `app_ui`. A missing component is built there and gets a catalog entry.
3. Every component covers normal, pressed, keyboard focus, disabled, light, dark, 130 % text and reduced motion. Tests run every component and screen through these. They compare no stored pictures, because macOS and Linux draw edges and text differently; `app/test/screens_test.dart` writes pictures to look at instead.
4. Color carries meaning: service, warning, selection. It is never the only cue.
5. Glass is for floating controls only. Content sits on solid surfaces without gradients. The only fade is at a scroll edge, into the background.
6. Layouts survive text that is 40 % longer, so translations fit.
7. Section banners in `brand/headers/` announce the README's sections and the titles of main documents: letters of the wordmark, four lanes, one small motif, no background. Headings inside long documents stay plain text.

## Scales

| | Steps |
|---|---|
| Type | caption 12, small 13, body 15, title 17, heading 20, large 24, display 28, hero 34 |
| Radii | xs 6, s 10, m 14, l 18, xl 22, xxl 28, full |
| Durations | press 80 ms, fast 160 ms, base 300 ms, slow 450 ms, grow 520 ms, late 400 ms, hint 500 ms, spin 900 ms |
| Springs | soft (damping 1, response 0.38 s) for everything; pop (0.78 / 0.36 s) only for momentum or delight |

## Global controls

Text size, roundness, density, glass and motion are factors on top of all tokens. Users find them under "Appearance"; they follow the system settings first.

## Components

Names in this list leave out the `App` prefix that the classes carry, such as `AppButton`.

- **Surface:** `Glass` (frosted, solid; refracting follows; solid where text has to be read on it), `ScrollEdge`, `Split` (list beside or before what is open)
- **Controls:** `Button` (primary, secondary, danger, quiet, icon), `TextLink`, `Segmented`, `SwitchRow`, `Spinner` (`LateSpinner` where it is usually fast), `Tooltip` with the shortcut; later `Slider`, `Toast` with undo
- **People:** `Avatar`, `ServiceBadge`, `ConversationTile`, `TitlePill` (opens the identity of the other person), `ComparedPictures`; later `PinnedTile`
- **Timeline:** `TimelineView`, `Bubble`, `MessageNote`, `DayLabel`; later `MailCard`, `OrderCard`, `VoiceMessage`, `Album`, `Poll`, `Quote`, `LaneGutter`, `LaneHead`
- **Reactions:** `ReactionChip`, `ReactionPicker`, `MessageMenu`
- **Input:** `TextField`, `SearchField`, `Composer`, `TextMenu`; later `ChannelButton`, `ReplyBar`
- **Layers:** `Page` (one question on an empty screen, with a place for a picture), `Dialog`, `Notice` and its short form `NoticeLine`, `KeySheet`, `Fact`, `PageStack` (screens lying on one another, with every way back), `Stage` (one part of the app at a time, such as set-up or lock); later `Panel`, `Assistant`
- **Touch:** `SwipeRecognizer`, `KeyboardSpace` with `KeyboardHandle`, `Haptics`
- **Window:** `WindowFrame`, `WindowColumn`, `WindowRow`, `WindowSpace`

## Conversation

- Time and state stand once below a block of messages from one person. A block ends after five minutes, at midnight, and where something has to be explained.
- Protection is mentioned only when something is wrong, in `warning` with a symbol and words.
- Messages from the key backup say so without a warning: it does not prove who wrote them.
- Somebody who reads older messages keeps their place when others arrive. At the bottom the view follows. A solid pill centered above the composer leads back and says how many are new.
- A chat counts as read when its newest message is on the screen and the app is in front. The badge in the list goes at once. Others are not told.
- Two people with the same name are shown with their Matrix IDs.
- A link is underlined. A click shows the server and the whole address first; only a second one opens it.
- What can be done with a message is in its menu: right click, long press, or Enter on the focused message.
- Somebody who cannot read along is explained in full once, afterwards on one line that opens the explanation.
- Below 760 px the list and the conversation take turns, and the search moves to the bottom. Both keep their place when the window changes between the two.
- The scroll edge is 28 px high, at the top and at the bottom. It covers no more, or it would smear dark bubbles.

The draft shows call buttons in the header. Version 1.0 leaves them out; they return with calls.

## Identity

- What the user has to do for it stands on a page of its own before the chats, one question at a time. "Later" is always there, with what does not work until then. Afterwards one notice above the chats leads back.
- A page never takes the screen from somebody who writes because the identity changed. That is a notice in `warning`.
- Whoever wrote a recovery key down is told what it is worth when the set-up did not end: keep it, enter it, or cross it out. This stays until it was read.
- The two recovery keys are never called just "recovery key" on the same page: one is for this device, the other for the Matrix account.
- Creating a new identity over an old one is the least visible way and lists its consequences. The keyboard is on "Cancel".
- A comparison shows every picture with its name. Requests from others are never accepted by Enter.

## Lanes

Rules and data model: `docs/PLAN.md`, 5b.

| Part | Desktop | Phone |
|---|---|---|
| Column distance | 24 | 18 |
| Line: selected / other / single lane | 4 / 2 / 3 | same |
| End: corner radius / distance between bends / last straight piece | 11 / 10 / 6 | same |
| Start symbol | 22 | 20 (16 pinned) |
| Node | 12 | 12 |
| Connector to the message | 1.5 at 40 % | same |

Lanes end like a metro map. The first column sits exactly above the first tab's symbol and runs straight down. Every other lane bends with two round corners and arrives centred on its symbol; the outermost lane bends first, so nothing crosses. Tabs keep the order of the columns. No slanted lines anywhere. When tabs run out of room, the unselected ones show only their symbol.

Chat bubbles carry a trace of the lane color (8 % light, 10 % dark). Mail cards stay neutral.

| Event | Motion | Reduced motion |
|---|---|---|
| First opening of a chat | Lanes grow top down, nodes appear as the line passes (`grow`); text is readable at once | Final state |
| Sending | A drop runs from the tab up its lane; the node appears on arrival; the lane swings briefly within that row | Final state |
| Thread finished | Lane curves back into the main lane, its tab disappears | Final state |
| Looking at a lane (pointer rests, tab held) | Other lanes fade to 20 %, nothing moves | Same |
| Showing only one lane, hiding a lane | Its messages fade, then the rows close up around the message in the middle; back the same way | Cross-fade |
| Switching the reply tab | Line widths swap | Final state |

## Window frame

There is no title bar. Content reaches the top edge and the window's controls float in the app's own top area. The system still knows the title.

| System | Controls |
|---|---|
| macOS | The real ones. The system draws and places them, never the app |
| Linux | Circles of 28, centred 36 from both edges. Side, order and selection follow the desktop; a tiling desktop gets none |
| Windows | Areas of 46 x 48 in the upper right corner; close turns red under the pointer |

- `WindowFrame` surrounds the whole app once, also the lock screen, and adds the controls to the safe area. Screens never ask for the platform.
- Columns side by side are each a `WindowColumn`, so only the one below the controls makes room.
- A row beside the controls is a `WindowRow`. It stands on their line: 26 below the edge on macOS, where the system decides, 24 on Windows, 36 on Linux and wherever nothing is beside it. Where the line is tight, the row is at most 44 high.
- The controls are translucent and hide nothing. What scrolls below them fades out completely down to `WindowSpace.bottom`.
- In a window that fills the screen the outer control reacts up to the corner.
- The upper 60 move the window wherever nothing else reacts. Whatever reacts there must change the pointer's shape; that is how the frame recognises it.
- Behind another window the controls lose their ground until the pointer comes. High contrast gives them an edge.
- The smallest window is 420 x 520.

## Keyboard

`CommandPalette`, `ShortcutEditor` and `KeyCap` read from the action registry. No component binds keys itself.

## Reacting

Mouse: toolbar next to the message, or right click. Touch: long press. Double click adds a heart. Keyboard: focus the message, press Enter. The chosen emoji flies to its place. Where a service has no reactions, such as email, the control does not appear.

## Touch

A gesture is a shortcut, never the only way: each has a visible control or a menu entry, a command in the action registry and an action for screen readers.

| Gesture | Where | What happens |
|---|---|---|
| Swipe from the leading edge | Every screen that lies on another, dialogs with several pages | Back. The page follows the finger and the one below comes into view. Letting go decides by where the movement is heading, and it can be caught again at any time |
| System back | Android | The same step back, with the preview the system draws |
| Swipe a message towards the middle | Conversation | Reply. The message follows with resistance; a tick marks the point from which it counts |
| Swipe a row | Chat list | One action per side, by default read or unread, and mute. The colour field shows symbol and name; undo follows |
| Long press | Message, chat, lane tab | Menu, or the look at one lane |
| Pull down | Sheets | Closes them, with the speed of the finger |
| Drag the conversation down | Keyboard is open | The keyboard goes with the finger |
| Tap the status bar | iPhone, iPad | To the top |
| Pinch, double tap, pull away | Pictures | Zoom, and close back into the message |

- **Leading** means right in languages that run from right to left.
- The edge belongs to going back. Everything that moves sideways, such as the lane tabs, starts beside it.
- A direction is settled after a few pixels; scrolling always wins over a doubtful swipe.
- Nothing is deleted or sent by a swipe alone. Unsaved input is kept, not asked about.
- On the lock screen, and while the vault closes, no swipe leads back to content.
- Haptics mark one point per gesture, the one from which it counts, and follow the system's setting.
- Reduced motion: the page still follows the finger, the rest is a short cross-fade.
- Touch targets are at least 44 x 44, also where the picture is smaller.
- On touch screens of Linux and Windows the same gestures work; a trackpad goes back with two fingers.
- `PageStack` is the only place that knows how to go back: the swipe, the back button, `Alt+G`, Esc, the mouse's back button, two fingers and the system's step all end there. A screen says which pages lie on one another and what back means, or that it is not possible now.
- The edge is 24 wide, plus the safe area. Where the system keeps the edge for itself, its own step is used instead.
- Letting go counts if the movement would come to rest beyond half of the way. The page changes only once it is out of sight; until then a swipe can be taken back. Another step back, or a touch on what is uncovered below, finishes it at once, so that nothing is lost by being quick.
- Only a page that a finger set in motion can be caught anywhere on it. While a page comes in after a tap, going back starts at the edge as always.
- What moves back and looks still takes touches again, even if its spring has not come to rest.
- A page below keeps its state but takes no focus, no touch and is not read out.
- Up to a width of 560 a dialog is a sheet at the lower edge with a handle, above it stands in the middle. Pulling closes the whole sheet, and only once the content of the page below the finger is scrolled to the beginning.
- The keyboard moves with the finger on iPhone and iPad. Elsewhere it closes when the finger reaches it.
- Tapping the status bar and `Ctrl+Home` or `Cmd+Home` do the same.
