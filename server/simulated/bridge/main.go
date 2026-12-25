// SPDX-License-Identifier: AGPL-3.0-or-later

// A bridge to an invented service. The framework is the real one, unchanged, so
// its bot talks like those of WhatsApp or Signal; only the service behind it is
// made up. Nothing here reaches the network.
package main

import (
	"context"
	"encoding/json"
	"errors"
	"fmt"
	"os"
	"reflect"
	"slices"
	"strings"
	"sync/atomic"
	"time"

	"go.mau.fi/util/configupgrade"
	"maunium.net/go/mautrix/bridgev2"
	"maunium.net/go/mautrix/bridgev2/commands"
	"maunium.net/go/mautrix/bridgev2/database"
	"maunium.net/go/mautrix/bridgev2/matrix/mxmain"
	"maunium.net/go/mautrix/bridgev2/networkid"
	"maunium.net/go/mautrix/bridgev2/status"
	"maunium.net/go/mautrix/event"
	"maunium.net/go/mautrix/id"
)

// How long the service takes until something happens on "the other device".
const pause = 1500 * time.Millisecond

// What signs in. Everything else is refused.
const (
	rightCode     = "12345"
	rightPassword = "right horse"
	rightCookie   = "invented-right"
)

type connector struct{ br *bridgev2.Bridge }

func (c *connector) Init(br *bridgev2.Bridge) {
	c.br = br
	br.Commands.(*commands.Processor).AddHandlers(
		&commands.FullHandler{Name: "all-commands", Func: c.listCommands},
		&commands.FullHandler{Name: "restart", Func: func(*commands.Event) { os.Exit(0) }},
		&commands.FullHandler{Name: "forget", Func: func(ce *commands.Event) {
			// An account belongs to one person only, until this frees it.
			user, err := br.GetExistingUserByMXID(ce.Ctx, id.UserID(ce.RawArgs))
			if err == nil && user != nil {
				for _, login := range user.GetUserLogins() {
					login.Logout(ce.Ctx)
				}
			}
			ce.Reply("Forgotten")
		}},
	)
}
func (c *connector) Start(context.Context) error        { return nil }
func (c *connector) GetDBMetaTypes() database.MetaTypes { return database.MetaTypes{} }
func (c *connector) GetConfig() (string, any, configupgrade.Upgrader) {
	return "{}\n", &struct{}{}, configupgrade.NoopUpgrader
}
func (c *connector) GetBridgeInfoVersion() (int, int) { return 1, 1 }
func (c *connector) GetName() bridgev2.BridgeName {
	return bridgev2.BridgeName{
		DisplayName: "Example", NetworkURL: "https://example.com", NetworkID: "example",
		BeeperBridgeType: "example.invalid/simulated", DefaultCommandPrefix: "!ex",
	}
}
func (c *connector) GetCapabilities() *bridgev2.NetworkGeneralCapabilities {
	return &bridgev2.NetworkGeneralCapabilities{Provisioning: bridgev2.ProvisioningCapabilities{
		GroupCreation: map[string]bridgev2.GroupTypeCapabilities{"group": {
			TypeDescription: "a group",
			Name:            bridgev2.GroupFieldCapability{Allowed: true, Required: true, MaxLength: 30},
			Participants:    bridgev2.GroupFieldCapability{Allowed: true, Required: true, MinLength: 2},
		}},
	}}
}
func (c *connector) LoadUserLogin(_ context.Context, ul *bridgev2.UserLogin) error {
	a := &account{ul: ul}
	a.isIn.Store(true)
	ul.Client = a
	return nil
}

// All words that the framework takes as a command, with their aliases, which
// the help does not name.
func (c *connector) listCommands(ce *commands.Event) {
	var names []string
	processor := reflect.ValueOf(c.br.Commands).Elem()
	for _, field := range []string{"handlers", "aliases"} {
		for _, key := range processor.FieldByName(field).MapKeys() {
			names = append(names, key.String())
		}
	}
	names = slices.DeleteFunc(names, func(name string) bool {
		return name == "all-commands" || name == "restart" || name == "forget"
	})
	slices.Sort(names)
	ce.Reply("All commands: %s", strings.Join(names, " "))
}

var flows = []string{"qr", "qr-timeout", "code", "phone", "cookies", "select", "approve", "passkey", "late", "fail"}

func (c *connector) GetLoginFlows() (out []bridgev2.LoginFlow) {
	for _, flow := range flows {
		out = append(out, bridgev2.LoginFlow{ID: flow, Name: flow, Description: "Example flow " + flow})
	}
	return
}
func (c *connector) CreateLogin(_ context.Context, user *bridgev2.User, flow string) (bridgev2.LoginProcess, error) {
	return &login{user: user, flow: flow}, nil
}

type login struct {
	user  *bridgev2.User
	flow  string
	codes int
	phone string
}

func ask(id, instructions string, fields ...bridgev2.LoginInputDataField) *bridgev2.LoginStep {
	return &bridgev2.LoginStep{
		Type: bridgev2.LoginStepTypeUserInput, StepID: id, Instructions: instructions,
		UserInputParams: &bridgev2.LoginUserInputParams{Fields: fields},
	}
}
func show(id, instructions string, kind bridgev2.LoginDisplayType, data string) *bridgev2.LoginStep {
	return &bridgev2.LoginStep{
		Type: bridgev2.LoginStepTypeDisplayAndWait, StepID: id, Instructions: instructions,
		DisplayAndWaitParams: &bridgev2.LoginDisplayAndWaitParams{Type: kind, Data: data},
	}
}
func askPassword(instructions string) *bridgev2.LoginStep {
	return ask("password", instructions, bridgev2.LoginInputDataField{
		Type: bridgev2.LoginInputFieldTypePassword, ID: "password", Name: "Password",
	})
}
func askCode(instructions, description string) *bridgev2.LoginStep {
	return ask("code", instructions, bridgev2.LoginInputDataField{
		Type: bridgev2.LoginInputFieldType2FACode, ID: "code", Name: "Code", Description: description,
	})
}

func (l *login) nextQR() *bridgev2.LoginStep {
	l.codes++
	return show("qr", "Scan the QR code with the Example app", bridgev2.LoginDisplayTypeQR,
		fmt.Sprintf("https://example.com/link#invented-%d", l.codes))
}

func (l *login) Cancel() {}

func (l *login) Start(context.Context) (*bridgev2.LoginStep, error) {
	switch l.flow {
	case "qr", "qr-timeout":
		return l.nextQR(), nil
	case "late":
		// Some bridges stay silent until the service answers, and cannot be
		// cancelled before that.
		time.Sleep(3 * pause)
		return l.nextQR(), nil
	case "phone", "code":
		return ask("phone", "", bridgev2.LoginInputDataField{
			Type: bridgev2.LoginInputFieldTypePhoneNumber, ID: "phone",
			Name: "Phone number", Description: "Include the country code with +",
		}), nil
	case "cookies":
		cookie := func(name string) bridgev2.LoginCookieField {
			return bridgev2.LoginCookieField{ID: name, Required: true, Sources: []bridgev2.LoginCookieFieldSource{
				{Type: bridgev2.LoginCookieTypeCookie, Name: name, CookieDomain: "example.com"},
			}}
		}
		return &bridgev2.LoginStep{
			Type: bridgev2.LoginStepTypeCookies, StepID: "cookies",
			Instructions: "Enter a JSON object with your cookies, or a cURL command copied from browser devtools.",
			CookiesParams: &bridgev2.LoginCookiesParams{
				URL: "https://example.com/login", Fields: []bridgev2.LoginCookieField{cookie("sessionid"), cookie("csrftoken")},
			},
		}, nil
	case "select":
		return ask("way", "Choose how to continue.",
			bridgev2.LoginInputDataField{
				Type: bridgev2.LoginInputFieldTypeSelect, ID: "way", Name: "Verification method",
				Pattern: "^(sms|app)$", Options: []string{"sms", "app"},
			},
			bridgev2.LoginInputDataField{
				Type: bridgev2.LoginInputFieldTypeUsername, ID: "nickname", Name: "Nickname", Optional: true,
			}), nil
	case "approve":
		return show("approve", "Approve the sign-in in the Example app", bridgev2.LoginDisplayTypeNothing, ""), nil
	case "passkey":
		return &bridgev2.LoginStep{
			Type: bridgev2.LoginStepTypeWebAuthn, StepID: "passkey",
			WebAuthnParams: &bridgev2.LoginWebAuthnParams{
				URL: "https://example.com", PublicKey: json.RawMessage(`{"challenge":"aW52ZW50ZWQ","rpId":"example.com"}`),
			},
		}, nil
	}
	return nil, errors.New("failed to connect to Example: connection refused")
}

func (l *login) SubmitUserInput(ctx context.Context, input map[string]string) (*bridgev2.LoginStep, error) {
	if phone := input["phone"]; phone != "" {
		l.phone = phone
		if l.flow == "code" {
			return show("pairing", "Input the pairing code in the Example app", bridgev2.LoginDisplayTypeCode, "ABCD-EFGH"), nil
		}
		return askCode("Enter the login code Example sent you", "The code was sent to your phone via SMS"), nil
	}
	if code := input["code"]; code != "" {
		if code != rightCode {
			return askCode("Incorrect code", ""), nil
		}
		return askPassword("You have two-factor authentication enabled."), nil
	}
	if password := input["password"]; password != "" {
		if password != rightPassword {
			return askPassword("Incorrect password, please try again."), nil
		}
		return l.done(ctx)
	}
	switch input["way"] {
	case "sms":
		return askCode("Enter the login code Example sent you", ""), nil
	case "app":
		return show("emoji", "Compare the emoji", bridgev2.LoginDisplayTypeEmoji, "🐢"), nil
	}
	return nil, errors.New("nothing entered")
}

func (l *login) SubmitCookies(ctx context.Context, cookies map[string]string) (*bridgev2.LoginStep, error) {
	if cookies["sessionid"] != rightCookie {
		return nil, errors.New("Checkpoint required, please check the official website or app and then try again")
	}
	l.phone = "+15550104"
	return l.done(ctx)
}

func (l *login) SubmitWebAuthnResponse(ctx context.Context, _ json.RawMessage) (*bridgev2.LoginStep, error) {
	return l.done(ctx)
}

func (l *login) Wait(ctx context.Context) (*bridgev2.LoginStep, error) {
	select {
	case <-ctx.Done():
		return nil, ctx.Err()
	case <-time.After(pause):
	}
	switch {
	case l.flow == "qr" && l.codes < 3, l.flow == "qr-timeout" && l.codes < 2:
		return l.nextQR(), nil
	case l.flow == "qr":
		return askPassword("You have two-factor authentication enabled."), nil
	case l.flow == "qr-timeout", l.flow == "late":
		return nil, errors.New("Login process timed out")
	}
	return l.done(ctx)
}

func (l *login) done(ctx context.Context) (*bridgev2.LoginStep, error) {
	if l.phone == "" {
		l.phone = "+15550100"
	}
	ul, err := l.user.NewLogin(ctx, &database.UserLogin{
		ID: networkid.UserLoginID(strings.TrimPrefix(l.phone, "+")), RemoteName: l.phone,
		RemoteProfile: status.RemoteProfile{Phone: l.phone, Name: "Anna Example"},
	}, nil)
	if err != nil {
		return nil, err
	}
	ul.Client.Connect(ctx)
	return &bridgev2.LoginStep{
		Type: bridgev2.LoginStepTypeComplete, StepID: "complete", Instructions: "Successfully logged in as " + l.phone,
		CompleteParams: &bridgev2.LoginCompleteParams{UserLoginID: ul.ID, UserLogin: ul},
	}, nil
}

type account struct {
	ul   *bridgev2.UserLogin
	isIn atomic.Bool
}

func (a *account) Connect(context.Context) {
	a.ul.BridgeState.Send(status.BridgeState{StateEvent: status.StateConnected})
}
func (a *account) Disconnect()                  {}
func (a *account) IsLoggedIn() bool             { return a.isIn.Load() }
func (a *account) LogoutRemote(context.Context) {}
func (a *account) IsThisUser(_ context.Context, user networkid.UserID) bool {
	return string(user) == string(a.ul.ID)
}
func (a *account) GetUserInfo(_ context.Context, ghost *bridgev2.Ghost) (*bridgev2.UserInfo, error) {
	name := "Person " + string(ghost.ID)
	return &bridgev2.UserInfo{Name: &name}, nil
}
func (a *account) GetCapabilities(context.Context, *bridgev2.Portal) *event.RoomFeatures {
	return &event.RoomFeatures{}
}
func (a *account) HandleMatrixMessage(context.Context, *bridgev2.MatrixMessage) (*bridgev2.MatrixMessageResponse, error) {
	return nil, errors.New("not in this simulation")
}

func (a *account) chat(kind database.RoomType, people ...networkid.UserID) *bridgev2.ChatInfo {
	members := bridgev2.ChatMemberMap{}
	members[networkid.UserID(a.ul.ID)] = bridgev2.ChatMember{EventSender: bridgev2.EventSender{IsFromMe: true, Sender: networkid.UserID(a.ul.ID)}}
	for _, person := range people {
		members[person] = bridgev2.ChatMember{EventSender: bridgev2.EventSender{Sender: person}}
	}
	list := &bridgev2.ChatMemberList{IsFull: true, MemberMap: members}
	if kind == database.RoomTypeDM {
		list.OtherUserID = people[0]
	}
	return &bridgev2.ChatInfo{Type: &kind, Members: list}
}
func (a *account) GetChatInfo(_ context.Context, portal *bridgev2.Portal) (*bridgev2.ChatInfo, error) {
	return a.chat(database.RoomTypeDM, networkid.UserID(portal.ID)), nil
}

func (a *account) ResolveIdentifier(ctx context.Context, identifier string, _ bool) (*bridgev2.ResolveIdentifierResponse, error) {
	switch identifier {
	case "nobody":
		return nil, nil
	case "broken":
		return nil, errors.New("rate limited by Example")
	case "expire":
		a.isIn.Store(false)
		a.ul.BridgeState.Send(status.BridgeState{
			StateEvent: status.StateBadCredentials, Error: "example-logged-out",
			Message: "You were logged out from another device", UserAction: status.UserActionRelogin,
		})
		return nil, nil
	}
	person := networkid.UserID(strings.TrimPrefix(identifier, "+"))
	ghost, err := a.ul.Bridge.GetGhostByID(ctx, person)
	if err != nil {
		return nil, err
	}
	// People choose their names themselves, so this one tries to be a link.
	name := "Person [" + identifier + "](x) *y*"
	return &bridgev2.ResolveIdentifierResponse{
		Ghost: ghost, UserID: person, UserInfo: &bridgev2.UserInfo{Name: &name},
		Chat: &bridgev2.CreateChatResponse{
			PortalKey:  networkid.PortalKey{ID: networkid.PortalID(person), Receiver: a.ul.ID},
			PortalInfo: a.chat(database.RoomTypeDM, person),
		},
	}, nil
}

func (a *account) SearchUsers(ctx context.Context, query string) (out []*bridgev2.ResolveIdentifierResponse, err error) {
	if query == "nothing" {
		return nil, nil
	}
	for _, person := range []string{"15550111", "15550112"} {
		found, err := a.ResolveIdentifier(ctx, person, false)
		if err != nil {
			return nil, err
		}
		out = append(out, found)
	}
	return
}

func (a *account) CreateGroup(ctx context.Context, params *bridgev2.GroupCreateParams) (*bridgev2.CreateChatResponse, error) {
	group := networkid.PortalID("group-" + strings.ToLower(strings.ReplaceAll(params.Name.Name, " ", "-")))
	key := networkid.PortalKey{ID: group, Receiver: a.ul.ID}
	portal, err := a.ul.Bridge.GetPortalByKey(ctx, key)
	if err != nil {
		return nil, err
	}
	failed := map[networkid.UserID]*bridgev2.CreateChatFailedParticipant{}
	for _, person := range params.Participants {
		if person == "15550199" {
			failed[person] = &bridgev2.CreateChatFailedParticipant{Reason: "does not want to be added"}
		}
	}
	info := a.chat(database.RoomTypeDefault, params.Participants...)
	if params.RoomID != "" {
		err = portal.UpdateMatrixRoomID(ctx, params.RoomID, bridgev2.UpdateMatrixRoomIDParams{
			SyncDBMetadata: func() { portal.Name, portal.NameSet = params.Name.Name, true },
			ChatInfo:       info, ChatInfoSource: a.ul,
		})
		if err != nil {
			return nil, err
		}
	}
	return &bridgev2.CreateChatResponse{PortalKey: key, Portal: portal, PortalInfo: info, FailedParticipants: failed}, nil
}

func main() {
	m := mxmain.BridgeMain{
		Name: "simulated", URL: "https://example.com", Description: "Invented bridge.", Version: "0.1.0",
		Connector: &connector{},
	}
	m.InitVersion("unknown", "unknown", "unknown")
	m.Run()
}
