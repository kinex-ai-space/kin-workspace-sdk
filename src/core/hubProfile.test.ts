import { describe, expect, it } from "vitest";
import { chromeMessages, chromeText } from "./chromeMessages";
import {
  localeCookie,
  parseHubProfile,
  preferredName,
  readLocaleCookie,
  resolveHubLocale,
} from "./hubProfile";

describe("parseHubProfile", () => {
  it("reads the profile the Hub writes", () => {
    expect(
      parseHubProfile({
        allowed_apps: [],
        profile: { displayName: " Bin ", language: "vi", timeZone: "Asia/Ho_Chi_Minh" },
      }),
    ).toEqual({ displayName: "Bin", language: "vi", timeZone: "Asia/Ho_Chi_Minh" });
  });

  it("treats missing or malformed values as not chosen", () => {
    expect(parseHubProfile(null)).toEqual({ displayName: null, language: null, timeZone: null });
    expect(
      parseHubProfile({ profile: { displayName: "", language: "fr", timeZone: "Mars/Base" } }),
    ).toEqual({ displayName: null, language: null, timeZone: null });
  });
});

describe("preferredName", () => {
  it("prefers the display name, then the real name, then the email", () => {
    expect(preferredName({ displayName: "Bin" }, "Nguyen An", "a@b.c")).toBe("Bin");
    expect(preferredName({ displayName: null }, "Nguyen An", "a@b.c")).toBe("Nguyen An");
    expect(preferredName({ displayName: null }, " ", "a@b.c")).toBe("a@b.c");
  });
});

describe("resolveHubLocale", () => {
  it("prefers the profile, then the cookie, then the browser, then English", () => {
    expect(resolveHubLocale("vi", "en", ["en-US"])).toBe("vi");
    expect(resolveHubLocale(null, "vi", ["en-US"])).toBe("vi");
    expect(resolveHubLocale(null, null, ["vi-VN"])).toBe("vi");
    expect(resolveHubLocale(null, "fr", ["fr-FR"])).toBe("en");
  });
});

describe("locale cookie", () => {
  it("reads back what it writes and can be shared across a domain", () => {
    const cookie = localeCookie("vi", ".kinex.ai");
    expect(cookie).toContain("domain=.kinex.ai");
    expect(readLocaleCookie(`a=1; ${cookie.split(";")[0]}`)).toBe("vi");
  });
});

describe("chrome messages", () => {
  it("fills placeholders and has every key in every language", () => {
    expect(chromeText("vi", "welcome", { name: "Bin" })).toBe("Chào mừng trở lại, Bin");
    expect(Object.keys(chromeMessages("vi")).sort()).toEqual(
      Object.keys(chromeMessages("en")).sort(),
    );
  });
});
