package orgsettings

import "testing"

func TestFromPublicMetadataReadsWhatTheHubWrites(t *testing.T) {
	got := FromPublicMetadata([]byte(`{"allowed_apps":[],"org_settings":{"default_language":"vi","default_time_zone":"Asia/Ho_Chi_Minh"}}`))
	want := Settings{DefaultLanguage: "vi", DefaultTimeZone: "Asia/Ho_Chi_Minh"}
	if got != want {
		t.Fatalf("got %+v, want %+v", got, want)
	}
}

func TestMalformedValuesCountAsNotSet(t *testing.T) {
	cases := []string{
		`null`,
		`{"org_settings":null}`,
		`{"org_settings":{"default_language":"fr","default_time_zone":"Mars/Base"}}`,
	}
	for _, doc := range cases {
		if got := FromPublicMetadata([]byte(doc)); got != (Settings{}) {
			t.Errorf("%s: got %+v, want zero settings", doc, got)
		}
	}
}
