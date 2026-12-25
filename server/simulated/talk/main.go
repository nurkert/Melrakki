// SPDX-License-Identifier: AGPL-3.0-or-later

// Talks to a bridge bot after a script from standard input and prints every
// event of the chat as one line of JSON. See server/dialogues/README.md.
package main

import (
	"bufio"
	"context"
	"encoding/json"
	"flag"
	"fmt"
	"os"
	"slices"
	"strings"
	"sync"
	"time"

	_ "github.com/mattn/go-sqlite3"
	"maunium.net/go/mautrix"
	"maunium.net/go/mautrix/crypto/cryptohelper"
	"maunium.net/go/mautrix/event"
	"maunium.net/go/mautrix/id"
)

const (
	quiet   = 900 * time.Millisecond
	longest = 30 * time.Second
)

var (
	server    = flag.String("server", "http://synapse:8008", "")
	user      = flag.String("user", "", "")
	password  = flag.String("password", "", "")
	bot       = flag.String("bot", "", "")
	encrypted = flag.Bool("encrypted", false, "use encryption")
	trusted   = flag.Bool("trusted", false, "sign this device")
)

func must(err error) {
	if err != nil {
		fmt.Fprintln(os.Stderr, "error:", err)
		os.Exit(1)
	}
}

type talk struct {
	sync.Mutex
	client *mautrix.Client
	room   id.RoomID
	last   time.Time
	heard  []string
}

func print(line map[string]any) {
	encoded, err := json.Marshal(line)
	must(err)
	fmt.Println(string(encoded))
}

func (t *talk) onEvent(_ context.Context, evt *event.Event) {
	t.Lock()
	defer t.Unlock()
	if evt.RoomID != t.room || evt.StateKey != nil || evt.Type.Class == event.EphemeralEventType {
		return
	}
	isBot := evt.Sender == id.UserID(*bot)
	if !isBot && evt.Sender != t.client.UserID {
		return
	}
	switch evt.Type {
	case event.EventMessage, event.EventRedaction:
	case event.EventEncrypted:
		// Comes again once it is opened. OnDecryptError tells of the others.
		return
	default:
		return
	}
	print(map[string]any{
		"isBot": isBot, "id": evt.ID, "type": evt.Type.Type, "content": evt.Content.Raw, "redacts": evt.Redacts,
	})
	if isBot {
		t.last = time.Now()
		raw, _ := json.Marshal(evt.Content.Raw)
		t.heard = append(t.heard, string(raw))
	}
}

// Waits until the bot has said text (anything, if empty) and is quiet again. A
// text is found once: waiting for it again waits for the next one.
func (t *talk) listen(text string) {
	begin := time.Now()
	for {
		time.Sleep(50 * time.Millisecond)
		t.Lock()
		at := slices.IndexFunc(t.heard, func(heard string) bool { return strings.Contains(heard, text) })
		isDone := at >= 0 && time.Since(t.last) > quiet
		if isDone && text != "" {
			t.heard = t.heard[at+1:]
		}
		t.Unlock()
		if isDone {
			return
		}
		if time.Since(begin) > longest {
			must(fmt.Errorf("the bot did not say %q", text))
		}
	}
}

func (t *talk) forget() {
	t.Lock()
	defer t.Unlock()
	t.heard = nil
}

func (t *talk) enter(room id.RoomID) {
	t.Lock()
	defer t.Unlock()
	t.room = room
	t.heard = nil
}

func (t *talk) create(ctx context.Context, request *mautrix.ReqCreateRoom, isPlain bool) id.RoomID {
	if *encrypted && !isPlain {
		request.InitialState = []*event.Event{{Type: event.StateEncryption, Content: event.Content{
			Parsed: &event.EncryptionEventContent{Algorithm: id.AlgorithmMegolmV1},
		}}}
	}
	created, err := t.client.CreateRoom(ctx, request)
	must(err)
	return created.RoomID
}

func (t *talk) run(ctx context.Context, line string) {
	command, rest, _ := strings.Cut(line, " ")
	if command == "" || command == "#" {
		return
	}
	t.Lock()
	print(map[string]any{"line": line})
	t.Unlock()
	switch command {
	case "sleep":
		time.Sleep(5 * time.Second)
	case "invite", "invite-powerless", "invite-plain":
		preset := "trusted_private_chat"
		if command == "invite-powerless" {
			preset = "private_chat"
		}
		t.enter(t.create(ctx, &mautrix.ReqCreateRoom{Preset: preset, IsDirect: true, Invite: []id.UserID{id.UserID(*bot)}}, command == "invite-plain"))
		// The greeting may have come before we knew the room.
		time.Sleep(3 * quiet)
	case "group":
		// group <name without spaces> <people of the service …>
		fields := strings.Fields(rest)
		invited := []id.UserID{id.UserID(*bot)}
		for _, person := range fields[1:] {
			invited = append(invited, id.UserID("@example_"+person+":"+t.client.UserID.Homeserver()))
		}
		t.enter(t.create(ctx, &mautrix.ReqCreateRoom{Preset: "trusted_private_chat", Name: fields[0], Invite: invited}, false))
		time.Sleep(3 * quiet)
	case ">":
		t.forget()
		_, err := t.client.SendMessageEvent(ctx, t.room, event.EventMessage, &event.MessageEventContent{MsgType: event.MsgText, Body: rest})
		must(err)
		t.listen("")
	case ">>":
		_, err := t.client.SendMessageEvent(ctx, t.room, event.EventMessage, &event.MessageEventContent{MsgType: event.MsgText, Body: rest})
		must(err)
	case "~":
		t.listen(rest)
	case "!plain":
		t.forget()
		url := t.client.BuildClientURL("v3", "rooms", t.room, "send", "m.room.message", fmt.Sprint(time.Now().UnixNano()))
		_, err := t.client.MakeRequest(ctx, "PUT", url, map[string]any{"msgtype": "m.text", "body": rest}, nil)
		must(err)
		t.listen("")
	default:
		must(fmt.Errorf("unknown line %q", line))
	}
}

func main() {
	flag.Parse()
	ctx := context.Background()
	client, err := mautrix.NewClient(*server, "", "")
	must(err)
	_, err = client.Login(ctx, &mautrix.ReqLogin{
		Type: mautrix.AuthTypePassword, Password: *password, StoreCredentials: true,
		Identifier: mautrix.UserIdentifier{Type: mautrix.IdentifierTypeUser, User: *user},
	})
	must(err)
	t := &talk{client: client}
	client.Syncer.(*mautrix.DefaultSyncer).OnEvent(t.onEvent)
	if *encrypted {
		helper, err := cryptohelper.NewCryptoHelper(client, []byte("invented"), "/tmp/talk.db")
		must(err)
		helper.DecryptErrorCallback = func(evt *event.Event, _ error) {
			print(map[string]any{"isBot": evt.Sender == id.UserID(*bot), "id": evt.ID, "type": "unreadable"})
		}
		must(helper.Init(ctx))
		client.Crypto = helper
		if *trusted {
			_, _, err = helper.Machine().GenerateAndUploadCrossSigningKeysWithPassword(ctx, *password, "")
			must(err)
			must(helper.Machine().SignOwnDevice(ctx, helper.Machine().OwnIdentity()))
			must(helper.Machine().SignOwnMasterKey(ctx))
		}
	}
	go func() {
		for {
			if err := client.SyncWithContext(ctx); err != nil {
				fmt.Fprintln(os.Stderr, "sync:", err)
				time.Sleep(time.Second)
			}
		}
	}()
	lines := bufio.NewScanner(os.Stdin)
	for lines.Scan() {
		t.run(ctx, lines.Text())
	}
	must(lines.Err())
}
