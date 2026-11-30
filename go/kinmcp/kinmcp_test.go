package kinmcp

import (
	"context"
	"errors"
	"net/http"
	"net/http/httptest"
	"sync/atomic"
	"testing"
	"time"
)

func TestNotifySendsKeyToSlugPath(t *testing.T) {
	var gotPath, gotKey string
	hub := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		gotPath, gotKey = r.URL.Path, r.Header.Get(HeaderInternalAPIKey)
		w.WriteHeader(http.StatusAccepted)
	}))
	defer hub.Close()

	err := Notify(context.Background(), Config{HubAPIURL: hub.URL + "/", AppSlug: "NEXUS", InternalAPIKey: "secret"})
	if err != nil {
		t.Fatalf("Notify: %v", err)
	}
	if gotPath != "/mcp-gateway/apps/NEXUS/tools-changed" || gotKey != "secret" {
		t.Fatalf("got path %q key %q", gotPath, gotKey)
	}
}

func TestNotifyRetriesWhileHubIsDown(t *testing.T) {
	var calls atomic.Int32
	hub := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		if calls.Add(1) < 3 {
			w.WriteHeader(http.StatusBadGateway)
			return
		}
		w.WriteHeader(http.StatusAccepted)
	}))
	defer hub.Close()

	cfg := Config{HubAPIURL: hub.URL, AppSlug: "LKS", InternalAPIKey: "k", Delay: time.Millisecond}
	if err := Notify(context.Background(), cfg); err != nil {
		t.Fatalf("Notify: %v", err)
	}
	if calls.Load() != 3 {
		t.Fatalf("calls = %d, want 3", calls.Load())
	}
}

func TestNotifyStopsOnRejection(t *testing.T) {
	var calls atomic.Int32
	hub := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		calls.Add(1)
		http.Error(w, `{"message":"wrong key"}`, http.StatusUnauthorized)
	}))
	defer hub.Close()

	err := Notify(context.Background(), Config{HubAPIURL: hub.URL, AppSlug: "LKS", InternalAPIKey: "bad", Delay: time.Millisecond})
	if !errors.Is(err, ErrRejected) || calls.Load() != 1 {
		t.Fatalf("err = %v, calls = %d", err, calls.Load())
	}
}

func TestNotifyIsOffWithoutHubURL(t *testing.T) {
	if err := Notify(context.Background(), Config{AppSlug: "LKS", InternalAPIKey: "k"}); err != nil {
		t.Fatalf("Notify: %v", err)
	}
}

func TestNotifyRefusesBadConfig(t *testing.T) {
	for name, cfg := range map[string]Config{
		"no slug": {HubAPIURL: "https://hub.example", InternalAPIKey: "k"},
		"no key":  {HubAPIURL: "https://hub.example", AppSlug: "LKS"},
		"bad url": {HubAPIURL: "not a url", AppSlug: "LKS", InternalAPIKey: "k"},
	} {
		if err := Notify(context.Background(), cfg); !errors.Is(err, ErrRejected) {
			t.Errorf("%s: err = %v", name, err)
		}
	}
}
