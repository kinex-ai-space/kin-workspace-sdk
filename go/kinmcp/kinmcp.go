// Package kinmcp lets an app tell the Workspace Hub that its MCP tools may have changed,
// so the Hub re-reads them without an admin pressing "sync". Call [NotifyToolsChanged]
// once on start-up, after the MCP server is set up: every deploy restarts the app, so the
// Hub learns about new, changed or removed tools right after each deploy. The Hub compares
// the list with its copy and does nothing when it is unchanged, so calling it on every
// start is cheap.
package kinmcp

import (
	"context"
	"errors"
	"fmt"
	"io"
	"log/slog"
	"net/http"
	"net/url"
	"strings"
	"time"
)

// HeaderInternalAPIKey is the header carrying the app's internal API key.
const HeaderInternalAPIKey = "x-internal-api-key"

const (
	defaultAttempts = 5
	defaultDelay    = 10 * time.Second
	requestTimeout  = 15 * time.Second
)

// Config says which Hub to tell and how the app proves who it is.
type Config struct {
	// HubAPIURL is the Hub API base URL, e.g. https://workspace-api.dev.kinhotel.com.
	// Empty turns the notification off (it is logged and skipped).
	HubAPIURL string
	// AppSlug is the app's slug in the Hub, e.g. "NEXUS" (any case).
	AppSlug string
	// InternalAPIKey is the key the Hub uses to call this app (the app's INTERNAL_API_KEY).
	InternalAPIKey string

	// Attempts is how many times to try while the Hub is unreachable (default 5).
	Attempts int
	// Delay is the wait between attempts (default 10s).
	Delay time.Duration
	// HTTPClient sends the request (default: a client with a 15s timeout).
	HTTPClient *http.Client
	// Logger logs the outcome (default slog.Default()).
	Logger *slog.Logger
}

// ErrRejected means the Hub answered but refused the call (wrong key or slug, 4xx):
// retrying does not help.
var ErrRejected = errors.New("kinmcp: hub rejected the notification")

// NotifyToolsChanged tells the Hub in the background and returns at once, so start-up
// never waits for or fails because of the Hub. The outcome is logged.
func NotifyToolsChanged(ctx context.Context, cfg Config) {
	go func() {
		if err := Notify(ctx, cfg); err != nil {
			logger(cfg).Warn("kinmcp: could not tell the Hub about MCP tools", "app", cfg.AppSlug, "err", err)
		}
	}()
}

// Notify tells the Hub and waits for the answer, retrying while the Hub is unreachable or
// answers 5xx. It returns nil when the notification is off (empty HubAPIURL).
func Notify(ctx context.Context, cfg Config) error {
	log := logger(cfg)
	if strings.TrimSpace(cfg.HubAPIURL) == "" {
		log.Info("kinmcp: Hub API URL not set; not telling the Hub about MCP tools", "app", cfg.AppSlug)
		return nil
	}
	endpoint, err := toolsChangedURL(cfg.HubAPIURL, cfg.AppSlug)
	if err != nil {
		return err
	}
	if strings.TrimSpace(cfg.InternalAPIKey) == "" {
		return fmt.Errorf("%w: internal API key is empty", ErrRejected)
	}

	attempts := cfg.Attempts
	if attempts <= 0 {
		attempts = defaultAttempts
	}
	delay := cfg.Delay
	if delay <= 0 {
		delay = defaultDelay
	}
	client := cfg.HTTPClient
	if client == nil {
		client = &http.Client{Timeout: requestTimeout}
	}

	var lastErr error
	for attempt := 1; attempt <= attempts; attempt++ {
		lastErr = post(ctx, client, endpoint, cfg.InternalAPIKey)
		if lastErr == nil {
			log.Info("kinmcp: told the Hub to re-read MCP tools", "app", cfg.AppSlug)
			return nil
		}
		if errors.Is(lastErr, ErrRejected) || attempt == attempts {
			break
		}
		select {
		case <-ctx.Done():
			return ctx.Err()
		case <-time.After(delay):
		}
	}
	return lastErr
}

func post(ctx context.Context, client *http.Client, endpoint, key string) error {
	req, err := http.NewRequestWithContext(ctx, http.MethodPost, endpoint, nil)
	if err != nil {
		return err
	}
	req.Header.Set(HeaderInternalAPIKey, key)
	res, err := client.Do(req)
	if err != nil {
		return err
	}
	defer res.Body.Close()
	body, _ := io.ReadAll(io.LimitReader(res.Body, 512))
	switch {
	case res.StatusCode >= 200 && res.StatusCode < 300:
		return nil
	case res.StatusCode >= 400 && res.StatusCode < 500:
		return fmt.Errorf("%w: HTTP %d %s", ErrRejected, res.StatusCode, strings.TrimSpace(string(body)))
	default:
		return fmt.Errorf("kinmcp: hub answered HTTP %d", res.StatusCode)
	}
}

func toolsChangedURL(base, slug string) (string, error) {
	slug = strings.TrimSpace(slug)
	if slug == "" {
		return "", fmt.Errorf("%w: app slug is empty", ErrRejected)
	}
	u, err := url.Parse(strings.TrimRight(strings.TrimSpace(base), "/"))
	if err != nil || u.Scheme == "" || u.Host == "" {
		return "", fmt.Errorf("%w: invalid Hub API URL %q", ErrRejected, base)
	}
	return u.String() + "/mcp-gateway/apps/" + url.PathEscape(slug) + "/tools-changed", nil
}

func logger(cfg Config) *slog.Logger {
	if cfg.Logger != nil {
		return cfg.Logger
	}
	return slog.Default()
}
