/**
 * The person's own profile choices from KiNex Workspace Hub: display name, language and
 * time zone. The Hub writes them to Clerk `user.publicMetadata.profile` and sends them in
 * `sync-user`. Apps show the display name in their header, avatar and greeting (lists keep
 * the real name), and use the language and time zone for their UI.
 */

/** Languages the Hub offers. */
export const HUB_LOCALES = ["en", "vi"] as const;
export type HubLocale = (typeof HUB_LOCALES)[number];
export const DEFAULT_HUB_LOCALE: HubLocale = "en";

/** Remembers the language per browser, so sign-in pages and first paint use it. */
export const HUB_LOCALE_COOKIE = "kinex_locale";
const COOKIE_MAX_AGE_SECONDS = 365 * 24 * 60 * 60;

export interface HubProfile {
  /** Name chosen for headers and greetings; null = not chosen (use the real name). */
  displayName: string | null;
  /** Chosen UI language; null = not chosen (use the browser's). */
  language: HubLocale | null;
  /** Chosen IANA time zone; null = not chosen (use the browser's). */
  timeZone: string | null;
}

export const EMPTY_HUB_PROFILE: HubProfile = {
  displayName: null,
  language: null,
  timeZone: null,
};

function isRecord(value: unknown): value is Record<string, unknown> {
  return typeof value === "object" && value !== null && !Array.isArray(value);
}

function trimmed(value: unknown): string | null {
  return typeof value === "string" && value.trim() ? value.trim() : null;
}

export function isHubLocale(value: unknown): value is HubLocale {
  return typeof value === "string" && (HUB_LOCALES as readonly string[]).includes(value);
}

/** True when the runtime knows this IANA time zone. */
export function isKnownTimeZone(value: string): boolean {
  try {
    new Intl.DateTimeFormat("en", { timeZone: value });
    return true;
  } catch {
    return false;
  }
}

/** Reads `profile` from Clerk `publicMetadata`; anything malformed counts as not chosen. */
export function parseHubProfile(publicMetadata: unknown): HubProfile {
  if (!isRecord(publicMetadata) || !isRecord(publicMetadata.profile)) return EMPTY_HUB_PROFILE;
  const raw = publicMetadata.profile;
  const timeZone = trimmed(raw.timeZone);
  return {
    displayName: trimmed(raw.displayName),
    language: isHubLocale(raw.language) ? raw.language : null,
    timeZone: timeZone && isKnownTimeZone(timeZone) ? timeZone : null,
  };
}

/** The name to greet a person by: their display name, else their real name, else email. */
export function preferredName(
  profile: Pick<HubProfile, "displayName">,
  fullName: string | null | undefined,
  email?: string | null,
): string {
  return profile.displayName ?? (trimmed(fullName) || trimmed(email) || "");
}

/** The language to show: the profile choice, else the remembered one, else the browser's. */
export function resolveHubLocale(
  profileLanguage: HubLocale | null,
  remembered: string | null,
  browserLanguages: readonly string[],
): HubLocale {
  if (profileLanguage) return profileLanguage;
  if (isHubLocale(remembered)) return remembered;
  for (const tag of browserLanguages) {
    const base = tag.toLowerCase().split("-")[0];
    if (isHubLocale(base)) return base;
  }
  return DEFAULT_HUB_LOCALE;
}

export function readLocaleCookie(cookie: string): string | null {
  const match = cookie.match(new RegExp(`(?:^|;\\s*)${HUB_LOCALE_COOKIE}=([^;]+)`));
  const value = match?.[1];
  return value ? decodeURIComponent(value) : null;
}

/** A `document.cookie` assignment remembering the language; `domain` shares it across apps. */
export function localeCookie(locale: HubLocale, domain?: string): string {
  const scope = domain ? `; domain=${domain}` : "";
  return `${HUB_LOCALE_COOKIE}=${locale}; path=/; max-age=${COOKIE_MAX_AGE_SECONDS}; samesite=lax${scope}`;
}
