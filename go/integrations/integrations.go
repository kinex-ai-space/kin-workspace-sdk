// Package integrations lets an app find the APIs other Kin apps offer it, so it can call
// them for the signed-in person (for example KiHEY listing a person's Nexus tasks).
//
// An app declares what it offers in its manifest ([kin.Manifest.Services]). The Hub keeps
// every app's manifest and answers GET <HubAPIURL>/kin/apps/<slug>/integrations with the
// services of the other apps, each with the app's API base URL. A [Client] asks the Hub
// once, reuses the answer for [Config.TTL], and keeps using the last answer while the Hub
// is unreachable. Calls to another app forward the person's Clerk session token
// ([kin.AuthClerkBearer]), so they run with that person's own access there.
package integrations

import (
	"context"
	"encoding/json"
	"errors"
	"fmt"
	"io"
	"log/slog"
	"net/http"
	"net/url"
	"strings"
	"sync"
	"time"

	"github.com/kinex-ai-space/kin-workspace-sdk/go/kin"
)

// HeaderInternalAPIKey is the header carrying the calling app's internal API key.
const HeaderInternalAPIKey = "x-internal-api-key"

const (
	defaultTTL     = 10 * time.Minute
	requestTimeout = 10 * time.Second
	maxBodyBytes   = 1 << 20
)

var (
	// ErrNotOffered: no app with that slug offers a service of that name, or the service
	// has no endpoint of that name.
	ErrNotOffered = errors.New("integrations: service not offered")
	// ErrRejected: the Hub answered but refused the call (wrong slug or key, 4xx).
	ErrRejected = errors.New("integrations: hub rejected the call")
	// ErrUnavailable: the Hub has not answered yet and Config.Fallback has nothing either.
	ErrUnavailable = errors.New("integrations: hub unavailable")
)

// Config says which Hub to ask and how the app proves who it is.
type Config struct {
	// HubAPIURL is the Hub API base URL, e.g. https://workspace-api.dev.kinhotel.com.
	// Empty means only Fallback is used.
	HubAPIURL string
	// AppSlug is the calling app's slug in the Hub (any case).
	AppSlug string
	// InternalAPIKey is the key the Hub uses to call this app (the app's INTERNAL_API_KEY).
	InternalAPIKey string

	// TTL is how long a Hub answer is reused before the next call asks again (default 10m).
	TTL time.Duration
	// Fallback answers while the Hub has never answered, e.g. when it is down at start-up
	// or HubAPIURL is empty. An app typically builds it from its own environment.
	Fallback []App
	// HTTPClient sends the request (default: a client with a 10s timeout).
	HTTPClient *http.Client
	// Logger logs a failed refresh that falls back to an older answer (default slog.Default()).
	Logger *slog.Logger
}

// App is one other app and the services it offers.
type App struct {
	// Slug is the app's slug in the Hub.
	Slug string `json:"slug"`
	// APIBase is the app's API base URL; endpoint paths are relative to it.
	APIBase  string                 `json:"apiBase"`
	Services map[string]kin.Service `json:"services"`
}

// Response is the Hub's answer to GET /kin/apps/<slug>/integrations.
type Response struct {
	Apps []App `json:"apps"`
}

// Service is one service of one app, ready to call.
type Service struct {
	kin.Service
	App     string
	APIBase string
}

// Client asks the Hub for the other apps' services and caches the answer. It is safe for
// concurrent use.
type Client struct {
	cfg    Config
	client *http.Client

	mu        sync.Mutex
	apps      []App
	fetchedAt time.Time
	now       func() time.Time
}

// New returns a client for cfg.
func New(cfg Config) *Client {
	client := cfg.HTTPClient
	if client == nil {
		client = &http.Client{Timeout: requestTimeout}
	}
	if cfg.TTL <= 0 {
		cfg.TTL = defaultTTL
	}
	return &Client{cfg: cfg, client: client, now: time.Now}
}

// Apps returns the other apps and their services: the cached answer while it is fresh,
// else a new answer from the Hub. When the Hub fails it returns the last answer, or
// Config.Fallback when the Hub never answered.
func (c *Client) Apps(ctx context.Context) ([]App, error) {
	c.mu.Lock()
	defer c.mu.Unlock()
	if c.apps != nil && c.now().Sub(c.fetchedAt) < c.cfg.TTL {
		return c.apps, nil
	}
	if strings.TrimSpace(c.cfg.HubAPIURL) == "" {
		return c.fallback(nil)
	}
	apps, err := c.fetch(ctx)
	if err != nil {
		if c.apps != nil {
			c.logger().Warn("integrations: hub refresh failed; using the last answer", "app", c.cfg.AppSlug, "err", err)
			return c.apps, nil
		}
		return c.fallback(err)
	}
	c.apps, c.fetchedAt = apps, c.now()
	return apps, nil
}

// Service returns the service named name of the app appSlug (slugs match in any case).
func (c *Client) Service(ctx context.Context, appSlug, name string) (Service, error) {
	apps, err := c.Apps(ctx)
	if err != nil {
		return Service{}, err
	}
	for _, app := range apps {
		if !strings.EqualFold(app.Slug, appSlug) {
			continue
		}
		svc, ok := app.Services[name]
		if !ok {
			break
		}
		return Service{Service: svc, App: app.Slug, APIBase: app.APIBase}, nil
	}
	return Service{}, fmt.Errorf("%w: %s offers no %q", ErrNotOffered, appSlug, name)
}

func (c *Client) fallback(cause error) ([]App, error) {
	if len(c.cfg.Fallback) > 0 {
		if cause != nil {
			c.logger().Warn("integrations: hub unavailable; using the fallback", "app", c.cfg.AppSlug, "err", cause)
		}
		return c.cfg.Fallback, nil
	}
	if cause == nil {
		return nil, fmt.Errorf("%w: Hub API URL not set and no fallback", ErrUnavailable)
	}
	if errors.Is(cause, ErrRejected) {
		return nil, cause
	}
	return nil, fmt.Errorf("%w: %w", ErrUnavailable, cause)
}

func (c *Client) fetch(ctx context.Context) ([]App, error) {
	endpoint, err := integrationsURL(c.cfg.HubAPIURL, c.cfg.AppSlug)
	if err != nil {
		return nil, err
	}
	if strings.TrimSpace(c.cfg.InternalAPIKey) == "" {
		return nil, fmt.Errorf("%w: internal API key is empty", ErrRejected)
	}
	req, err := http.NewRequestWithContext(ctx, http.MethodGet, endpoint, nil)
	if err != nil {
		return nil, err
	}
	req.Header.Set(HeaderInternalAPIKey, c.cfg.InternalAPIKey)
	req.Header.Set("Accept", "application/json")
	res, err := c.client.Do(req)
	if err != nil {
		return nil, err
	}
	defer res.Body.Close()
	body, err := io.ReadAll(io.LimitReader(res.Body, maxBodyBytes))
	if err != nil {
		return nil, err
	}
	switch {
	case res.StatusCode >= 400 && res.StatusCode < 500:
		return nil, fmt.Errorf("%w: HTTP %d %s", ErrRejected, res.StatusCode, snippet(body))
	case res.StatusCode < 200 || res.StatusCode >= 300:
		return nil, fmt.Errorf("integrations: hub answered HTTP %d", res.StatusCode)
	}
	var out Response
	if err := json.Unmarshal(body, &out); err != nil {
		return nil, fmt.Errorf("integrations: decode hub answer: %w", err)
	}
	if out.Apps == nil {
		out.Apps = []App{}
	}
	return out.Apps, nil
}

func (c *Client) logger() *slog.Logger {
	if c.cfg.Logger != nil {
		return c.cfg.Logger
	}
	return slog.Default()
}

// NewRequest builds a request to the endpoint named endpoint. params fills the path's
// {name} segments; clerkToken is the signed-in person's Clerk session token, required
// when the service uses kin.AuthClerkBearer. A non-nil body is sent as JSON.
func (s Service) NewRequest(ctx context.Context, endpoint string, params map[string]string, body io.Reader, clerkToken string) (*http.Request, error) {
	spec, ok := s.Endpoints[endpoint]
	if !ok {
		return nil, fmt.Errorf("%w: %s has no endpoint %q", ErrNotOffered, s.App, endpoint)
	}
	method, path, err := splitEndpoint(spec)
	if err != nil {
		return nil, err
	}
	if path, err = fillPath(path, params); err != nil {
		return nil, err
	}
	base := strings.TrimRight(strings.TrimSpace(s.APIBase), "/")
	if base == "" {
		return nil, fmt.Errorf("integrations: %s has no API base URL", s.App)
	}
	req, err := http.NewRequestWithContext(ctx, method, base+path, body)
	if err != nil {
		return nil, err
	}
	if body != nil {
		req.Header.Set("Content-Type", "application/json")
	}
	req.Header.Set("Accept", "application/json")
	if s.Auth == kin.AuthClerkBearer {
		if strings.TrimSpace(clerkToken) == "" {
			return nil, errors.New("integrations: a Clerk session token is required")
		}
		req.Header.Set("Authorization", "Bearer "+clerkToken)
	}
	return req, nil
}

// splitEndpoint parses "METHOD /path".
func splitEndpoint(spec string) (method, path string, err error) {
	method, path, ok := strings.Cut(strings.TrimSpace(spec), " ")
	path = strings.TrimSpace(path)
	if !ok || method == "" || !strings.HasPrefix(path, "/") {
		return "", "", fmt.Errorf("integrations: endpoint %q is not \"METHOD /path\"", spec)
	}
	return strings.ToUpper(method), path, nil
}

// fillPath replaces every {name} segment with the path-escaped params[name].
func fillPath(path string, params map[string]string) (string, error) {
	var b strings.Builder
	for {
		open := strings.IndexByte(path, '{')
		if open < 0 {
			b.WriteString(path)
			return b.String(), nil
		}
		end := strings.IndexByte(path[open:], '}')
		if end < 0 {
			return "", fmt.Errorf("integrations: unclosed { in %q", path)
		}
		name := path[open+1 : open+end]
		value, ok := params[name]
		if !ok || value == "" {
			return "", fmt.Errorf("integrations: missing path parameter %q", name)
		}
		b.WriteString(path[:open])
		b.WriteString(url.PathEscape(value))
		path = path[open+end+1:]
	}
}

func integrationsURL(base, slug string) (string, error) {
	slug = strings.TrimSpace(slug)
	if slug == "" {
		return "", fmt.Errorf("%w: app slug is empty", ErrRejected)
	}
	u, err := url.Parse(strings.TrimRight(strings.TrimSpace(base), "/"))
	if err != nil || u.Scheme == "" || u.Host == "" {
		return "", fmt.Errorf("%w: invalid Hub API URL %q", ErrRejected, base)
	}
	return u.String() + "/kin/apps/" + url.PathEscape(slug) + "/integrations", nil
}

func snippet(body []byte) string {
	s := strings.TrimSpace(string(body))
	if len(s) > 200 {
		s = s[:200]
	}
	return s
}
