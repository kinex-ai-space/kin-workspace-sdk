package orgsettings

import "testing"

func TestFromPublicMetadataReadsWhatTheHubWrites(t *testing.T) {
	got := FromPublicMetadata([]byte(`{"allowed_apps":[],"org_settings":{"require_two_factor":true,"default_language":"vi","default_time_zone":"Asia/Ho_Chi_Minh"}}`))
	want := Settings{RequireTwoFactor: true, DefaultLanguage: "vi", DefaultTimeZone: "Asia/Ho_Chi_Minh"}
	if got != want {
		t.Fatalf("got %+v, want %+v", got, want)
	}
}

func TestMalformedValuesCountAsNotSet(t *testing.T) {
	cases := []string{
		`null`,
		`{"org_settings":null}`,
		`{"org_settings":{"require_two_factor":"yes","default_language":"fr","default_time_zone":"Mars/Base"}}`,
	}
	for _, doc := range cases {
		if got := FromPublicMetadata([]byte(doc)); got != (Settings{}) {
			t.Errorf("%s: got %+v, want zero settings", doc, got)
		}
	}
}

func TestNeedsTwoStepVerification(t *testing.T) {
	required := Settings{RequireTwoFactor: true}
	if (Settings{}).NeedsTwoStepVerification([]int{1, -1}) {
		t.Error("asked although the organization does not require it")
	}
	if !required.NeedsTwoStepVerification([]int{3, -1}) || !required.NeedsTwoStepVerification(nil) {
		t.Error("let a session without a second factor through")
	}
	if required.NeedsTwoStepVerification([]int{3, 3}) {
		t.Error("asked a session that passed a second factor")
	}
}
