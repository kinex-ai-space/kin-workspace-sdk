package kinnotify

import (
	"bytes"
	"context"
	"encoding/json"
	"errors"
	"fmt"
	"io"
	"net/http"
	"net/url"
	"strings"
	"time"
)

// Headers Event Ingestion reads.
const (
	HeaderEventType      = "X-Event-Type"
	HeaderIdempotencyKey = "X-Idempotency-Key"
	HeaderEventTimestamp = "X-Event-Timestamp"
	HeaderRequestID      = "X-Request-ID"
	HeaderWebhookToken   = "X-Webhook-Token"
)

const (
	defaultAttempts = 3
	defaultDelay    = 2 * time.Second
	requestTimeout  = 10 * time.Second
)

// ErrRejected means Event Ingestion refused the notification (a 4xx other than 408 and
// 429, such as a wrong token): sending it again does not help.
var ErrRejected = errors.New("kinnotify: event ingestion rejected the notification")

// IsPermanent reports whether err will happen again however often the notification is
// sent, so an outbox should mark it failed instead of retrying.
func IsPermanent(err error) bool {
	return errors.Is(err, ErrInvalid) || errors.Is(err, ErrRejected)
}

// Client sends notifications to Kinex Event Ingestion.
type Client struct {
	// BaseURL is Event Ingestion, e.g. https://event-ingestion.dev.kinhotel.com.
	BaseURL string
	// Source is the sending app's Hub slug, e.g. "NEXUS"; it is sent in lower case and
	// becomes the envelope source KiHEY matches to the app's manifest.
	Source string
	// Token is the app's Event Ingestion webhook token.
	Token string
	// Attempts is how many times to send while Event Ingestion is unreachable or answers
	// 408, 429 or 5xx (default 3). An app with an outbox may set 1 and let it retry.
	Attempts int
	// Delay is the first wait between attempts, doubled after each (default 2s).
	Delay time.Duration
	// HTTPClient sends the request (default: a client with a 10s timeout).
	HTTPClient *http.Client
}

// Accepted is Event Ingestion's answer: the envelope id it gave the notification.
type Accepted struct {
	ID string `json:"id"`
}

// Notify validates n and sends it, retrying while Event Ingestion is unreachable or
// answers 408, 429 or 5xx. Event Ingestion answers only once Kafka holds the event.
func (c *Client) Notify(ctx context.Context, n Notification) (Accepted, error) {
	if err := n.Validate(); err != nil {
		return Accepted{}, err
	}
	endpoint, err := c.endpoint()
	if err != nil {
		return Accepted{}, err
	}
	body, err := json.Marshal(n)
	if err != nil {
		return Accepted{}, fmt.Errorf("%w: %v", ErrInvalid, err)
	}
	attempts := c.Attempts
	if attempts <= 0 {
		attempts = defaultAttempts
	}
	delay := c.Delay
	if delay <= 0 {
		delay = defaultDelay
	}
	key := n.IdempotencyKey(c.Source)
	var lastErr error
	for attempt := 1; attempt <= attempts; attempt++ {
		var accepted Accepted
		accepted, lastErr = c.send(ctx, endpoint, key, n.OccurredAt, body)
		if lastErr == nil {
			return accepted, nil
		}
		if IsPermanent(lastErr) || attempt == attempts {
			break
		}
		select {
		case <-ctx.Done():
			return Accepted{}, ctx.Err()
		case <-time.After(delay):
		}
		delay *= 2
	}
	return Accepted{}, lastErr
}

func (c *Client) send(ctx context.Context, endpoint, key string, at time.Time, body []byte) (Accepted, error) {
	req, err := http.NewRequestWithContext(ctx, http.MethodPost, endpoint, bytes.NewReader(body))
	if err != nil {
		return Accepted{}, err
	}
	req.Header.Set("Content-Type", "application/json")
	req.Header.Set(HeaderEventType, EventType)
	req.Header.Set(HeaderIdempotencyKey, key)
	req.Header.Set(HeaderEventTimestamp, at.UTC().Format(time.RFC3339))
	req.Header.Set(HeaderRequestID, key)
	if c.Token != "" {
		req.Header.Set(HeaderWebhookToken, c.Token)
	}
	client := c.HTTPClient
	if client == nil {
		client = &http.Client{Timeout: requestTimeout}
	}
	res, err := client.Do(req)
	if err != nil {
		return Accepted{}, err
	}
	defer res.Body.Close()
	answer, _ := io.ReadAll(io.LimitReader(res.Body, 4096))
	switch {
	case res.StatusCode >= 200 && res.StatusCode < 300:
		var accepted Accepted
		_ = json.Unmarshal(answer, &accepted)
		return accepted, nil
	case res.StatusCode == http.StatusRequestTimeout || res.StatusCode == http.StatusTooManyRequests:
		return Accepted{}, fmt.Errorf("kinnotify: event ingestion answered HTTP %d", res.StatusCode)
	case res.StatusCode >= 400 && res.StatusCode < 500:
		return Accepted{}, fmt.Errorf("%w: HTTP %d %s", ErrRejected, res.StatusCode, strings.TrimSpace(string(answer)))
	default:
		return Accepted{}, fmt.Errorf("kinnotify: event ingestion answered HTTP %d", res.StatusCode)
	}
}

func (c *Client) endpoint() (string, error) {
	source := strings.ToLower(strings.TrimSpace(c.Source))
	if !sourcePattern.MatchString(source) {
		return "", fmt.Errorf("%w: source %q is not an app slug", ErrInvalid, c.Source)
	}
	u, err := url.Parse(strings.TrimRight(strings.TrimSpace(c.BaseURL), "/"))
	if err != nil || (u.Scheme != "https" && u.Scheme != "http") || u.Host == "" {
		return "", fmt.Errorf("%w: invalid Event Ingestion URL %q", ErrInvalid, c.BaseURL)
	}
	return u.String() + "/v1/webhooks/" + url.PathEscape(source), nil
}
