// Package orgsettings reads the company settings KiNex Workspace Hub shares with every app.
// The Hub writes them to each person's Clerk `public_metadata.org_settings`; an app's
// backend gets them as the `org_settings` claim of the `hub-api` JWT template.
package orgsettings

import (
	"encoding/json"
	"strings"
	"time"
)

// Settings are the organization's settings for one person. The zero value means "not set".
type Settings struct {
	// RequireTwoFactor: the organization wants two-step verification at sign-in.
	RequireTwoFactor bool
	// DefaultLanguage ("en" or "vi") for people who chose none; "" = not set.
	DefaultLanguage string
	// DefaultTimeZone (IANA) for people who chose none; "" = not set.
	DefaultTimeZone string
}

type wire struct {
	RequireTwoFactor json.RawMessage `json:"require_two_factor"`
	DefaultLanguage  json.RawMessage `json:"default_language"`
	DefaultTimeZone  json.RawMessage `json:"default_time_zone"`
}

var languages = map[string]bool{"en": true, "vi": true}

// UnmarshalJSON reads the Hub's snake_case object. Malformed values count as not set and
// never fail the decode, so a bad claim cannot break token parsing.
func (s *Settings) UnmarshalJSON(data []byte) error {
	*s = Settings{}
	var raw wire
	if err := json.Unmarshal(data, &raw); err != nil {
		return nil
	}
	var required bool
	if json.Unmarshal(raw.RequireTwoFactor, &required) == nil {
		s.RequireTwoFactor = required
	}
	var language string
	if json.Unmarshal(raw.DefaultLanguage, &language) == nil && languages[language] {
		s.DefaultLanguage = language
	}
	var zone string
	if json.Unmarshal(raw.DefaultTimeZone, &zone) == nil {
		zone = strings.TrimSpace(zone)
		if _, err := time.LoadLocation(zone); zone != "" && err == nil {
			s.DefaultTimeZone = zone
		}
	}
	return nil
}

// FromPublicMetadata reads `org_settings` from a Clerk `public_metadata` JSON document.
func FromPublicMetadata(publicMetadata []byte) Settings {
	var doc struct {
		OrgSettings Settings `json:"org_settings"`
	}
	_ = json.Unmarshal(publicMetadata, &doc)
	return doc.OrgSettings
}

// NeedsTwoStepVerification is true when the organization requires two-step verification
// and the session has not passed a second factor. fva is Clerk's session claim
// [firstFactorAgeMinutes, secondFactorAgeMinutes]; -1 or a missing claim means none yet.
func (s Settings) NeedsTwoStepVerification(fva []int) bool {
	if !s.RequireTwoFactor {
		return false
	}
	return len(fva) < 2 || fva[1] < 0
}
