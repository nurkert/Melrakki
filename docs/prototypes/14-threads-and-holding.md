# Prototype 14: threads, and holding a message

**Verdict: go for threads, for holding a message and for the lines. Receipts for each thread wait for a decision of the maintainer (T3).** The criteria stand in the build plan of stage 1b since 24 December 2026, before any test, and are unchanged.

| # | Question | Passes when | Result | What follows |
|---|---|---|---|---|
| **T1** | Do threads work between the SDK and Element, both ways, encrypted? | Root, fallback and real answer right in both | **Passed** | We still build the relation ourselves, for reasons below |
| **T2** | Which place in a stored row holds the relation, and does our trigger keep it after a deletion? | 1,000 thread messages, 100 deleted, 100 % known after a restart | **Passed**, after a fault in the trigger was repaired | The database notes the thread; no note in Dart |
| **T3** | Do receipts for a thread and for all work in any order on a second device? | All 8 orders give the same count here and on the server | **Here always right. On the server equal only after it has added up again**, so not at every moment | Read strictly, the criterion fails and the fallback counts: only receipts for all, hidden lanes are read when shown. We advise receipts for each lane; the maintainer decides before piece 13 |
| **T4** | Does a held message stay while rows go, also in a fling? | 0 px at rest, at most 1 px in a fling, 500 random changes | **Passed**, with changes to the list of the app | No cross-fade |
| **T5** | Lines 3 / 1.5 / 2 beside 4 / 2 / 3, distance 18 and 14 on a phone | Pictures at five pixel ratios in both looks | **Passed**: the pictures exist | Advice: 3 / 1.5 / 2 at 18. The maintainer decides |

## Setup

Synapse 1.167.1 and Element Web 1.12.36, both pinned by digest; `matrix` 20.0.0 with our correction; Chrome, headless; Flutter 3.50.2; macOS on Apple silicon, 25 December 2026. Invented accounts on a throwaway server. Other heavy work ran at the same time, so no times are given. Code for T4 and T5: `prototypes/holding/`.

## T1: threads between our client and Element Web

| Direction | Checked | Result |
|---|---|---|
| Here to Element | Three answers stand below the right first message ("3 replies"), none of them between the other messages | right |
| | Order in the thread, readable | right |
| | Automatic reference: no quote | right |
| | Real answer: quote of the right message, not of the last one | right |
| Element to here | First answer | names the first message as thread and as reference, `is_falling_back: true` |
| | Second answer | reference to the answer before it, `true` |
| | Real answer to the first one | reference to that one, `is_falling_back: false` |
| | What our timeline shows | a quote for the real answer only |
| Server | Both threads | same three messages each, all of them only as `m.room.encrypted` |

Sent in two ways: with the SDK's `sendTextEvent(threadRootEventId:, threadLastEventId:, inReplyTo:)`, and with a relation built by the test. Element shows both the same.

**Why still our own relation.** For a real answer the SDK copies the answered text into the new message, where it would outlive a deletion, and it sets no `m.mentions` (both read in `room.dart`). `_prepareSending` already avoids both for plain answers.

## T2: which place holds the relation, and does it survive a deletion?

**Place:** `content."m.relates_to"` in the stored row, 1,000 of 1,000, also for the 10 messages that could not be read. `original_source` is not reliable: 999 of 1,000.

**After a deletion:** 0 of 100 rows still name their thread. The notes name all 1,000.

- The messages: 495 written on this device, 495 by somebody else, 10 unreadable.
- The deletions: 60 seen live (25 own, 25 by their writer, 10 by us as moderator), 40 while this device was off, followed by 120 messages, so that the next sync left a gap.

**The trigger** is in `packages/app_matrix/lib/src/thread_notes.dart` since piece 10:

- After insert and update on `box_events` it notes the thread if the row names one. A row without a relation changes nothing. After a delete it removes the note.
- The SDK writes with `INSERT OR REPLACE`. SQLite calls the delete trigger for a replaced row only while `recursive_triggers` is on. It is off, and the test checks that. Switching it on would lose the notes.
- A pass over old rows finds all threads but those of messages deleted before: 900 of 1,000 here.

**A trigger must never raise an error.** The first version did. SQLite reads no JSON of more than 1,000 levels, and an error in a trigger refuses the row, so the whole answer of the server was not stored. One encrypted message with a deeply nested field stopped the account, also after a restart, and the server cannot see such a field. Now `json_valid` comes first, within `CASE`. Such a message gets no note, so its thread is lost only once it is deleted. A lasting test sends one, live and for the pass over old rows, and fails without the condition.

**A late key:** the note exists before the message can be opened, and stays afterwards.

**A relation only inside the encryption** is noted as soon as the message is opened. The server never saw it, counts the message for the main lane and refuses a receipt for the thread with 400. **Rule: for an encrypted message only the relation outside counts.** The trigger alone cannot tell the difference, so piece 10 takes the inner one away before the message is stored. In a row that an earlier version stored with it, the relation in `original_source` decides.

## T3: receipts for a thread and for all

The plan did not name the 8 orders. They were written down before the first run: which receipt is sent first, which reaches further, and whether both are `m.read.private` or `m.read`. So there are two orders in time, each in four forms. A second test sends three receipts, for all, main lane and thread, in all six orders.

Chat: 5 messages in the main lane, 3 in the thread, then the receipts, then one more in the main lane. Numbers are unread in main lane / thread.

| Order | Further | Right | Second device | Server, in the end |
|---|---|---|---|---|
| all, thread | all | 2 / 1 | 2 / 1 | 2 / 1 |
| thread, all | all | 2 / 1 | 2 / 1 | 2 / 1 |
| all, thread | thread | 4 / 1 | 4 / 1 | 4 / 1 |
| thread, all | thread | 4 / 1 | 4 / 1 | 4 / 1 |

The same for private and public receipts, in an open and in an encrypted chat. Our count is the same after a restart and on a device that signed in only afterwards. Also right here and in the end on the server: the six orders of three receipts, both on the same event, an older one sent last, one private and one public, only the main lane, only the thread, nothing read.

**When the server is wrong.** Synapse adds up its counts every 30 seconds. A new receipt in a lane that never had one does not lower a number that was added up before:

| Added up | Server wrong at first |
|---|---|
| Before both receipts | 16 of 16 |
| Between them | 8 of 16, each time the thread came first and the receipt for all second |
| After them | 0 of 16 |

All 48 were right after the next adding up and one more message. Without waiting on purpose it was 2 of 529 cases, and 0 of 54 in a later run. The test gives the server this second chance and prints how often it was needed.

**The decision.** The fallback does not remove the fault, because a receipt for all lags in the same way. Only the server's own number, which other apps may show, is affected; ours is counted here. That is why we advise receipts for each lane. By the letter of the criterion the fallback counts until the maintainer has decided.

**Signs that only count here:**

| Sign | Here | Server |
|---|---|---|
| `m.fully_read` further than the receipt for the main lane | read up to the mark | unread |
| Own message in the main lane or in the thread | ends the unread ones of its lane, and only of that | all still unread |

The test fails if either sign is taken out of our count.

**Which receipts the server accepts:**

| Event | For its thread | For `main` |
|---|---|---|
| First message of a thread | 200 | 200 |
| Message in the thread | 200 | 400 |
| Edit of it, reaction to it | 200 | 400 |
| **The same message, deleted** | **400** | 200 |
| Message in the main lane | 400 | 200 |

`m.fully_read` with a thread is a 400 too. The server forgets the thread of a deleted message, while our note keeps it.

**Also seen:**

- An invitation counts as an unread message of the main lane until the chat is read: 1 too many in 2 of 2 invited chats.
- Synapse repeats its answer to the same first `/sync`, so a test has to ask with another filter each time.
- Element sends `m.read` for `main` and `m.fully_read` when the chat is open, and `m.read` for the thread once that is open.
- **A fault in our chat list today:** with only the main lane read, it shows 3 unread messages instead of 5. The two in the thread are lost.

## T4: does a held message stay while rows go?

Widget tests with frames of 8.3 or 16.7 ms and the real `AppTimelineView` and `AppBubble`, no real screen. Invented chats in five shapes; changes at random with fixed seeds: other lanes shown, late messages, single messages gone and back, an older page, a new message. Measured is the upper edge of the bubble that stays and is nearest to the middle. In a fling it is compared with the same fling in an unchanged list, for up to 40 frames.

500 changes for each cell:

| Layout | At rest, most | In a fling, most | Frames compared in flings | Without `hold`: moved, at rest / in a fling |
|---|---|---|---|---|
| Desktop, macOS | 0 px | 0 px | 18,322 | 133 / 157 |
| Desktop, Linux | 0 px | 0.05 px, in one fling | 17,389 | 133 / 149 |
| Phone, iOS | 0 px | 0 px | 18,810 | 101 / 105 |
| Phone, Android | 0 px | 0 px | 18,155 | 104 / 118 |

0 px means below 0.000001 px. With `hold` no message left the view that should still be in it. Without it, messages moved by up to 2,987 px at rest and 2,325 px in a fling, and up to 73 of 500 were gone. So the check sees both faults.

**What was needed in `app_timeline_view.dart`:**

- `AppTimelineController.hold({part})`, called right before the change. The held message becomes the fixed point, and the scroll offset moves with it before the layout. `part` names what must not move inside the row, such as the bubble. It also holds when only the heights change and the list of messages is the same object.
- Both lists around the fixed point are new after a hold, because the old ones remember heights of other rows.
- **An animation** (page keys, arrow keys, to the newest or oldest) goes on with the same speed, its way moved along. Flutter's own would have gone back to its old place. Guarded by a test with page up and down on every platform, and one to both ends.
- **The mouse wheel** after a hold with too few rows brings them to the lower edge within the usual animation, not in one frame.
- **The keyboard** stays at its message, or goes to the held one if that message is gone.
- **The list slows down on macOS as on iOS.** Flutter starts a fling anew whenever the estimated length of the list changes, and the braking of macOS does not survive that: the held message left its way by up to 51 px within 40 frames. A fling in the chat on a Mac can now run longer. Nobody has felt it yet.

**Not in the numbers:**

- In 97 to 151 further cases per run no message on the screen stayed. Then there is nothing to hold, and the view goes to the nearest one that is left.
- In 21 or 22 of 500 changes at rest too few rows were left to fill the view. The message stays and empty space shows until somebody scrolls.
- 5 to 14 flings per run reached the end of the shorter list and are not compared from then on.
- The flings left out short chats and lists of fewer than 30 rows.

## T5: the lines

Drawn in whole physical pixels in the real list, rendered by Flutter's test renderer, not photographed from a screen. The pictures are not in the repository; `prototypes/holding/README.md` says how to make them.

| Pixel ratio | 3 / 1.5 / 2 becomes | 4 / 2 / 3 becomes |
|---|---|---|
| 1 | 3 / 1 / 2 | 4 / 2 / 3 |
| 1.25 | 4 / 1 / 3 | 5 / 2 / 4 |
| 1.5 | 5 / 2 / 3 | 6 / 3 / 5 |
| 2 | 6 / 3 / 4 | 8 / 4 / 6 |
| 3 | 9 / 4 / 6 | 12 / 6 / 9 |

What we saw, judged by a program and not yet by a person:

- **1.5x, 2x and 3x:** 3 / 1.5 / 2 is clear everywhere, bends included, and calmer than 4 / 2 / 3.
- **1x and 1.25x:** the straight thin lines are one sharp pixel, and their colours can be told apart. The bends look broken and paler. When the list rests between two pixels, the level part of a bend falls from about 5 : 1 contrast to about 2 : 1.
- **Distance 14** saves 8 px for three columns, but the ring of a start symbol of 20 cuts a notch into the neighbouring line at every pixel ratio.
- In the dark look the blue of the main lane has 4.28 : 1 to the background. That is enough for lines, not for text.

`DESIGN.md` keeps 4 / 2 / 3 until the maintainer has decided.

## What the next pieces must know

**Threads in Matrix (10)**

1. Build the relation in `_prepareSending`: always with `m.in_reply_to`, for the first answer the first message itself; `is_falling_back: false` only for a real answer.
2. Move the triggers to `lib/src/thread_notes.dart` as they are now, with `json_valid`, and install them beside `SearchNotes`, before the first sync. For old databases one pass, in steps.
3. Read the thread from the note, else from the row. Edits and reactions follow their target.
4. For an encrypted message, drop a relation that stands only inside.
5. A message deleted before this device ever saw it has no thread anywhere. It stands in the main lane.
6. `wipe` with `keepMessages` must keep the notes. No `VACUUM`, no `recursive_triggers`.

**Lanes, pure (12)**

1. A message can come without its thread and get it later, or lose it on the server and keep it here. The thread of a message is an input, never worked out again from the server.
2. A lane can consist only of deleted messages. It still needs its place.

**Reading for each thread (13)**

1. Until the maintainer decides on T3, receipts for each lane are the default, with the count worked out here. Its counting rule holds either way: read at or before the position for all or that of the own lane; `m.fully_read` counts for the main lane; an own message ends the unread ones of its lane.
2. The server goes on counting after an own message, so send a receipt for the lane then, or other apps keep their number.
3. Count here. Use the server's number only where the events here do not reach back far enough, and treat it as approximate.
4. Read `byThread` with own public and own private receipts.
5. **A receipt for a thread names the newest message of the lane that is not deleted.** Otherwise it is refused, and everything before it stays unread elsewhere. An edit or reaction in the thread may be named too, also after its target was deleted.
6. A receipt that is refused with 400 is dropped, never repeated without its thread.

**Tabs and answering (16)**

1. A held message keeps the keyboard, so hiding lanes by keys works. A focus inside a message, such as on a link, is not kept.
2. The rows of T1 with an edited, deleted or not loaded first message have run with piece 10, see below.

**The lines (19)**

1. The widths wait for the maintainer; 4 / 2 / 3 stays for "Increase contrast".
2. Below a pixel ratio of 1.5, either draw the bends of the other lanes 1.5 to 2 pixels wide, or let the list rest on whole pixels. Both are ideas, not tried.
3. When the gutter opens and the text wraps anew, call `hold(part: ...)` in the same step.

**Showing single lanes (25)**

1. Call `hold(part: ...)` with the bubble in the same step as the change of the filter. It chooses the message itself.
2. All rows on the screen are built anew by a hold. Pictures may flash, and what a row remembers is lost, such as a running animation or a film that plays in it. Not measured.

## Not tested

- Whether Element's marks follow our receipts for each lane. Only the direction from Element to us ran.
- Element X, other clients, other servers than Synapse, threads through a bridge, two real devices of one person reading at the same time.
- An update of the SDK that empties its tables would empty the notes too; the threads of deleted messages do not come back.
- T4 on a real device or in a release build, its frame time, lists beyond 600 messages, a gutter whose width changes over time, rows that close up over time.
- A fault that a hold makes more frequent: if the fixed point is one of the oldest messages, one can scroll past the oldest one into empty space. `show` does the same.
- T5: a real ordinary screen, a real phone, Impeller, the distance of 24, letters in the start symbols, the curves into the tabs, "+N", a third colour.

## Added with piece 10

| Checked with Element, encrypted | Result |
|---|---|
| Edit, reaction and deletion in a thread, from here and from there | Right in both; the message stays in its thread here, also after a restart |
| First message edited, then deleted | The thread goes on in both |
| First message far above, not loaded here | The thread is known, answers from both sides arrive in it |
| Answers of an app that sends no automatic reference (open chat) | In the thread in both; with a reference but without `is_falling_back` it is a real answer |

- **After a deletion, only our own note tells the thread.** In Element the deleted message turned up in the main lane.
- **A fault of Element 1.12.36:** if a message of the open thread is deleted, its next edit or deletion often is not sent ("Cannot read properties of undefined (reading 'isState')" in its log). The test loads the page anew there.
- **The pass over 100,000 stored rows** takes 9.4 s on the Mac, in about 1,000 steps. The interface was never held up for more than 2.8 ms, the database for at most 14.7 ms, with every 500th message near the size limit. Measured as a test, not in a release build and not on a phone.
- **These times depend on the computer and on the messages.** Measured again on the same Mac while other programs used it, also with 1,000 messages near the limit in a row: 18 to 21 s in all, the interface held up for at most 15.2 ms, one database step for at most 24.6 ms. The older code needed up to 35.1 ms for a step in the same run. So the 16 ms hold for the interface, but not for every step in the database, for which other messages wait.
- **The triggers:** 20 messages are written in 1.2 ms instead of 0.7 ms (median).

## What keeps guarding this

| Test | Runs |
|---|---|
| `packages/app_matrix/test/element/threads_test.dart` | with `tool/with_element.sh`, on `main` and by hand |
| `packages/app_matrix/test/integration/thread_notes_test.dart`, `thread_receipts_test.dart` | with `tool/with_homeserver.sh`, on every pull request |
| `packages/app_matrix/test/threads_test.dart` | on every pull request |
| `packages/app_matrix/test/integration/threads_test.dart` | with `tool/with_homeserver.sh`, on every pull request |
| `packages/app_matrix/benchmark/thread_notes_test.dart` | by hand, alone on the computer |
| `packages/app_ui/test/timeline_view_test.dart` | on every pull request |
| `prototypes/holding/test/` | by hand |
