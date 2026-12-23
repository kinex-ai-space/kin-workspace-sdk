package kinnotify

import (
	"encoding/json"
	"fmt"
	"time"
)

// Envelope is how Event Ingestion wraps what an app sent before it publishes it to Kafka.
type Envelope struct {
	ID             string          `json:"id"`
	SchemaVersion  string          `json:"schema_version"`
	Source         string          `json:"source"`
	Type           string          `json:"type"`
	IdempotencyKey string          `json:"idempotency_key"`
	OccurredAt     time.Time       `json:"occurred_at"`
	ReceivedAt     time.Time       `json:"received_at"`
	TraceID        string          `json:"trace_id"`
	ContentType    string          `json:"content_type"`
	Payload        json.RawMessage `json:"payload"`
}

// Decode reads one Kafka message of topic [EventType]: the envelope and its notification,
// validated. An error wraps [ErrInvalid]; such a message never becomes valid, so a
// consumer should set it aside (dead letter) and go on.
func Decode(message []byte) (Envelope, Notification, error) {
	var env Envelope
	if err := json.Unmarshal(message, &env); err != nil {
		return Envelope{}, Notification{}, fmt.Errorf("%w: envelope: %v", ErrInvalid, err)
	}
	if env.Type != EventType {
		return env, Notification{}, fmt.Errorf("%w: event type %q is not %q", ErrInvalid, env.Type, EventType)
	}
	if !sourcePattern.MatchString(env.Source) {
		return env, Notification{}, fmt.Errorf("%w: source %q is not an app slug", ErrInvalid, env.Source)
	}
	var n Notification
	if err := json.Unmarshal(env.Payload, &n); err != nil {
		return env, Notification{}, fmt.Errorf("%w: payload: %v", ErrInvalid, err)
	}
	if err := n.Validate(); err != nil {
		return env, Notification{}, err
	}
	return env, n, nil
}

// Key is the idempotency key a receiver stores to drop repeats: the one the sender set,
// else the one this package would have set.
func (e Envelope) Key(n Notification) string {
	if e.IdempotencyKey != "" {
		return e.IdempotencyKey
	}
	return n.IdempotencyKey(e.Source)
}
