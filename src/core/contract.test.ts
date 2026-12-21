// @vitest-environment node
import { readFileSync } from "node:fs";
import { describe, expect, it } from "vitest";
import { parseAccountIssue } from "./accountIssue";
import {
  appSwitcherItems,
  hasAccessToCurrentApp,
  parseAllowedApps,
  parseOriginAliases,
} from "./allowedApps";
import { chromeMessages } from "./chromeMessages";
import { parseHubProfile, preferredName, resolveHubLocale } from "./hubProfile";
import { parseOrgSettings, withOrgDefaults } from "./orgSettings";

// Shared with the Dart port: both sides must pass the same fixtures.
// `any` on purpose: fixtures are untyped JSON and `it.each` needs a row type it can spread.
function load(file: string): any[] {
  const url = new URL(`../../contract/fixtures/${file}`, import.meta.url);
  return JSON.parse(readFileSync(url, "utf8"));
}

describe("allowed_apps", () => {
  it.each(load("allowed_apps.json"))("$name", (c) => {
    expect(parseAllowedApps(c.publicMetadata)).toEqual(c.expected);
  });
});

describe("app_switcher", () => {
  it.each(load("app_switcher.json"))("$name", (c) => {
    const apps = parseAllowedApps(c.publicMetadata);
    const opts = { currentOrigin: c.currentOrigin, originAliases: c.originAliases };
    expect(
      appSwitcherItems(apps, opts).map(({ id, status, href }) => ({ id, status, href })),
    ).toEqual(c.expectedItems);
    expect(hasAccessToCurrentApp(apps, opts)).toBe(c.expectedHasAccess);
  });
});

describe("origin_aliases", () => {
  it.each(load("origin_aliases.json"))("$name", (c) => {
    expect(parseOriginAliases(c.raw)).toEqual(c.expected);
  });
});

describe("hub_profile", () => {
  it.each(load("hub_profile.json"))("$name", (c) => {
    expect(parseHubProfile(c.publicMetadata)).toEqual(c.expected);
  });
});

describe("preferred_name", () => {
  it.each(load("preferred_name.json"))("$name", (c) => {
    expect(preferredName({ displayName: c.displayName }, c.fullName, c.email)).toBe(c.expected);
  });
});

describe("org_settings", () => {
  it.each(load("org_settings.json"))("$name", (c) => {
    const { defaultLanguage, defaultTimeZone } = parseOrgSettings(c.publicMetadata);
    expect({ defaultLanguage, defaultTimeZone }).toEqual(c.expected);
  });
});

describe("with_org_defaults", () => {
  it.each(load("with_org_defaults.json"))("$name", (c) => {
    expect(withOrgDefaults(c.profile, { requireTwoFactor: false, ...c.settings })).toEqual(
      c.expected,
    );
  });
});

describe("resolve_locale", () => {
  it.each(load("resolve_locale.json"))("$name", (c) => {
    expect(resolveHubLocale(c.profileLanguage, null, c.deviceLanguages)).toBe(c.expected);
  });
});

describe("account_issue", () => {
  it.each(load("account_issue.json"))("$name", (c) => {
    expect(parseAccountIssue(c.body)).toEqual(c.expected);
  });
});

describe("chrome_messages", () => {
  const messages = load("chrome_messages.json") as unknown as Record<string, Record<string, string>>;
  it.each(["en", "vi"] as const)("%s", (locale) => {
    expect(chromeMessages(locale)).toEqual(messages[locale]);
  });
});
