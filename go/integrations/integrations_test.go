package integrations

import (
	"context"
	"encoding/json"
	"errors"
	"net/http"
	"net/http/httptest"
	"strings"
	"sync/atomic"
	"testing"
	"time"

	"github.com/kinex-ai-space/kin-workspace-sdk/go/kin"
)

const testKey = "kihey-key"

var nexusTasks = kin.Service{
	Version: 1,
	Auth:    kin.AuthClerkBearer,
	Endpoints: map[string]string{
		"myTasks":    "GET /me/tasks",
		"updateTask": "PATCH /tasks/{id}",
	},
}

// fakeHub answers like the Hub for the app "KIHEY" and counts the calls it got.
type fakeHub struct {
	calls  atomic.Int32
	status atomic.Int32
}

func (h *fakeHub) ServeHTTP(w http.ResponseWriter, r *http.Request) {
	h.calls.Add(1)
	if s := h.status.Load(); s != 0 {
		w.WriteHeader(int(s))
		return
	}
	if r.Method != http.MethodGet || r.URL.Path != "/kin/apps/KIHEY/integrations" {
		http.NotFound(w, r)
		return
	}
	if r.Header.Get(HeaderInternalAPIKey) != testKey {
		w.WriteHeader(http.StatusUnauthorized)
		return
	}
	_ = json.NewEncoder(w).Encode(Response{Apps: []App{{
		Slug:     "NEXUS",
		APIBase:  "https://nexus.example/api/v1/",
		Services: map[string]kin.Service{"tasks": nexusTasks},
	}}})
}

func newClient(t *testing.T, hub http.Handler, cfg Config) *Client {
	t.Helper()
	srv := httptest.NewServer(hub)
	t.Cleanup(srv.Close)
	cfg.HubAPIURL = srv.URL
	if cfg.AppSlug == "" {
		cfg.AppSlug = "KIHEY"
	}
	if cfg.InternalAPIKey == "" {
		cfg.InternalAPIKey = testKey
	}
	return New(cfg)
}

func TestServiceAndRequest(t *testing.T) {
	c := newClient(t, &fakeHub{}, Config{})
	svc, err := c.Service(context.Background(), "nexus", "tasks")
	if err != nil {
		t.Fatalf("Service: %v", err)
	}
	req, err := svc.NewRequest(context.Background(), "updateTask", map[string]string{"id": "a b/c"}, strings.NewReader(`{}`), "tok")
	if err != nil {
		t.Fatalf("NewRequest: %v", err)
	}
	if req.Method != http.MethodPatch {
		t.Errorf("method = %s", req.Method)
	}
	if got := req.URL.String(); got != "https://nexus.example/api/v1/tasks/a%20b%2Fc" {
		t.Errorf("url = %s", got)
	}
	if got := req.Header.Get("Authorization"); got != "Bearer tok" {
		t.Errorf("authorization = %q", got)
	}
	if got := req.Header.Get("Content-Type"); got != "application/json" {
		t.Errorf("content-type = %q", got)
	}
}

func TestRequestErrors(t *testing.T) {
	svc := Service{Service: nexusTasks, App: "NEXUS", APIBase: "https://nexus.example/api/v1"}
	ctx := context.Background()
	if _, err := svc.NewRequest(ctx, "deleteTask", nil, nil, "tok"); !errors.Is(err, ErrNotOffered) {
		t.Errorf("unknown endpoint: err = %v", err)
	}
	if _, err := svc.NewRequest(ctx, "updateTask", nil, nil, "tok"); err == nil {
		t.Error("missing path parameter: want an error")
	}
	if _, err := svc.NewRequest(ctx, "myTasks", nil, nil, ""); err == nil {
		t.Error("missing Clerk token: want an error")
	}
}

func TestUnknownService(t *testing.T) {
	c := newClient(t, &fakeHub{}, Config{})
	if _, err := c.Service(context.Background(), "nexus", "docs"); !errors.Is(err, ErrNotOffered) {
		t.Errorf("unknown service: err = %v", err)
	}
	if _, err := c.Service(context.Background(), "lks", "tasks"); !errors.Is(err, ErrNotOffered) {
		t.Errorf("unknown app: err = %v", err)
	}
}

func TestCachesForTTL(t *testing.T) {
	hub := &fakeHub{}
	c := newClient(t, hub, Config{TTL: time.Minute})
	now := time.Now()
	c.now = func() time.Time { return now }
	ctx := context.Background()
	for range 3 {
		if _, err := c.Apps(ctx); err != nil {
			t.Fatal(err)
		}
	}
	if got := hub.calls.Load(); got != 1 {
		t.Fatalf("hub calls within TTL = %d, want 1", got)
	}
	now = now.Add(2 * time.Minute)
	if _, err := c.Apps(ctx); err != nil {
		t.Fatal(err)
	}
	if got := hub.calls.Load(); got != 2 {
		t.Fatalf("hub calls after TTL = %d, want 2", got)
	}
}

func TestKeepsLastAnswerWhenHubFails(t *testing.T) {
	hub := &fakeHub{}
	c := newClient(t, hub, Config{TTL: time.Minute})
	now := time.Now()
	c.now = func() time.Time { return now }
	ctx := context.Background()
	if _, err := c.Apps(ctx); err != nil {
		t.Fatal(err)
	}
	hub.status.Store(http.StatusBadGateway)
	now = now.Add(2 * time.Minute)
	if _, err := c.Service(ctx, "NEXUS", "tasks"); err != nil {
		t.Fatalf("stale answer: %v", err)
	}
}

func TestFallbackWhenHubNeverAnswered(t *testing.T) {
	hub := &fakeHub{}
	hub.status.Store(http.StatusServiceUnavailable)
	fallback := []App{{Slug: "NEXUS", APIBase: "https://env.example", Services: map[string]kin.Service{"tasks": nexusTasks}}}
	c := newClient(t, hub, Config{Fallback: fallback})
	svc, err := c.Service(context.Background(), "nexus", "tasks")
	if err != nil {
		t.Fatalf("fallback: %v", err)
	}
	if svc.APIBase != "https://env.example" {
		t.Errorf("APIBase = %s", svc.APIBase)
	}

	off := New(Config{AppSlug: "KIHEY", Fallback: fallback})
	if _, err := off.Service(context.Background(), "nexus", "tasks"); err != nil {
		t.Errorf("no Hub URL uses the fallback: %v", err)
	}
}

func TestErrors(t *testing.T) {
	hub := &fakeHub{}
	hub.status.Store(http.StatusServiceUnavailable)
	if _, err := newClient(t, hub, Config{}).Apps(context.Background()); !errors.Is(err, ErrUnavailable) {
		t.Errorf("hub down, no fallback: err = %v", err)
	}
	if _, err := newClient(t, &fakeHub{}, Config{InternalAPIKey: "wrong"}).Apps(context.Background()); !errors.Is(err, ErrRejected) {
		t.Errorf("wrong key: err = %v", err)
	}
	if _, err := New(Config{AppSlug: "KIHEY"}).Apps(context.Background()); !errors.Is(err, ErrUnavailable) {
		t.Errorf("no Hub URL, no fallback: err = %v", err)
	}
}

func TestManifestCarriesServices(t *testing.T) {
	raw, err := json.Marshal(kin.Manifest{Version: "1", Services: map[string]kin.Service{"tasks": nexusTasks}})
	if err != nil {
		t.Fatal(err)
	}
	if !strings.Contains(string(raw), `"services":{"tasks":{"version":1,"auth":"clerk_bearer"`) {
		t.Errorf("manifest JSON = %s", raw)
	}
	raw, err = json.Marshal(kin.Manifest{Version: "1"})
	if err != nil {
		t.Fatal(err)
	}
	if strings.Contains(string(raw), "services") {
		t.Errorf("a manifest without services must omit the key: %s", raw)
	}
}
