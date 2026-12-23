// Package kinnotify is the shared standard for notifications Kin apps send to people's
// KiHEY Activity. An app builds a [Notification] and sends it with [Client.Notify] to
// Kinex Event Ingestion, which publishes it to the Kafka topic [EventType]; KiHEY reads
// the topic and turns each one into an Activity item and a push, as the person's
// Preferences allow. KiHEY decodes what it reads with [Decode].
//
// The app declares its categories in its manifest (kin.Manifest.Notifications). The SDK
// only defines the format and how to send it: retrying after a crash (an outbox) belongs
// to the sending app, reading Kafka to KiHEY.
package kinnotify

import (
	"errors"
	"fmt"
	"net/url"
	"regexp"
	"strings"
	"time"
	"unicode/utf8"
)

// SchemaVersion is the version of [Notification] this package writes and reads.
const SchemaVersion = 1

// EventType is the Event Ingestion event type, and so the Kafka topic, of every
// notification, whatever app sends it.
const EventType = "notification.created"

// Limits a notification must keep to.
const (
	MaxIDLength    = 200
	MaxTitleRunes  = 200
	MaxBodyRunes   = 1000
	MaxLabelRunes  = 100
	MaxFieldLength = 2048
)

// Scope is the Activity filter a notification is listed under.
type Scope string

const (
	// ScopePersonal is about the person's own work: tasks, reviews, mentions.
	ScopePersonal Scope = "personal"
	// ScopeCommunity is for many people: announcements, company news.
	ScopeCommunity Scope = "community"
)

// Person is who a notification is for, or who caused it. A recipient needs a Clerk user
// id or an email (both when known); KiHEY matches either to its own user.
type Person struct {
	ClerkUserID string `json:"clerk_user_id,omitempty"`
	Email       string `json:"email,omitempty"`
	Name        string `json:"name,omitempty"`
}

// Object is what the notification is about, e.g. a task. KiHEY asks the sending app's
// manifest AccessCheck whether the person may still see it before showing or opening it.
type Object struct {
	Type  string `json:"type"`
	ID    string `json:"id"`
	Label string `json:"label,omitempty"`
}

// Link is where a notification opens: KiheyRoute inside KiHEY (e.g. "/tasks/<id>") when
// KiHEY can show the object, else WebURL in the sending app.
type Link struct {
	WebURL     string `json:"web_url,omitempty"`
	KiheyRoute string `json:"kihey_route,omitempty"`
}

// Notification is one notification for one person (payload version 1).
type Notification struct {
	Version int `json:"version"`
	// ID is the sending app's own id of this notification. With the recipient it makes
	// the idempotency key, so a notification sent twice shows once.
	ID        string `json:"id"`
	Recipient Person `json:"recipient"`
	// Category is one of the keys the app declares in its manifest.
	Category string  `json:"category"`
	Title    string  `json:"title"`
	Body     string  `json:"body,omitempty"`
	Actor    *Person `json:"actor,omitempty"`
	Object   *Object `json:"object,omitempty"`
	Link     Link    `json:"link"`
	// Relevant lists it under "Relevant to me": the person is named, assigned or asked.
	Relevant   bool      `json:"relevant"`
	Scope      Scope     `json:"scope"`
	OccurredAt time.Time `json:"occurred_at"`
}

// ErrInvalid means a notification breaks the format: sending it again does not help.
var ErrInvalid = errors.New("kinnotify: invalid notification")

var (
	categoryPattern = regexp.MustCompile(`^[a-z0-9][a-z0-9._-]{0,99}$`)
	sourcePattern   = regexp.MustCompile(`^[a-z0-9][a-z0-9_-]{0,63}$`)
)

// Validate checks n against payload version 1.
func (n Notification) Validate() error {
	var problems []string
	add := func(format string, args ...any) { problems = append(problems, fmt.Sprintf(format, args...)) }

	if n.Version != SchemaVersion {
		add("version must be %d", SchemaVersion)
	}
	if id := strings.TrimSpace(n.ID); id == "" || len(id) > MaxIDLength {
		add("id must be 1-%d bytes", MaxIDLength)
	}
	if strings.TrimSpace(n.Recipient.ClerkUserID) == "" && strings.TrimSpace(n.Recipient.Email) == "" {
		add("recipient needs a clerk_user_id or an email")
	}
	if !categoryPattern.MatchString(n.Category) {
		add("category must be lower case letters, digits, '.', '_' or '-'")
	}
	if title := strings.TrimSpace(n.Title); title == "" || utf8.RuneCountInString(title) > MaxTitleRunes {
		add("title must be 1-%d characters", MaxTitleRunes)
	}
	if utf8.RuneCountInString(n.Body) > MaxBodyRunes {
		add("body must be at most %d characters", MaxBodyRunes)
	}
	if n.Object != nil && (strings.TrimSpace(n.Object.Type) == "" || strings.TrimSpace(n.Object.ID) == "") {
		add("object needs a type and an id")
	}
	if n.Object != nil && utf8.RuneCountInString(n.Object.Label) > MaxLabelRunes {
		add("object label must be at most %d characters", MaxLabelRunes)
	}
	if n.Link.WebURL == "" && n.Link.KiheyRoute == "" {
		add("link needs a web_url or a kihey_route")
	}
	if n.Link.WebURL != "" && !isWebURL(n.Link.WebURL) {
		add("link web_url must be an http or https URL")
	}
	if r := n.Link.KiheyRoute; r != "" && (!strings.HasPrefix(r, "/") || strings.HasPrefix(r, "//") || len(r) > MaxFieldLength) {
		add("link kihey_route must be a path starting with one '/'")
	}
	if n.Scope != ScopePersonal && n.Scope != ScopeCommunity {
		add("scope must be %q or %q", ScopePersonal, ScopeCommunity)
	}
	if n.OccurredAt.IsZero() {
		add("occurred_at is required")
	}
	if len(problems) > 0 {
		return fmt.Errorf("%w: %s", ErrInvalid, strings.Join(problems, "; "))
	}
	return nil
}

// IdempotencyKey is "<source>:<id>:<recipient>", the same for every send of one
// notification to one person; receivers drop a key they have already stored.
func (n Notification) IdempotencyKey(source string) string {
	recipient := n.Recipient.ClerkUserID
	if recipient == "" {
		recipient = strings.ToLower(strings.TrimSpace(n.Recipient.Email))
	}
	return strings.ToLower(source) + ":" + n.ID + ":" + recipient
}

func isWebURL(raw string) bool {
	if len(raw) > MaxFieldLength {
		return false
	}
	u, err := url.Parse(raw)
	return err == nil && (u.Scheme == "https" || u.Scheme == "http") && u.Host != ""
}
