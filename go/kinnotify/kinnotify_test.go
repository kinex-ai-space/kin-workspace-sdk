package kinnotify

import (
	"context"
	"encoding/json"
	"errors"
	"io"
	"net/http"
	"net/http/httptest"
	"os"
	"strings"
	"sync/atomic"
	"testing"
	"time"
)

type fixture struct {
	Valid   map[string]any `json:"valid"`
	Invalid []struct {
		Name       string         `json:"name"`
		Set        map[string]any `json:"set"`
		SetPayload map[string]any `json:"setPayload"`
	} `json:"invalid"`
}

func loadFixture(t *testing.T) fixture {
	t.Helper()
	raw, err := os.ReadFile("../../contract/fixtures/notification_v1.json")
	if err != nil {
		t.Fatal(err)
	}
	var f fixture
	if err := json.Unmarshal(raw, &f); err != nil {
		t.Fatal(err)
	}
	return f
}

// clone copies the fixture envelope through JSON so a case can change it freely.
func clone(t *testing.T, v map[string]any) map[string]any {
	t.Helper()
	raw, _ := json.Marshal(v)
	var out map[string]any
	if err := json.Unmarshal(raw, &out); err != nil {
		t.Fatal(err)
	}
	return out
}

func encode(t *testing.T, v any) []byte {
	t.Helper()
	raw, err := json.Marshal(v)
	if err != nil {
		t.Fatal(err)
	}
	return raw
}

func validNotification() Notification {
	return Notification{
		Version:    SchemaVersion,
		ID:         "notif-42",
		Recipient:  Person{ClerkUserID: "user_2abc", Email: "minh@example.com"},
		Category:   "task.assigned",
		Title:      "Ha assigned you a task",
		Object:     &Object{Type: "task", ID: "t1", Label: "Fix the lift"},
		Link:       Link{KiheyRoute: "/tasks/t1"},
		Relevant:   true,
		Scope:      ScopePersonal,
		OccurredAt: time.Date(2026, 12, 23, 3, 0, 0, 0, time.UTC),
	}
}

func TestDecodeFixture(t *testing.T) {
	f := loadFixture(t)
	env, n, err := Decode(encode(t, f.Valid))
	if err != nil {
		t.Fatalf("valid fixture: %v", err)
	}
	if env.Source != "nexus" || n.Category != "task.review_requested" || n.Recipient.ClerkUserID != "user_2abc" {
		t.Fatalf("decoded %+v %+v", env, n)
	}
	if n.Object == nil || n.Object.Label != "Fix the lift" || n.Link.KiheyRoute == "" || !n.Relevant {
		t.Fatalf("payload fields lost: %+v", n)
	}
	if env.Key(n) != "nexus:notif-42:user_2abc" || n.IdempotencyKey(env.Source) != env.Key(n) {
		t.Fatalf("key %q", env.Key(n))
	}
}

func TestDecodeRefusesInvalidCases(t *testing.T) {
	f := loadFixture(t)
	for _, c := range f.Invalid {
		t.Run(c.Name, func(t *testing.T) {
			env := clone(t, f.Valid)
			for k, v := range c.Set {
				env[k] = v
			}
			payload := env["payload"].(map[string]any)
			for k, v := range c.SetPayload {
				payload[k] = v
			}
			if _, _, err := Decode(encode(t, env)); !errors.Is(err, ErrInvalid) {
				t.Fatalf("want ErrInvalid, got %v", err)
			}
		})
	}
	if _, _, err := Decode([]byte("{not json")); !errors.Is(err, ErrInvalid) {
		t.Fatalf("broken JSON: %v", err)
	}
}

func TestIdempotencyKeyFallsBackToEmail(t *testing.T) {
	n := validNotification()
	n.Recipient = Person{Email: " Minh@Example.com "}
	if got := n.IdempotencyKey("NEXUS"); got != "nexus:notif-42:minh@example.com" {
		t.Fatalf("key %q", got)
	}
}

func TestNotifySendsHeadersAndBody(t *testing.T) {
	var got *http.Request
	var body []byte
	srv := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		got = r
		body, _ = io.ReadAll(r.Body)
		w.WriteHeader(http.StatusAccepted)
		_, _ = w.Write([]byte(`{"id":"env-1","status":"accepted"}`))
	}))
	defer srv.Close()

	c := &Client{BaseURL: srv.URL + "/", Source: "NEXUS", Token: "tok"}
	accepted, err := c.Notify(context.Background(), validNotification())
	if err != nil {
		t.Fatal(err)
	}
	if accepted.ID != "env-1" {
		t.Fatalf("accepted %+v", accepted)
	}
	if got.URL.Path != "/v1/webhooks/nexus" {
		t.Fatalf("path %q", got.URL.Path)
	}
	want := map[string]string{
		HeaderEventType:      EventType,
		HeaderIdempotencyKey: "nexus:notif-42:user_2abc",
		HeaderEventTimestamp: "2026-12-23T03:00:00Z",
		HeaderWebhookToken:   "tok",
		"Content-Type":       "application/json",
	}
	for h, v := range want {
		if got.Header.Get(h) != v {
			t.Errorf("%s = %q, want %q", h, got.Header.Get(h), v)
		}
	}
	var sent Notification
	if err := json.Unmarshal(body, &sent); err != nil || sent.ID != "notif-42" || sent.Version != SchemaVersion {
		t.Fatalf("body %s (%v)", body, err)
	}
}

func TestNotifyRetriesOnlyWhatMayPass(t *testing.T) {
	cases := []struct {
		name      string
		statuses  []int
		wantCalls int32
		permanent bool
		ok        bool
	}{
		{"503 then accepted", []int{503, 202}, 2, false, true},
		{"429 then 408 then accepted", []int{429, 408, 202}, 3, false, true},
		{"wrong token", []int{401}, 1, true, false},
		{"bad request", []int{400}, 1, true, false},
		{"down every time", []int{502, 502, 502}, 3, false, false},
	}
	for _, c := range cases {
		t.Run(c.name, func(t *testing.T) {
			var calls atomic.Int32
			srv := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
				i := calls.Add(1) - 1
				w.WriteHeader(c.statuses[min(int(i), len(c.statuses)-1)])
			}))
			defer srv.Close()
			client := &Client{BaseURL: srv.URL, Source: "nexus", Attempts: 3, Delay: time.Millisecond}
			_, err := client.Notify(context.Background(), validNotification())
			if calls.Load() != c.wantCalls {
				t.Fatalf("calls %d, want %d", calls.Load(), c.wantCalls)
			}
			if (err == nil) != c.ok || IsPermanent(err) != c.permanent {
				t.Fatalf("err %v (permanent %v)", err, IsPermanent(err))
			}
		})
	}
}

func TestNotifyRefusesBeforeSending(t *testing.T) {
	var calls atomic.Int32
	srv := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) { calls.Add(1) }))
	defer srv.Close()

	bad := validNotification()
	bad.Title = ""
	for name, tc := range map[string]struct {
		client Client
		n      Notification
	}{
		"invalid notification": {Client{BaseURL: srv.URL, Source: "nexus"}, bad},
		"bad source":           {Client{BaseURL: srv.URL, Source: "../hub"}, validNotification()},
		"bad url":              {Client{BaseURL: "ftp://x", Source: "nexus"}, validNotification()},
	} {
		t.Run(name, func(t *testing.T) {
			if _, err := tc.client.Notify(context.Background(), tc.n); !errors.Is(err, ErrInvalid) {
				t.Fatalf("want ErrInvalid, got %v", err)
			}
		})
	}
	if calls.Load() != 0 {
		t.Fatalf("sent %d requests", calls.Load())
	}
}

func TestNotifyStopsWhenContextEnds(t *testing.T) {
	srv := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		w.WriteHeader(http.StatusServiceUnavailable)
	}))
	defer srv.Close()
	ctx, cancel := context.WithTimeout(context.Background(), 50*time.Millisecond)
	defer cancel()
	client := &Client{BaseURL: srv.URL, Source: "nexus", Attempts: 5, Delay: time.Second}
	_, err := client.Notify(ctx, validNotification())
	if !errors.Is(err, context.DeadlineExceeded) {
		t.Fatalf("want deadline, got %v", err)
	}
}

func TestValidateNamesEveryProblem(t *testing.T) {
	err := Notification{}.Validate()
	if !errors.Is(err, ErrInvalid) {
		t.Fatal(err)
	}
	for _, part := range []string{"version", "id", "recipient", "category", "title", "link", "scope", "occurred_at"} {
		if !strings.Contains(err.Error(), part) {
			t.Errorf("message misses %q: %v", part, err)
		}
	}
}
