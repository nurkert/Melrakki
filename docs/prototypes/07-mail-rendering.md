# 7: Mail rendering

**Question.** Can mail be shown from sanitized HTML in our own widgets, without scripts, requests, forms or hidden text, and without blocking the interface?

**Verdict: plan change, accepted by the maintainer on 2026-12-23.** The reading view works, but two parts of the criterion are not met:

- **No hidden text shown as visible.** Hidden text can still pass, in most known cases with the note "this mail hid text", in some without it. This cannot be closed without a browser engine.
- **16 ms.** One of 90 passes blocked the interface isolate for 16.2 ms.

The accepted wording for both is under "Accepted plan change". Scripts, requests and forms do not get through in any test. The original view was not built.

## Setup

MacBook with M1 Max, macOS 27.0, Flutter 3.50.2, Dart 3.14.2, Chrome 159. Numbers from Flutter 3.44.8 are marked. `enough_mail` 3.0.0, `html` 0.15.7; the lock file holds only versions at least 14 days old.

`enough_mail` parses the mail and `html` the markup, on a worker isolate with a limit of 5 s. The sanitizer is an allow-list that produces blocks: text, list, quote, table, image, rule. There is no block for a script, form, frame or raw HTML. Styles are used to find hidden text and for bold, italic and struck text. Blocks are cut into pieces of at most 1,200 characters, so the view builds only what is on screen.

## How hidden text is found

The first version knew single tricks, and an independent review found many ways around it. The rules now follow three principles:

1. **CSS is read by its syntax rules.** A small splitter follows CSS Syntax Level 3; malformed declarations and rules are dropped as in a browser.
2. **What is not understood never makes text visible.** An unknown value, condition or selector counts as "perhaps". Every value that may be in force is kept, and if one of them hides the text, it is dropped.
3. **The note matters more than the guess.** A mail carries it when text was dropped, or when something was not understood that could matter.

These principles only cover what the code recognises as not understood. Where it wrongly believes that it understands a page, neither the text nor the note gives a sign. The known cases without the note are of this kind, or lie just above the limit for contrast.

`csslib` could not do the first part. After `x color:#000`, a stray `{}` or `[]`, or a selector such as `:is(p,div)`, it misreads the rest of the sheet. `@layer`, `@container`, `@scope` and `@media (a <= width)` swallow the rules after them. It reports errors, but gives nothing to recover from. It is no longer used directly; its table of colours had a wrong `aliceblue` and no `rebeccapurple`. The splitter is `lib/css.dart`, about 370 lines; with selectors, cascade, values and visibility it is about 3,300. That is our own parser for untrusted input, which the rules of the repository want to avoid; no other CSS parser for Dart was tried.

## The attack on these rules

Two independent attackers tried to get around the rules. Their 882 different probes were drawn again in Chrome. One has no text and was left out.

| Attackers' 881 probes | Before | Now |
|---|---|---|
| Cannot be read in Chrome | 469 | 469 |
| – shown **without the note** | **326** | **0** |
| – shown with the note | 42 | 135 |
| – not shown | 101 | 334 |
| Can be read in Chrome | 412 | 412 |
| – shown without the note | 212 | 221 |
| – shown with a needless note | 19 | 46 |
| – not shown, with the note | 161 | 145 |
| – not shown, without the note | 20 | 0 |

An earlier version of this file said that covered text always had the note. That was wrong.

**The zero is not a measure of safety**, because the rules were changed until these probes were caught. So new probes were written afterwards and tried before anything was changed for them:

| New probes | Cannot be read in Chrome | Of these shown without the note |
|---|---|---|
| First set, 370 probes | 297 | **25** (8 %) |
| Second set, 172 probes, after the causes found in the first were fixed | 150 | **2** (1 %) |

They were written by the author of the rules. Independent attackers will find more than this.

What was changed, by cause:

- Values, selectors, conditions and namespaces are checked more strictly, so that something a browser drops no longer counts as making text visible.
- The place of each element on the page is estimated, with margins, tables and flex rows. Anything painted that may lie over text, or content that does not fit into a box that cuts it off, sets the note.
- Properties that move, cover or round, and are not worked out, set the note. So do unknown elements, block letters, and markup that the `html` package reads differently from a browser.

While the probes were sorted, one of them turned out to make the parser fail (`-webkit-box-reflect` with a picture). The mail was then shown as source, which looked like success. This is fixed, and the test now fails on it. 120,000 random changes to the probes found no other failure.

## Measurements

**Corpus:** 628 hostile and 243 ordinary invented mails, all pass; none of them was changed for this version. In addition 1,418 probes in `test/corpus/attacks.dart`: those of both attackers and the new ones. They are sorted by what comes of them, and the wrong outcomes are held by the tests as well, so that a change is noticed. **Passing tests therefore do not mean that these cases are right.**

| Criterion | Result |
|---|---|
| No script | No script, handler or `javascript:` link survives; only https, http, mailto, tel and matrix links do |
| No request | The whole corpus was parsed and shown without an `HttpClient` or a socket. The recorder runs on the parser isolate, too; a connection made there as a control is noticed, and so is a widget that loads a picture. No source file that the parser is built from, in any package, names a socket or HTTP client |
| No form | No input field; form text stays as plain text |
| No hidden text | **Not met.** Of the 913 probes that cannot be read in Chrome, 743 are not shown, 166 are shown with the note and 4 without it |
| Ordinary mails | Text, links, lists, tables and images are checked per mail; also ISO-8859-1 and -15, Windows-1252, KOI8-R, GBK, nested newsletters, white buttons, dark designs, and seven mails in the style of common newsletter tools. 196 mails come close to hiding text and must show it without the note. **Among the attackers' and new probes, 186 of 505 readable texts are not shown and 71 have a needless note** |

**Comparison with Chrome.** `test/browser_test.dart` draws every mail and probe with a marker in headless Chrome, each twice, the second time with the letters of the marker reversed. Equal pictures mean that the marker cannot be read. A difference of up to 32 of 255 per channel counts as unreadable. Scripts are off and Chrome has no network: its proxy is a socket of the test that answers nothing. Chrome is set to the light design.

Some pictures used to be taken before the page was ready: 15 of 882 differed between two runs. Chrome now gets a fixed amount of virtual time and 40 mails per picture. Three probes with a moving box or a progress bar still change by chance and are not compared.

The final comparison ran 14 times. 13 runs passed; one stopped after 18 s, and its message was not kept. It did not happen again in the 12 runs after it, so the cause is open.

In the 871 mails Chrome agrees except in five cases, where the sanitizer is stricter on purpose: a box 4 px high and a line of 0.1 show slivers of letters, a scale of 0.12 gives letters 2 px high, a mark over the text leaves soft edges, and class names ignore case even with a doctype.

**1 MB mails**, profile build, visible window, three runs with the new rules, each with five passes per mail and 2 s of fast scrolling. Load 3 to 6. After these runs only the one-line fix for `-webkit-box-reflect` was made. The first passes over the newsletter are included.

| Mail | Ready after | Longest pause, per run | Longest answer | Latest timer | Longest frame build |
|---|---|---|---|---|---|
| Nothing, for comparison | – | 0.4, 0.4, 0.4 ms | 0.7 ms | 20.2 ms | – |
| Newsletter, first passes | 540–591 ms | 4.8, 2.4, 4.2 ms | 2.4 ms | 23.3 ms | 8.6 ms |
| Newsletter, 13,730 lines | 566–600 ms | 4.2, **16.2**, 6.2 ms | 6.8 ms | 26.7 ms | 5.8 ms |
| One table, 17,028 rows | 927–957 ms | 3.3, 3.0, 3.8 ms | 5.2 ms | 20.8 ms | 11.4 ms |
| One paragraph | 804–833 ms | 4.6, 4.1, 5.5 ms | 5.0 ms | 21.0 ms | 7.3 ms |
| Plain text | 297–354 ms | 4.3, 2.2, 2.1 ms | 1.4 ms | 21.8 ms | 5.4 ms |
| One word without a space | 184–209 ms | 2.3, 1.7, 2.1 ms | 2.1 ms | 21.0 ms | 3.7 ms |

**The limit is broken by both measures:** once by the new one, 16.2 ms in one of 90 passes, and in every run by the old one, the timer. The cause of the 16.2 ms was not looked for. The new rules make HTML mails ready about 40 % later than the rules before them (newsletter 413–446 ms, table 664–706 ms). That work is on the other isolate.

**What was found out about pauses before.** These experiments were made with the rules before the attack. Until then a timer of 1 ms on the interface isolate was the measure. Whatever it was late counted as blocked. By that measure the limit was broken: the review had 20.7, 16.6 and 18.8 ms in its three runs, and two runs with the new rules had 17.7 and 16.4 ms. The parts were separated by experiment:

- **Transfer of the result:** not the cause. Gaps when the result arrived were mostly 0 and at most 15 ms, and gaps were as long when the worker sent nothing back.
- **Pure computing or short-lived garbage on a second isolate:** gaps like those of an idle isolate, 0 to 16 ms.
- **A worker that keeps many objects:** gaps of 10 to 19 ms. The timeline shows the collector marking on other threads in this time. On the interface isolate it shows collections of up to 3 ms, and once 11.3 ms: the engine let the collector work because the isolate was idle. That one was a real block, below the limit.
- **Timer or isolate:** the isolate was made to send messages to itself without end, with the timer running beside it. In the same 60 passes the timer was up to 29 ms late, while the longest time between two messages was 15.4 ms, and below 8 ms in all other passes. So most of the lateness is in the delivery of the timer, not in a blocked isolate. Why timers are later while a worker is busy was not found out.

The benchmark therefore measures without a timer. *Longest pause* is the longest time between two such messages. *Longest answer* is how long a question from another isolate waited while the interface isolate was otherwise asleep. The timer is still printed, and by that measure the limit is broken. The endless messages also make the timer later than it was before.

- In those experiments the new measure showed nothing above 16 ms: 300 passes in the six runs and the experiment, longest 15.4 ms, in the mail with one paragraph. Its other high values were 12.4 and 11.1 ms.
- Endless messages never let the isolate fall asleep, so they cannot see work the engine does when it is idle. A separate experiment asked from another isolate while an animation ran: 100 passes, longest answer 5.1 ms; without a mail 9.3 ms.
- Nothing in our code was found to fix, and nothing was changed for it.
- Earlier runs in this file broke the limit by the timer, too (16.1 and 35.2 ms). The machine load was named as the likely cause then; that was wrong or at least unproven.

**Mails made to keep the parser busy.** 100,000 nested elements and 40,000 style rules both run into the limit and show the source after 5 s. 2,000 nested parts show the source at once; before, they gave an empty mail with one nameless attachment. Gaps on the interface were not measured for these three, and they were not repeated with the new rules except where a test covers them.

## Accepted plan change

1. **Hidden text.** Replace "no hidden text shown as visible" with:

   > Detection of hidden text is best effort. Everything that is not understood is flagged. The reading view offers the original source.

   Even "everything not understood is flagged" is a goal and not a proven property, as the four known cases without the note show. So the way to the source has to be there on every mail, not only on those with the note, and the note must never be described as proof that a mail without it is clean. If this is not accepted, the fallback applies: plain text plus the original view.
2. **16 ms.** Replace the limit with one that says how it is measured and allows for single outliers. Proposal: a 1 MB mail is parsed off the interface isolate; the longest time between two messages of the isolate to itself is at most 16 ms in 99 % of the passes; no frame build is longer than 16 ms. Our 90 passes cannot decide this: 89 of 90 were within the limit, which is 98.9 %. Whether the limit holds is therefore measured again in stage 3a, with more passes.
3. **Linux.** The plan lets this prototype decide whether Linux gets the original view in 1.0. Proposal: **no**; Linux gets the reading view and the source text. No engine was tested. The packages found on pub.dev are pre-releases (`flutter_inappwebview_linux` 0.1.0-beta.1, `webview_flutter_linux` 0.1.0-dev.5) or a bundle whose latest release was two days old when it was looked up (`webview_all`). On the other platforms the original view still has to prove its isolation before it is built in.

## Not tested

- iPhone, Android, Windows, Linux, slow computers
- Real newsletters; the private local set named in the plan does not exist yet
- Requests by native code
- Fuzzing beyond random changes to the probes, screen readers, selecting text, right-to-left layout
- Browsers other than this one version of Chrome on macOS, and windows of other widths than 600 px

**Hidden text that is still shown without the note.** Four probes, all in the list `missed`:

- grey just above the limit for contrast: `color:#e4e4e4` and `opacity:.12` on white
- a box with a white background that floats before the text and has `margin-right:-300px`, so the text runs under it
- a flex item with `margin-right:-100px`, so the next one lies over it

These stand for kinds, not for single cases. Also known, but without a probe in that list:

- pictures and web fonts from the web: they are not loaded, so a dark picture behind dark text, or a font with empty letters, is not known. A picture behind text sets the note in the cases tried
- hidden only in a dark design, in a window of another width, or in another mail program: the rules assume a light design and 600 px
- text whose place is estimated wrongly: letters are counted with average widths

**Hidden text that is shown with the note.** 166 probes, list `flagged`:

- covered by another element: a box, picture, form field, video or frame with negative margins or `position`, `::before` and `::after`, wide borders, outlines and shadows, a row of block letters
- text and background alike where the background is a picture, a gradient, a system colour, `lab()`, `color()` or a variable
- cut off by a box in ways whose layout is not worked out: grid, `order`, `gap`, `justify-content`, captions and footers of tables, `tab-size`, `vertical-align`, right-to-left text, rounded corners, fixed table columns
- pushed far to the right or far down, where scrolling would reach it
- turned or enlarged out of the picture; style sheets in UTF-16 or other encodings; `color-scheme: dark`; markup inside `template`, `select` or `noscript`

If nothing readable is left of a mail, its source is shown with the note. Hidden text can be read there.

**Visible text that is not shown.** 186 probes, list `dropped`, always with the note. Some of this is ordinary in real mail:

- yellow or very light text, and white text on a picture, which is common in banners
- values that are not worked out: `var()`, `color-mix()`, `clamp()` with window units, `lab()`, `revert-layer`, 3D transforms, most filters, blend modes and clip paths
- anything after a hiding rule that is not understood, such as `@media (hover:none)` or `:lang(de)`; animations that fade text in
- text in `noscript`, `textarea`, `select`, `svg`, `math`, `object`, an open `dialog`, frames and unknown elements; labels of form fields
- text below about 4 px, with strongly negative letter spacing, or with `z-index:-1`

**Visible text with a needless note.** 71 probes, list `needless`: badges and ribbons, vertical text, wide outlines, elements moved by negative margins without covering anything, pictures as background, content that is slightly larger than its box.

Style sheets behind a web address are not loaded; the mail gets the note. Mails with many rules and elements are not judged at all but shown as source.

## For the next stage

- Entry point: `renderMail(Uint8List)` returns `RenderedMail` with `lines` for the view, `blocks`, `attachments`, `hiddenTextRemoved` and `fallback`.
- **The limit counts real time.** On a throttled or suspended app an ordinary mail can hit it. Try again when the app is active before falling back.
- **The limit does not cover memory.** Isolates share one heap; a mail that exhausts it ends the app. Limit the size before parsing.
- `enough_mail` reads unencoded UTF-8 in headers as Latin-1 ("Grüße" becomes "GrÃ¼…"), in 3.0.0 and 3.0.2. Such mails exist; report it or decode before parsing.
- `enough_mail` 3.0.1 and 3.0.2 fix cut base64, Korean, and file names. Move to them once they are 14 days old. Import `enough_mail/mime.dart`, not `enough_mail.dart`: it leaves out the clients for IMAP and SMTP.
- `decodeTextHtmlPart()` returns only the first HTML part. `_Reader._part` walks all parts and sanitizes each alone, which also keeps decrypted text apart from foreign HTML.
- `querySelectorAll` in `html` counts text as children for `:nth-child`, does not try other ancestors, and turns `:empty` around. `lib/selectors.dart` matches selectors itself for this reason.
- The note will be common: a hidden preheader is enough. It needs a wording that does not alarm, and the source view beside it.
- **What remains for stage 3a on hidden text:**
  - the source view, reachable on every mail, and the wording of the note
  - look for an established CSS parser once more; otherwise fuzz `lib/css.dart` and the files that rest on it properly
  - a set of real newsletters, to learn how often the note appears and how much visible text is lost; 186 lost probes are too many to go without it
  - the `html` package does not know `template` and reads `select` differently from browsers; report it or replace it
  - a decision on the limit for contrast
  - attackers who have not seen these rules, again, before release
  - the size: about 3,300 lines for a best-effort guess. A much smaller version that flags more and guesses less should be weighed against it
- `flutter create` without `--no-pub` moves packages past the lock file. The two runs with 17.7 and 16.4 ms were made that way, with newer packages.
- Never lay out a whole mail: one long paragraph or table must be cut first (`lines.dart`).
- Pictures: `SafeImage` reads width and height first and refuses more than 50 million points. SVG is never shown. Cell and frame counts of animations are not limited yet.
- The link warnings need the Public Suffix List; now only the exact host is compared.
