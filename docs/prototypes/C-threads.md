# Check C: threads

**Question.** What does the Matrix SDK do with threads, and which of the four bridges deliver `m.thread`?

**Verdict: go.** The SDK gives lanes what they need: type, root and order. It has no thread object, no thread list and no unread count per thread. Among the bridges, threads are the exception: WhatsApp delivers them only for comments, Meta when the message carries thread fields, Signal and Telegram never. WhatsApp and Meta announce the thread capability in one kind of group each.

## Setup

- `matrix` 20.0.0, Synapse 1.167.0 in Docker, Apple M1 Max, macOS 27.0; test `prototypes/trust/test/threads_test.dart`, passed in two full runs on Dart 3.12.2 (Flutter 3.44.8) and two on Dart 3.14.2 (Flutter 3.50.2)
- Bridges read at release `v0.2611.0` (2026-11-16), framework `mautrix/go` `v0.33.0`, which all four pin. The newer `v0.2612.0` was only seven days old. **No bridge was run; this part is source reading.**

| Repository | Commit |
|---|---|
| `mautrix/whatsapp` | `64e67416` |
| `mautrix/signal` | `77aef41f` |
| `mautrix/telegram` | `8d85e547` |
| `mautrix/meta` | `16f0987c` |
| `mautrix/go` | `548c01e5` |

## Matrix SDK

Tested with two clients in an encrypted room; paths in `matrix-20.0.0/lib/src`.

| Topic | Behaviour |
|---|---|
| Send | `room.sendTextEvent(…, threadRootEventId:, threadLastEventId:, inReplyTo:)`; also for files and events (`room.dart:1362`) |
| Recognize | `event.relationshipType == 'm.thread'`, root in `event.relationshipEventId` (`event.dart:1321`) |
| Real reply or fallback | `event.inReplyToEventId(includingFallback: false)` (`event.dart:1335`) |
| Plain reply | `relationshipType` is null, so it opens no lane, as planned |
| Timeline | Flat: thread messages stand between the others. Loaded ones are also grouped in `root.aggregatedEvents(timeline, 'm.thread')` |
| Encryption | The relation is outside the ciphertext, so the server can group, and sees who answers in which thread |
| List of threads | Raw call `client.getThreadRoots(roomId)`; count, latest event and own participation are in `unsigned['m.relations']['m.thread']` |
| Whole thread | Raw call `client.getRelatingEventsWithRelType(roomId, rootId, 'm.thread')`, newest first, still encrypted; decrypt each with `Event.fromMatrixEvent` and `encryption.decryptRoomEvent` |
| Receipts | Received per thread in `room.receiptState.byThread`. Sending only through `client.postReceipt(…, threadId:)`; `room.setReadMarker` has no thread |
| Unread per thread | **Missing.** The filter flag exists, but `JoinedRoomUpdate` has no field for `unread_thread_notifications` and drops it |
| Preview | `room.lastEvent` includes thread messages |

## Bridges

The framework writes `m.thread` whenever a bridge sets `ThreadRoot` (`mautrix/go` `bridgev2/portal.go:2986`, `:3013`).

| Bridge | Delivers `m.thread`? | Source |
|---|---|---|
| WhatsApp | **Only for comments**, which belong to community announcement groups. Normal chats and groups: replies only | Sets the root from the comment's target: `pkg/msgconv/from-whatsapp.go:311-321`. Capability only for these groups: `pkg/connector/capabilities.go:216-224`. Sending: `pkg/msgconv/from-matrix.go:175-197` |
| Signal | **No** | `pkg/msgconv/from-signal.go:97` `ThreadRoot: nil`; `pkg/connector/capabilities.go:171` `Thread: event.CapLevelUnsupported` |
| Telegram | **No.** Each forum topic becomes its own Matrix room; replies stay replies | No `ThreadRoot` in the repository. Topic ID in the room key: `pkg/connector/handletelegram.go:336-366`, `pkg/connector/ids.go:26`. Replies: `pkg/connector/tomatrix.go:274-284` |
| Meta | **Capability only in community chats; incoming threads follow the message fields.** The root is set from `ThreadID` and `IsSubthreadStart`, whatever the room type. Instagram: replies only | Sets the root: `pkg/msgconv/from-meta.go:250-259`. Capability only for `COMMUNITY_GROUP`: `pkg/connector/capabilities.go:178-180`, `:219-222`. Sending: `pkg/msgconv/from-matrix.go:64-88`. Instagram sets only replies: `pkg/msgconv/igconv/from-instagram.go:77` |

**Sending a thread message into a chat without threads** does not fail: the bridge uses the reply reference, even the automatic one (`bridgev2/portal.go:1341-1342`). On the other side it appears as a reply to the last thread message.

## Not tested

- Real thread messages through any bridge; check one WhatsApp or Meta thread once a bridge runs with a test account
- History import with threads; a WhatsApp code comment notes that the thread root is missing on one path (`pkg/connector/events.go:427`)
- Threads between the SDK and Element
- Unread counts per thread from a live server; only the SDK's parsing was tested, with hand-written JSON
- Lanes built from this data (prototype 9)

## What the next stage must know

- Always pass `threadLastEventId`, for the first answer the root itself. Otherwise the SDK sends no fallback reference, and clients and bridges without threads lose the connection.
- Accept `m.thread` in any room and draw a lane for it. Use the room's reported capability `thread` only to decide whether to offer "answer in thread": above 0 yes, otherwise a plain reply.
- With `inReplyTo` the SDK puts a quote of the original in front of the body. Strip it for display and search with the SDK's `hideReply`.
- For an edit inside a thread, look up the original: the edit's own relation is `m.replace`, not `m.thread`.
- A root may be older than the loaded timeline. Fetch it by ID before drawing the fork.
- Unread counts per lane must be counted locally from `receiptState.byThread`, or the SDK needs a small addition for the missing field.
- The planned bridge table can say: answering in threads works in WhatsApp announcement groups and Facebook community chats only, and incoming Meta threads may appear elsewhere; Telegram topics are rooms, so their lanes come from grouping rooms, not from `m.thread`.
