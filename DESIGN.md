# <picture><source media="(prefers-color-scheme: dark)" srcset="brand/headers/design-dark.svg"><img src="brand/headers/design-light.svg" alt="Design system" width="830"></picture><rp>Design system</rp>

**Single source:** `docs/design/tokens.json`. Colors, type sizes, radii, durations and springs live only there. The clickable draft reads the file directly, the app gets generated Dart code, the website gets CSS variables. The group `site` holds what only the website needs: its landscape, the lanes over it, and text sizes that grow with the window.

## Rules

1. No screen contains its own colors, sizes, radii or durations. A lint test in CI rejects them outside `app_ui`.
2. Screens only assemble components from `app_ui`. A missing component is built there and gets a catalog entry.
3. Every component covers normal, pressed, keyboard focus, disabled, light, dark, 130 % text and reduced motion. All of them are golden-tested.
4. Color carries meaning: service, warning, selection. It is never the only cue.
5. Glass is for floating controls only. Content sits on solid surfaces without gradients. The only fade is at a scroll edge, into the background.
6. Layouts survive text that is 40 % longer, so translations fit.
7. Section banners in `brand/headers/` announce the README's sections and the titles of main documents: letters of the wordmark, four lanes, one small motif, no background. Headings inside long documents stay plain text.

## Scales

| | Steps |
|---|---|
| Type | caption 12, small 13, body 15, title 17, heading 20, large 24, display 28, hero 34 |
| Radii | xs 6, s 10, m 14, l 18, xl 22, xxl 28, full |
| Durations | press 80 ms, fast 160 ms, base 300 ms, slow 450 ms, grow 520 ms |
| Springs | soft (damping 1, response 0.38 s) for everything; pop (0.78 / 0.36 s) only for momentum or delight |

## Global controls

Text size, roundness, density, glass and motion are factors on top of all tokens. Users find them under "Appearance"; they follow the system settings first.

## Components

Names in this list leave out the `App` prefix that the classes carry, such as `AppButton`.

- **Surface:** `GlassSurface` (refracting, frosted, solid), `Card`, `Pane`
- **Controls:** `Button` (primary, secondary, icon), `Segmented`, `Slider`, `SearchField`, `Toast` with undo
- **People:** `Avatar`, `ServiceBadge`, `ConversationTile`, `PinnedTile`
- **Timeline:** `Bubble`, `MailCard`, `OrderCard`, `VoiceMessage`, `Album`, `Poll`, `Quote`, `LaneGutter`, `LaneHead`
- **Reactions:** `ReactionChip`, `ReactionPicker`, `MessageMenu`
- **Input:** `Composer`, `ChannelButton`, `ReplyBar`
- **Layers:** `Dialog`, `Panel`, `LockScreen`, later `Assistant`

The draft shows call buttons in the header. Version 1.0 leaves them out; they return with calls.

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

## Keyboard

`CommandPalette`, `ShortcutEditor` and `KeyCap` read from the action registry. No component binds keys itself.

## Reacting

Mouse: toolbar next to the message, or right click. Touch: long press. Double click adds a heart. Keyboard: focus the message, press Enter. The chosen emoji flies to its place. Where a service has no reactions, such as email, the control does not appear.
