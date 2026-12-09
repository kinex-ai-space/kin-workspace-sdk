import { describe, expect, it } from "vitest";
import {
  EMPTY_ORG_SETTINGS,
  parseOrgSettings,
  withOrgDefaults,
} from "./orgSettings";

const written = {
  allowed_apps: [],
  org_settings: {
    default_language: "vi",
    default_time_zone: "Asia/Ho_Chi_Minh",
  },
};

describe("parseOrgSettings", () => {
  it("reads the settings the Hub writes", () => {
    expect(parseOrgSettings(written)).toEqual({
      defaultLanguage: "vi",
      defaultTimeZone: "Asia/Ho_Chi_Minh",
    });
  });

  it("treats missing or malformed values as not set", () => {
    expect(parseOrgSettings(null)).toEqual(EMPTY_ORG_SETTINGS);
    expect(parseOrgSettings({ org_settings: null })).toEqual(
      EMPTY_ORG_SETTINGS,
    );
    expect(
      parseOrgSettings({
        org_settings: {
          default_language: "fr",
          default_time_zone: "Mars/Base",
        },
      }),
    ).toEqual(EMPTY_ORG_SETTINGS);
  });
});

describe("withOrgDefaults", () => {
  it("keeps the person's choices and fills the rest from the organization", () => {
    const settings = parseOrgSettings(written);
    expect(
      withOrgDefaults(
        { displayName: "Bin", language: "en", timeZone: null },
        settings,
      ),
    ).toEqual({
      displayName: "Bin",
      language: "en",
      timeZone: "Asia/Ho_Chi_Minh",
    });
  });
});
