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
| Durations | press 80 ms, fast 160 ms, base 300 ms, slow 450 ms, grow 520 ms, late 400 ms, hint 500 ms, spin 900 ms, glow 1600 ms, linger 2600 ms, undo 5000 ms, typing 80 ms, wait 8000 ms |
| Springs | soft (damping 1, response 0.38 s) for everything; pop (0.78 / 0.36 s) only for momentum or delight |

## Global controls

Text size, roundness, density, glass and motion are factors on top of all tokens. Users find them under "Appearance"; they follow the system settings first.

## Components

Names in this list leave out the `App` prefix that the classes carry, such as `AppButton`.

- **Surface:** `Glass` (frosted, solid; refracting follows; solid where text has to be read on it), `ScrollEdge`, `Split` (list beside or before what is open)
- **Controls:** `Button` (primary, secondary, danger, quiet, icon), `TextLink`, `Segmented`, `SwitchRow`, `Spinner` (`LateSpinner` where it is usually fast), `Tooltip` with the shortcut (never for what comes up below a resting pointer), `CountButton`, `KeyRecorder` (shows the keys of a command and records other ones), `Row` (something to open or do in a dialog, with what is set now), `Choices` (a few choices with what follows from each), `Slider` and `Scrub` (moves through what lasts, by finger, arrow key or screen reader)
- **People:** `Avatar`, `ServiceBadge`, `ServiceMark`, `ConversationTile`, `SearchHit` (a found message in the list), `TitlePill` (opens everything about the chat), `ComparedPictures`, `Readers`, `PersonRow` and `SectionLabel` for dialogs, `PersonChip` (somebody who was chosen), `Request` (somebody waits for an answer); later `PinnedTile`
- **Timeline:** `TimelineView`, `Bubble`, `Quote`, `MessageNote`, `DayLabel`, `NewLabel`, `VoiceMessage` with `Waveform`, `PlayButton` and `SpeedButton`, `PlaceCard`, `Poll`, `LinkCard`, `Sticker` and `StickerNote`; later `MailCard`, `OrderCard`, `LaneGutter`, `LaneHead`, `JoiningLane`
- **Pictures and files:** `Picture` with `PictureRoom`, `PictureTag`, `PictureButton` and `PictureProblem`, `Album`, `FileRow`, `Viewer` (one picture or film in large), `PlayerBar` (the controls of a film), `PlayingBar` (what plays elsewhere), `DropTarget`
- **Reactions:** `Reactions`, `MessageMenu` with the row of symbols, `EmojiPicker`
- **Connecting:** later `ScanCode`, `PairingCode`, `StepList`, `ServicePage`, `ChoiceRow`
- **Input:** `TextField`, `SearchField`, `Composer`, `VoiceButton` and `VoiceRecorder` in it, `UnsentVoice` and `ReplyBar` above it, `ComposerArea` (the field with everything around it), `DateTimeField` (a moment ahead), `TextMenu`, `LaneTabs` (where the text goes); later `ChannelButton`
- **Layers:** `Page` (one question on an empty screen, with a place for a picture), `Dialog`, `ContextMenu` (beside a row or the pointer), `Notice` and its short form `NoticeLine`, `Toast` with one action such as undo, `KeySheet`, `Fact`, `PageStack` (screens lying on one another, with every way back), `Palette`, `FindBar`, `Stage` (one part of the app at a time, such as set-up or lock); later `Panel`, `Assistant`
- **Touch:** `SwipeRecognizer`, `SwipeToReply`, `SwipeActions`, `KeyboardSpace` with `KeyboardHandle`, `Haptics`
- **Window:** `WindowFrame`, `WindowColumn`, `WindowRow`, `WindowSpace`

## Conversation

- Time and state stand once below a block of messages from one person. A block ends after five minutes, at midnight, and where something has to be explained.
- Protection is mentioned only when something is wrong, in `warning` with a symbol and words.
- Messages from the key backup say so without a warning: it does not prove who wrote them.
- Somebody who reads older messages keeps their place when others arrive. At the bottom the view follows. A solid pill centered above the composer leads back and says how many are new.
- A chat counts as read when its newest message is on the screen and the app is in front. The badge in the list goes at once. Others are not told. A chat that was marked as unread by hand stays open and unread until somebody comes back to it or writes.
- A line stands above the first new message, and the chat opens there if the new ones do not fit on the screen. It goes when somebody writes.
- An answer shows its message small above its own text. A press goes there and loads older messages if it has to; the message glows for a moment. What is missing, deleted or unreadable is said in words.
- What a text answers or changes stands in a pill above the field. Arrow up in an empty field takes the last own message, Esc lets go, and the text from before comes back. The draft remembers all of it. If an answer takes the place of a changed text, "Undo" brings the change back until somebody types on. The list shows an unsent text as "Draft". If the message cannot be loaded, the pill says so and offers to try again or to go on without it; the text is never held back without a word.
- A message of a thread says so above its block, "Thread: Deposit", in the colour of its lane, and every message says it to a screen reader. A press goes to the first message.
- "Reply in thread" is in the menu of every message of the main lane and leads to the thread if there is one. "Reply" stays in the lane of the message that is answered.
- A thread is called after the beginning of its first message, or the oldest one that is here, and always with the word "Thread" outside of its tab: the words are somebody else's. Those of an ignored person name nothing. Where two begin with the same words, who began it and when is said as well, by the tooltip, in lists and to a screen reader. People read "thread" everywhere; "lane" is a word of this document and the code.
- An edited message says so after its text. A press shows every version. If a newer one is hidden, that is a warning.
- An own message is deleted at once and can be brought back for five seconds. Leaving the chat ends that time. The words say "will be deleted", because the server has not answered yet, and a refusal is said wherever the user is. For a message of somebody else a dialog asks first and says that the reason is not encrypted.
- What waits is said about what waits: a message, a reaction, an edit or a deletion each in its own words. A change that waits is dimmed or has a clock. One that failed stands below the message with "Send again" and "Leave it".
- Who has read is shown by tiny pictures at the message up to which they read. In a chat with one person only below own messages.
- Who is writing stands in place of the names below the title. The warning that a chat is not encrypted stays before it.
- Somebody who left a chat or was put out of it can read on, with the reason, until they close it. Whoever may not write is told so in place of the field.
- Where they are only a line, a poll, a sticker and a place say first what they are, then the words of the sender: "Poll: Lunch?". Until such a kind can be used here its line promises nothing.
- The coordinates of a place stand only in the conversation, before the name its sender gave it. The list, quotes, pins, notices and the search say "Place" or "Location".
- A place is a card with coordinates and no map, because loading one would tell somebody else. What the sender calls it stands below and never hides the numbers. "Location" ("Standort") is only where somebody says they are themselves, "Place" ("Ort") is any other. This holds everywhere: on the card, in the list, for screen readers, and for what is sent by typing. A place that does not say which it is counts as "Place". An area has two decimals, so that it does not look more exact than it is.
- "Open in maps" has the arrow out of a box. A dialog names the map and the whole address first. For the keyboard it is in the menu of the message, as the card is no stop of its own.
- **Sending a place** is one field for coordinates in any usual way of writing, then the question how exactly. Both answers show the numbers that would leave, and neither is chosen before. Enter leads on and never sends. The clip and the menu say "Place", because it does not say that somebody is there. What can be read in two ways is not guessed: a sentence says how to write it, once somebody pauses.
- A sticker is a picture without a bubble, at most 160 px wide and high and never larger than it is. Its room comes from what the message says, so nothing moves when it arrives. Its name is read aloud and shown in the list, but not beside it. What has to be said stands below it as with every message; a quote above it has its own quiet ground.
- It plays three times, or for 16 seconds, and then rests with a small round sign for playing. That sits on the outline of the drawn figure, at the top and the end, in the colours of text and ground turned around with a thin ring, so it belongs to the sticker and shows on every ground. A press plays or stops it. It stands still while nobody can see it, and at most four play at once; the others wait, and a press plays one at once. With reduced motion it plays only when asked, once. No picture that moves flashes more than three times a second: its frames stay longer then.
- A sticker that does not load by itself, or cannot be shown, is a narrow note with its name, the reason and what can be done.
- **Forwarding one** asks for the chat first and shows sticker, name and chat again before anything leaves. It says only that the sender is not added, and not that nobody could recognise the picture. Enter leads on and never sends. A chat that is not encrypted says so in the list and again above the button.
- **A poll** stands in its bubble: the question, how many answers one may choose, then the answers. Each has its number and share at the end and a bar below it. The room for the bar is always there. Beside the numbers a long answer can need a line more; whoever reads further up keeps their place all the same.
- The result shows after the own vote, after the end, or after "Show result", also in the menu, because numbers that come first lead people. The own choice is a dot in a ring, or in a square where several can be chosen. Every answer has its ring as long as one can vote. After the end, and for whoever may not vote here, only the own choice has one: an empty ring is something to press. What has won is bold and has a check mark. Nothing has won while a vote can still be missing.
- **Voting is one press on an answer,** and another one takes it back; there is no button to send. A vote on its way is a paler dot, and "Sending your vote" stands in place of the number, so that the card keeps its height. One that was refused is said below the poll with "Send again" and "Leave it". When as many answers are chosen as the poll allows, one more press says so and changes nothing. Two quick presses are two choices and no reaction.
- By keyboard a poll is one stop like every message. The arrows down and up go through its answers, the space bar or Enter chooses, and up from the first answer leads back to the message. Its menu names this way.
- "Show votes" on the line of the number opens who voted for what, by name below each answer. It is there as soon as the result is, and never before.
- **The form of a poll** begins with a question and two answers. Enter leads from field to field and makes the next answer; it never sends. What is missing is said at its field once somebody presses "Start poll"; the keyboard goes there, and the words are in view also with large letters. Two equal answers are named when their field is left. Closing the form keeps what is in it and says so; only "Discard" throws it away, with "Undo". The clip then offers "Continue poll".
- **Ending a poll** and changing one are in its menu. "Change poll" is there for the author as long as the poll is open, and only a press says that somebody has voted: a menu that comes and goes would tell it for a hidden poll. Ending asks once and names no "Undo", because there is none.
- A poll that hides its result says when it appears and nothing else: not how many have voted, nor that anybody has. This holds for screen readers and the list too.
- **What is uncertain about a result is one short line below it**, the only one with the sign of a warning, and "Details" on the same line opens all of it. First comes what can still change the result: votes that may be missing or cannot be read. Then an end that is not confirmed, a change that came too late, and votes that are not confirmed or were not encrypted. What merely follows from the rules, such as late votes and ignored people, is no warning; it is behind "Details" alone. Why the own vote does not count is always there at once, in words and without a sign. While votes are still asked for, it says "At least".
- An author can change a poll until somebody has voted. A later change is not shown, and the poll says so; one that hides its result says it only after its end, or it would tell that somebody has voted. A correction before the first vote is seen at once, in the list, in pins and in the search as well.
- The end of a poll is a quiet line and no news. Until the server has it the poll says that it is waiting to end, and takes no more votes here. A press on it goes to the poll. If it is not from somebody who may end the poll, it says that it is not confirmed and does not repeat the question.
- Two people with the same name are shown with their Matrix IDs.
- A link is underlined. A click shows the server and the whole address first; only a second one opens it. A Matrix link stays in the app, see below. The menu of a message lists each of its links once, so that a keyboard gets to all of them.
- **A link preview is the word of the sender.** It is one quiet card below the text, in the bubble of the message. The line with the site comes first, in the strongest colour, and is made from the link itself; title, description and picture come from the sender and stand below it. A long site is cut at its front, between two names, so that its owner stays in sight. The card has no colours or logos of the site. It opens through the same question as the link.
- One message shows one preview, of its first link that has one. A wide picture stands above the words, any other small beside them. Its room is there before it comes and stays if it fails, so nothing jumps; where pictures do not come by themselves there is no room and no button for it. An animated one stands still.
- For a screen reader the message stays one part: after its text "The sender's preview of" and the site, and an action that opens the link.
- "Link previews" in the account has two switches, for encrypted chats (off at first) and for all others (on). They work at once. A device at work has none.
- What can be done with a message is in its menu: right click, long press, or Enter or the space bar on the focused message.
- A toast at the bottom lifts the newest messages by its height, so that it lies on none of them. Whoever reads further up is not moved.
- The title, the count of pins and the way back lie on text, so their ground is solid.
- Somebody who cannot read along is explained in full once, afterwards on one line that opens the explanation.
- Below 760 px the list and the conversation take turns, and the search moves to the bottom. Both keep their place when the window changes between the two.
- The scroll edge is 28 px high, at the top and at the bottom. It covers no more, or it would smear dark bubbles.

The draft shows call buttons in the header. Version 1.0 leaves them out; they return with calls.

## Around the field

- **The field says where a text goes, at every moment:** by the filled tab, by its own words ("Message in the conversation", "Reply in the thread: Deposit") and by the name and colour of the arrow. The recorder, the preview of files and the dialog for a place name the lane as well. A chat without lanes shows none of it.
- **Only the user changes where the text goes.** No message, notice, jump or failure does. If the first message of a thread is taken back before anybody got it, there is no such thread. A field that holds something stays there and sends nothing until somebody chooses "Write to the conversation"; only an empty one goes back by itself, and says so. What is prepared for a moment, such as a recording or a picture, goes to the lane that was chosen when Send was pressed.
- There is one text for each chat, and it moves along when another tab is chosen. What it answers goes only if it stands in that lane too. An edit ends, and "Undo" brings it back.
- If nothing can be sent into threads any more, the text stays where it is and nothing is sent until somebody chooses "Answer in the conversation".

- From the bottom up: the field, the tabs of the lanes if there are any, and **at most one bar**. A panel, such as the one for stickers, takes the place of the keyboard on a phone and stands above everything here on a desktop.
- What is more urgent or more fleeting comes first. Within one rank the older bar stays, so that nothing pushes away what somebody reads.

| | Bar | Why here |
|---|---|---|
| 1 | Nothing can be sent: a new identity | Somebody has to decide first, and only this says why the arrow is grey |
| 2 | The recording ends soon | The only one that runs out by itself, after a minute at most. The recording itself counts down as well, for when this has to wait |
| 3 | Something was not sent | A text nobody may believe to be out |
| 4 | What the text answers or changes | It rules what the field does |
| 5 | A preview of what the text brings along | It goes out with the text |
| 6 | A voice message that is not sent yet, or one that has reached its end | It was begun, and it waits without harm |
| 7 | Another version of the draft | Can be looked at any time |
| 8 | Who cannot read along, and who is ignored | Good to know, and stays true |
| 9 | What goes out later | Goes on by itself |

- If others wait behind it, the bar ends with a button such as "+2", and a screen reader and the tooltip say what they are about. If something among them was not sent or stops sending, the button carries the sign of a warning. A press or `Alt+Shift+H` (`Command+Option+Shift+H` on a Mac) shows all, one above the other. The first stays at the field and does not move, nor does the button, which then shows an arrow down. Only if no other could be seen beside it, the first becomes one line.
- The button is as narrow as a finger allows and always at the end of the first bar, whatever that is: the words need the width.
- **"Not sent" is said in these words**, never only by a reason. "Answer not sent" and "Change not saved" name what waits behind, so Esc lets go of exactly that. The bar belongs to its text: it goes when the text is deleted, comes back with the chat, and has "Try again". A reaction or a pin that failed is no text; it is a toast. After a lock nobody knows about the failure any more, only the draft is there.
- What somebody has just begun is never hidden from them. If an answer, a preview or a kept recording lands behind something else, all bars open and show it, however little room there is. The same happens when a bar with the keyboard in it, or a recording that is being heard, would be pushed behind another.
- While a warning stops sending, the answer keeps its place in the draft and comes back. Nothing behind another bar is dropped by a key, unless that bar names it.
- **Esc lets go of one thing at a time:** a menu or dialog, the panel, the open bars, the preview, the answer or edit, the search, the single lane. The step back of a phone closes the open bars in the same way. In a recording Esc still discards, except that with all bars open it closes them first.
- At least 40 % of the height between the header and the keyboard belongs to the messages. If a bar does not fit, it becomes one line, and a press on that line leads to all of it. A bar is measured before that is decided. The line says the one thing that matters: "Sending is blocked", "Not sent". A warning is as dark as the text on it. A recording gives up its waveform first, and never that it is not sent. The open bars scroll, and so does a long text; the first bar stays, and a cut one is seen by half, never as an empty edge. Only where there is less room than one line for the field and one for a bar, and the words of another while all are open, do the messages give way.
- Bars grow up from the field in `base` with 14 px of rise. What takes the place of another bar is there at once, so there is never nothing in between. The field, its text and the keyboard never move. The end of the chat goes along, and whoever reads further up is not moved by a pixel. With reduced motion everything is in its place at once.
- **Outside this order:** what plays elsewhere. It is not about this field and often not about this chat, so it stays at the list, or under the title on a phone, where it counts as part of the header. The bar of a single lane is at the header too. A recording that runs is no bar, it is the field itself. Where nobody can write, a sentence takes the place of the field.

## Day and time

- One month to choose the day from, and the time below it as text: nobody turns a wheel. "9", "9:30", "21.15", "0930", "9 Uhr 30" and "9 pm" are all understood. The text is put into the usual form once somebody is done with it, never while they type. What is typed takes the place of what was there.
- The month always has six weeks and a name on one line, so the arrows and the days stay under the finger. Today has a point below its number, the chosen day a filled circle and bold digits. What is too early or too late is pale and cannot be chosen, and the arrows end with the last possible month. Why it ends there always stands below the days.
- All days are one stop for the Tab key. The arrow keys, Page Up and Page Down, Home and End move and choose at once; the arrows follow the direction of reading. A screen reader hears the weekday, the date, "today" and "not possible".
- The language and the system decide between 12 and 24 hours, the region about the first day of the week. With 12 hours "AM" and "PM" stand beside the field and hold for what does not say it itself.
- Below the field stands quietly what it takes, also while it is empty. A warning takes that place half a second after the last key and says what is possible. The room for the longest of these sentences is always kept, so none of them moves the days. On a phone it stays above the keyboard. A screen reader hears a warning once for each reason, although the time it names moves on every minute.
- When the clocks change, a time that is missing becomes the one after the change, and of two equal ones the first counts. Both are said in a sentence, with the day if the new time lies on the next one, as in Greenland. The time that was meant comes back with the next day that has it.
- A time that passes while somebody hesitates is refused at once. No other day or time is ever chosen for them. If the device comes to another zone, a moment that was set before stays and shows its time there, and a typed time means the new zone.

## Pictures and files

- The room of a picture comes from the size its message names, before anything is loaded, so nothing moves later: at most 380 high, never larger than the picture, at least large enough for a finger. Until it is there its colours fill the room, then it fades in once. What is long or wide is cut in the chat and says "Long" or "Wide".
- Pictures that somebody sent one after the other are one bubble: rows of one to three that fill the width, in the order of reading, up to ten. Each has its own menu, name and answer; the caption and the time belong to all.
- A file is a quiet row: a symbol for its kind, the name and the size. A long name is shortened in the middle, because its end says what it is.
- Loading and sending show a ring with a cross in it, and a percentage in words where it lasts. A ring that would show only for a moment does not appear.
- Every problem is one sentence on a calm ground with a way on, such as "Try again", and the way does at once what it says. On a small picture it is a symbol, and the sentence is read out and shows in large. What cannot end differently is not offered again: a picture that was too large has "Send smaller", which leads back into the preview.
- What came unencrypted in an encrypted chat says so on the picture itself and in large; a press on it explains what that means. Where a stranger wrote, a picture waits behind "Load" with its size.
- Symbols and words on a picture stand on `mediaOverlay`, so that they can be read on any picture.
- An animated picture plays three times in the chat, then rests with the word "Animated". In large it goes on and the space bar stops it. With reduced motion it never starts by itself.
- **In large** a picture grows out of its place and goes back into it; if the place is gone, it fades. The ground is the colour of the window, so that opening it is not a change of world. Two fingers, the wheel, a double click and the keys zoom towards the point that is meant. A swipe to the side or an arrow key leads through all pictures of the chat, a swipe up or down puts it away. A long page begins at its top, wide enough to be read. A tap hides the controls. If only the preview is there, that is said at the lower edge and covers nothing. A finger that begins on something in the middle still turns the page, and an arrow key goes on at the edge of a zoomed picture. The lock removes it like everything else.
- **Before sending** everything chosen, pasted or dropped is shown once more, with the message it answers, a caption, the order and the size "Small", "Normal" or "Original". The caption, what goes out unchanged with what it can tell, and every reason against sending stay above the button, however many files there are; what was left out stands above them. What the server does not take is said there too, before anything is loaded up, for pictures once they are prepared and with a smaller size to choose. Rows are dragged, or moved by the arrow. More can be added, pasted and dropped here. Closing stops everything that is not stored yet, and "Undo" brings the choice back for five seconds.
- While files hang over the window, the conversation is one large target that names the chat, or the preview if it is open. The window takes them only where something can be sent.
- Saving, sharing and opening elsewhere are the only ways out, each a choice of its own. A program is never opened, only saved, after a sentence about what it can do, also if it claims to be a picture. What claims to be a picture and is not recognised as one opens elsewhere only after a sentence. Where the system does not ask before a file is replaced, the app does. What was opened elsewhere is a copy, and that is said.
- An arrow out of a box means that something leaves the app. Two arrows that part mean that it opens large.

## Voice messages, sound and films

- **A voice message** is a button, the waveform with the time below it, and one place at its end: the speed once it plays, "Send again" if it failed, and nothing before: what looks like a button is one. That place is always kept, so the waveform never changes its width. What was not heard yet is quieter, but stands out with at least 3:1 on every bubble. A red point beside the time says that it was not heard yet, and a screen reader says so in words. A line below the waveform is kept free for the text of the message.
- The waveform is the way through it: a press goes there, a finger or the mouse drags, the arrow keys step by five seconds. While it is held it shows the place of the finger. Drags begin a little earlier than the swipe to answer, so both work.
- 1x, 1.5x and 2x hold for all voice messages and are remembered. Music and films always play as they are.
- One thing plays at a time. After a voice message follows the next one of the same side directly below; anything else in between ends the row.
- What plays goes on when the chat changes. A bar with the name, the time, pause and close is there as long as less than half of the message can be seen, also in its own chat: at the lower edge of the list, so that no chat moves when it comes or goes, and under the title in a chat on a phone. A press on it leads back to the message. If the chat is left for good, what plays ends.
- A sound file keeps its quiet row and gets the button, with the line to move along and the time below. They are there from the beginning, so that the button never moves away from the finger. The length stands only there.
- **What a stranger claims** is only a first guess: the length of the player replaces it as soon as it is known, and a waveform that is missing, flat or odd is read from the file or drawn as a calm line. Files are read one after the other, only while somebody looks, and not beyond fifteen minutes.
- **Recording.** The microphone stands where the arrow stands once there is a text. A finger that stays on it speaks and sends by letting go; sliding up locks, sliding towards the start discards. The way can change at any time, and the longer one counts. The lock closes and the hint fades with the finger, and both are felt. Only a finger lifted near the button sends: from half of a way on, or anywhere further off, lifting it locks. A short touch, a click or the key locks at once: nobody has to hold anything. If the system takes the finger away, for example to ask for the microphone, or if a call or the limit ends the recording below it, it is locked, never sent.
- Locked, it has discard, pause, go on and send. Paused, it can be heard and moved through before it goes out. Enter sends, Esc discards, also while the name of a button is shown, and the space bar pauses. Discarding can be undone for as long as every toast stands, also after a look into another chat. From one minute on it is paused and asked first, with the keyboard on "Keep": nobody says minutes again just like that.
- The limit is fifteen minutes. The last minute says so in a sentence above the field and counts down in the recording, and at the limit it can still be heard and sent.
- **Nothing is sent by leaving, and nothing is lost in silence.** Another chat, a covered phone, a closed window and the lock end the recording and free the microphone. What was said stays with its chat like an unsent text: the list shows it as a draft with its length, before the text if there is one too. In the chat it stands above the field as "Voice message, not sent yet", to be heard, sent or discarded, and the field stays free. The microphone is back once it is gone; until then its key leads to it. A call pauses it. On a computer another window or a hidden one changes nothing.
- The system asks for the microphone at the first use and never before. A refusal is one sentence with the way to the settings, where the system has one.
- **A film** shows its first picture and its length. It opens in large like a picture and plays there, because somebody pressed play; a film reached by turning the page waits. The controls are one bar: play, the time, the line, the length, the sound. They leave after `linger` while it plays and nobody moves, and come back with a move, a touch or a key. They stay as long as the keyboard or a screen reader is at them. With reduced motion they do not fade.
- Closing a film ends it. A voice message goes on, a film does not: nobody wants to hear a film they cannot see.
- What this device cannot play is one sentence with what works instead: save on a computer, share on a phone.

## People and chats

- "New chat" has one field for a name, a Matrix ID or a link. People one writes with come first and without asking a server. Everybody is shown with the full ID, and it is never cut. An ID that no server confirms can be used, but says so. Enter takes somebody the user writes with, or the one person that was named exactly; for everybody else it leads into the list, so that nobody writes to a stranger by a quick key.
- A person leads to the chat there is, never to a second one.
- A private group is encrypted without a question. For a group open to everybody the encryption is a question without an answer chosen beforehand, and both answers say what they cost.
- Invitations, own requests, and what others have ended stand above the chats: at most two, the others in a dialog of their own, so that no stranger can push the chats away. What others have ended comes first, then own requests, then people the user knows, and strangers last. A card has at most three lines of text, and an overlong ID is shortened in the middle with its server in sight. All invitations from strangers can be declined at once, after a question. Pictures of strangers are not loaded. After "Decline" there is a moment to ignore the person as well.
- Inviting is choosing first and one button then. Who could not be invited stays chosen and is named.
- A Matrix link first says which address it leads to and that servers will be asked. The preview shows whether the chat is encrypted before anybody joins. A link to a chat one is in opens it at once.
- The title of a chat opens everything about it. What somebody may not change is shown without an arrow; what they may not do at all is not there. Choices with consequences for others wait for "Save". Only what was changed is saved. What was typed stays until the app locks, and says so if somebody else has changed the same meanwhile.
- Roles are Owner, Administration, Moderation and Member, each with one sentence. What cannot be taken back is said before it is saved.
- A name that looks like a Matrix ID is not shown as a name, unless it is the own ID of that person. Two chats or people with the same name show their ID, in the list, in the title, among the members, and where names stand together. Letters that only look alike are not recognised.
- Swipe, right click, long press and keys do the same with a chat in the list: read or unread, and mute. Undo stays for five seconds. A chat that was silent goes back to what it was before, such as mentions only. The keys mean the chat with the keyboard focus, otherwise the open one.

## Finding

- **In the list:** one field finds chats by their name at once and messages a moment after the last key. Chats come first, five of them until somebody asks for all. Old hits stay until the new ones are here, so nothing flickers.
- With one letter only chats are looked for, and the list says that messages need two. A key that writes something leads from the results back into the field.
- What was found is bold on the ground `mark`, so the colour is not the only sign. A hit begins a little before it and takes two lines.
- Opening a hit keeps the search; opening a chat ends it. Arrow down leads from the field into the results, and arrow up from the first one back.
- **In a chat:** the bar takes the place of the title, on solid ground. The newest hit comes first and Enter goes up to older ones; the arrows point the way the view moves. It does not begin again from the other end. The keyboard stays in the field, and Esc gives it back to the composer. The hit it is at keeps a ring, like the message at which the keyboard is, because all hits carry the same mark. The keys of the search, pressed again, select the old text. Esc works from anywhere in the bar and from the composer, and the system's step back closes the bar before the chat. The view stays where it is. How far back was searched stands in the bar itself, once there is no older hit, and the timeline makes room for it.
- **Honest about its limits:** only what this device has can be found, and the search says so where somebody would otherwise think that there is nothing. That holds for the list and for a chat, also while older messages are still being prepared or new ones could not be taken in. Older messages come from the server only after a press, ten pages at a time, and that can be stopped.
- **Palette:** near the top, on a phone a sheet with the field at its top. It holds only what can be done now. Without a text the last chats come first, then the last commands, then all others. The keyboard stays in the field, and pointing at a row marks it. The quiet word at the end of a row takes at most 40 % of it; a sheet leaves groups out and shows a found member below the name of the chat. A screen reader hears what Enter would take. A command runs once the palette is closed and means what had the keyboard before, or says that it is not possible any more.

## Notices of the system

- Whoever could get messages is asked once, in a notice above the chats, before the system asks: what is shown at first, and that the system asks next. It waits until there is a chat and the identity is done. "Later" is final there; the settings still offer it.
- The settings have one line with what is chosen, and a crossed-out bell if the system blocks it. Behind it are three choices in this order: off, without content, with name and text. The last one says that others can read along, and shows a warning about the history of the system while it is chosen.
- A refusal is a warning with the way to the settings of the system. Nothing asks again by itself.
- A notice says "New message" or how many, never what the app is called: the system does that. With content its title is the chat and its text the message on one line, with the sender only in a group.
- A click leads to the chat, to the invitations, or to the list if it stood for many chats. It takes nobody away from an open dialog.

## Set-up

- The first page has one button for most people. Below it, quietly, stands the way for a device that somebody else manages; it leads to one page more, before the passphrase.
- That page says once what holds on such a device and where its limit is, and asks for the days. Seven are chosen. That the days can only be shortened later stands directly below the question. The keyboard starts on no button, so that nobody goes past what lies below the window. Afterwards nothing warns or marks it again.
- A page never promises what is not built, and says what it cannot do in the same quiet voice as the rest.

## A device that somebody else manages

- Without a chosen chat the app shows one sentence and one button, "Choose chats". Nothing is chosen beforehand.
- The choice is one list with a search field, like the list of people. A press adds a chat at once, and the row says so until it is there. The check mark is the state.
- A press on a chosen chat never takes it out by itself. A page names the chat and what was not sent; the keyboard is on "Cancel". The dangerous button is called "Remove anyway" only if something is lost.
- What failed stands at its row, or above the list if the names could not be read. Chats that are here can be taken out without a connection.
- At the start of a chat, and in its search, one line says that older messages are on the other devices. Nothing else marks such a device.
- The account page says how many chats and days are stored, and holds the ways to shorten the days and to erase everything. Choosing chats and erasing are commands, listed only there. They have no keys until the user gives them some.
- Erasing is the usual way to leave such a device, so its dialog does not speak of a lost passphrase. It says what goes and what stays, signs out and erases in one step, and keeps the word to type. Without a server it says that the account goes on listing the device, and the next press erases.
- When the server ends the session, every dialog and menu closes with it, on every device.

## Identity

- What the user has to do for it stands on a page of its own before the chats, one question at a time. "Later" is always there, with what does not work until then. Afterwards one notice above the chats leads back.
- A page never takes the screen from somebody who writes because the identity changed. That is a notice in `warning`.
- Whoever wrote a recovery key down is told what it is worth when the set-up did not end: keep it, enter it, or cross it out. This stays until it was read.
- The two recovery keys are never called just "recovery key" on the same page: one is for this device, the other for the Matrix account.
- Creating a new identity over an old one is the least visible way and lists its consequences. The keyboard is on "Cancel".
- The identity of the other person is a line in the details of the chat: compared or not. A changed one is a warning there too, and is accepted before it can be compared.
- A check mark stands only on what is confirmed: an identity that was compared, a device or a backup that is in order. Everything else gets the shield without one, and what has changed the warning sign.
- A comparison shows every picture with its name. Requests from others are never accepted by Enter.
- After a comparison with an own device, the side that has the secrets asks whose the other device is, and shows its name and ID above the answers. No answer is chosen, Enter takes none, and the button that goes on works only once one is chosen. Closing it means that somebody else manages it. Each answer says what the device gets, a yes also that it can confirm others.
- The list of devices says after "Confirmed" whether a device is yours, gets only new messages from here, or was not compared here. "From here", because other devices and apps decide for themselves. The question can be asked again there, and a yes taken back, with what that cannot undo.

## Connecting a service

People want their chats, not a bridge. The main path therefore never says bridge, bot, room or token. Rules and data model: `docs/PLAN.md`, 3.

**Where.** "Connect a service" is the last row of the chat list, a command in the action registry, and the way back from every notice about a service. It opens a dialog with several pages, on a phone a sheet over almost the whole screen. The app stays visible behind it, because the new chats arrive there.

**A service** is a round mark in its own colour with a plain symbol for what it is, never its logo. Names, symbols, colours, ways to sign in and texts are data. A service without its own look gets the neutral mark.

| Page | Rule |
|---|---|
| Services | What needs the user first, then connected, then ready on the own server, last what is missing there. Every row says how one signs in, or what is still open, such as "Continues on a computer". One tap leads on |
| Confirm | What happens, why Melrakki trusts this connection, who can read along, the risk for the account. One button. A high risk stands directly below the heading and is visible without scrolling, also on a small phone with large text. The evidence is always that of the connection chosen. Its address is behind the information symbol if it is the usual one on the own server; otherwise, for example when it was typed, it is on the page |
| Which connection | Only if there are several, or on request. They are told apart by account, chats and people ("never used"), with the address small below; none is chosen in advance |
| Another server, an ordinary account | A page of its own that says who gets access. The keyboard is on "Better not" |
| Address | The last resort, never offered first |
| Sign-in | One question per page, the easiest way first, one other way one tap away. The number, name or code stays when it was refused, and the reason stands below the field; what is empty is called empty, not wrong. A complete code is sent by itself. Asking for a new code clears the field and the reason |
| Phone number | Written the way people write it. The country comes from the region of the device and can be changed; the number appears as it will be sent |
| Signing in again | Names the account and has one button. "Another number" says that it replaces this account |
| A question Melrakki does not know | Marked as one of the server, with the sentence that Melrakki never asks for its own keys there |
| Code to scan | On a light ground in both modes, with its quiet zone. It renews in place; the ring shows when. Beside it three steps with the names the service itself uses |
| Page of the service | In a frame that always shows the real domain, with the sentence that Melrakki does not read the password |
| Servers | Where a service has them: nothing is chosen in advance |
| Service | Its accounts, which one starts new chats, the connection in use, "Sign out" |

**A code on a phone.** A phone cannot scan itself. The code appears on another device with Melrakki; else three pictures explain how any second screen helps for a moment, and the code comes only when that device is ready, with the seconds left; else a reminder for the computer. Where a way without a code exists, it comes first, and it stays one tap away on these pages. A reminder shows in the list of services and can be taken back there.

**The picture** shows lanes and nothing else: those that are there run through it, the service stands beside them.

| State | Its lane |
|---|---|
| Before | Dotted and grey |
| Waiting | Dotted in the service's colour, the dots run towards the others |
| Not connected | Ends in an open ring |
| Before signing out | Still joined; it comes apart only after "Sign out" |
| Connected | Grows out of the service, bends round and joins as the outermost column (`grow`). It runs on through the list below, and each chat appears as the lane passes it |

Reduced motion shows the final state; the dots stand still.

**Never a success by mistake.** Only a proven connection shows the joined lane. Expired, refused, interrupted, silent and not understood each have a page that says what happened, that nothing was connected, and what to do next. A button says what it does: "Show a new code" shows one. For known reasons Melrakki uses its own sentence. If the service wants a pause, the page says until when and offers a reminder instead of another try. The bot's own words appear only where Melrakki has no sentence for them, as plain text and introduced with "Your server says", never as the words of the service.

**When it takes long,** the page says so after some seconds. While the account is being connected it offers to go on in the background, and Melrakki reports back.

**Leaving.** Back goes one page back, Esc does the same. Closing a running sign-in ends it, says so, and offers to start again. Going back out of one says it too. A click beside the dialog closes it only while no sign-in is running. On a phone the sheet has a handle and is pulled down by its top, which counts like the cross.

**On a low phone** (up to 700 px) only the main button stays at the lower edge. The others follow the text, so that they never cover the reason for a decision. Where the main button ends or deletes something, its harmless neighbour stays beside it.

**Signed out by the service.** Said in the chat above the message field, with "Sign in again"; the text already typed stays. The row in the chat list says it too.

**Technical** is behind the information symbol: program, bot, and what is said to the bridge. Whatever was entered shows there as "deleted". Here it also says what remains on the server and who else can read this chat.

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

- **Tabs** are at least 44 high and wide to the finger, 34 to the eye (40 on a phone), and grow with the text. The selected one is filled with the colour of its lane, the others have a trace of it. Colour never stands alone: there is the first letter or the symbol, the name, and the count of unread messages.
- Four of them fit into 360 px, also with 130 % text. Where even the symbols do not fit, the row scrolls and the selected one is in view.
- The row comes up from the field in `base` when the first lane opens. A new tab opens beside the others, one that ends closes. Every movement can be turned round on its way.
- The lanes that share a place stand behind "+3", with the sum of what is unread in them. It opens a list, in which those with something unread come first, then the latest. The one that is chosen there gets a tab.
- For the keyboard the row is one stop: arrows, Home and End go through it, Enter chooses, the menu key opens the menu. That menu leads to the first message and finishes the thread, on this device only.

Chat bubbles carry a trace of the lane color (8 % light, 10 % dark). Mail cards stay neutral.

| Event | Motion | Reduced motion |
|---|---|---|
| First opening of a chat | Lanes grow top down, nodes appear as the line passes (`grow`); text is readable at once | Final state |
| Sending | A drop runs from the tab up its lane; the node appears on arrival; the lane swings briefly within that row | Final state |
| Thread finished | Lane curves back into the main lane, its tab disappears | Final state |
| Looking at a lane (pointer rests, tab held) | Other lanes fade to 20 %, nothing moves | Same |
| Showing only one lane, hiding a lane | Its messages fade, then the rows close up around the message in the middle; back the same way | Cross-fade |
| Switching the reply tab | The fill moves to the other tab, which gets its name back; line widths swap | Final state |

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

The palette, the shortcut editor, tooltips, `KeyCap` and the menu bar of the Mac read from the action registry. No component binds keys itself, and a change holds everywhere at once.

- The shortcut editor has one line that says what was just done. Two commands never share a combination: they swap, and the line says it. Keys that write a character, that text fields need or that the system keeps are refused with a reason. "Reset all" can be undone for five seconds.
- It opens with the keyboard in its filter. It records with a press on the keys and says so: Esc ends it, Backspace alone removes the shortcut. No command runs meanwhile.
- Letters mean what is printed on the key. On a keyboard without Latin letters they mean the place of the key. AltGr writes and is never a shortcut.
- On a phone the editor appears in the account dialog once a real keyboard was used. "Commands" stands there always, because a palette without keys needs a way in.

- On a Mac, Option writes characters. A key with a letter needs Command and Option there, elsewhere Alt alone. Moving with the arrows keeps Alt on both, except between lanes.
- `Alt+Enter` finishes the thread that the field writes to. It never sends, also where there is nothing to finish.
- "Undo" means what the visible toast offers, and nothing once it is gone. Taking back a message that was not sent has its own key and needs that message in focus.
- While a dialog or a menu is open, keys do nothing on the screen behind it.

## Reacting

Mouse: toolbar next to the message, or right click. Touch: long press. Double click adds a heart. Keyboard: focus the message, press Enter. The chosen emoji flies to its place; with reduced motion it is simply there. Six symbols come first, the plus opens all others with a search, the last used ones first and a row that leads to each group. Names and search words come with the app from the Unicode Consortium (`tool/generate_emoji.py`), nothing is asked of a server, and symbols that many systems cannot draw yet are left out. The picker says that reactions are not encrypted. An own reaction has a ring; a long press or right click on any shows who reacted. Where a service has no reactions, such as email, the control does not appear.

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
- `PageStack` is the only place that knows how to go back: the swipe, the back button, `Alt+G` (`Command+Option+G` on a Mac), Esc, the mouse's back button, two fingers and the system's step all end there. A screen says which pages lie on one another and what back means, or that it is not possible now.
- What lies on a page, such as the search in a chat, goes first: a step back closes only that. The swipe still takes the whole page, because the page follows the finger.
- The edge is 24 wide, plus the safe area. Where the system keeps the edge for itself, its own step is used instead.
- Letting go counts if the movement would come to rest beyond half of the way. The page changes only once it is out of sight; until then a swipe can be taken back. Another step back, or a touch on what is uncovered below, finishes it at once, so that nothing is lost by being quick.
- Only a page that a finger set in motion can be caught anywhere on it. While a page comes in after a tap, going back starts at the edge as always.
- What moves back and looks still takes touches again, even if its spring has not come to rest.
- A page below keeps its state but takes no focus, no touch and is not read out.
- Up to a width of 560 a dialog is a sheet at the lower edge with a handle, above it stands in the middle. Pulling closes the whole sheet, and only once the content of the page below the finger is scrolled to the beginning.
- The keyboard moves with the finger on iPhone and iPad. Elsewhere it closes when the finger reaches it.
- Tapping the status bar and `Ctrl+Home` or `Cmd+Home` do the same.
