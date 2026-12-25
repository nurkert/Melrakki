# Prototype 14, second part: holding a message, and the lines of the lanes

T4 and T5 of `docs/prototypes/14`. It uses the list and the bubbles of the app (`AppTimelineView`, `AppBubble`); all messages are invented. Nothing here is imported by the app.

```sh
flutter test test/hold_test.dart                    # T4: 500 changes at rest and in a fling, prints what it measured
PICTURES=/some/folder flutter test test/lines_test.dart   # T5: writes the pictures; needs a font, see PICTURE_FONT
```

| File | Content |
|---|---|
| `lib/talk.dart` | Invented chats in five shapes, and random changes of what is shown |
| `lib/lanes.dart` | The lines in whole pixels of the screen, drawn row by row |

What has to stay true in the app is tested in `packages/app_ui/test/timeline_view_test.dart`.
