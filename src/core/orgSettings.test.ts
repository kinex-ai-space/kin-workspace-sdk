import { describe, expect, it } from "vitest";
import {
  EMPTY_ORG_SETTINGS,
  needsTwoStepVerification,
  parseOrgSettings,
  withOrgDefaults,
} from "./orgSettings";

const written = {
  allowed_apps: [],
  org_settings: {
    require_two_factor: true,
    default_language: "vi",
    default_time_zone: "Asia/Ho_Chi_Minh",
  },
};

describe("parseOrgSettings", () => {
  it("reads the settings the Hub writes", () => {
    expect(parseOrgSettings(written)).toEqual({
      requireTwoFactor: true,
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
          require_two_factor: "yes",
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

describe("needsTwoStepVerification", () => {
  const required = { requireTwoFactor: true };

  it("never asks when the organization does not require it", () => {
    expect(
      needsTwoStepVerification({ requireTwoFactor: false }, { fva: [1, -1] }),
    ).toBe(false);
  });

  it("asks when the session has no second factor", () => {
    expect(needsTwoStepVerification(required, { fva: [3, -1] })).toBe(true);
    expect(needsTwoStepVerification(required, {})).toBe(true);
  });

  it("lets a session that passed a second factor through", () => {
    expect(needsTwoStepVerification(required, { fva: [3, 3] })).toBe(false);
  });
});
