/**
 * Company settings from KiNex Workspace Hub that every app applies. The Hub writes them to
 * each person's Clerk `user.publicMetadata.org_settings` (from their organization) and
 * re-pushes everyone when an admin changes them.
 */
import {
  type HubLocale,
  type HubProfile,
  isHubLocale,
  isKnownTimeZone,
} from "./hubProfile";

export interface OrgSettings {
  /** Language for people who chose none; null = not set (use the browser's). */
  defaultLanguage: HubLocale | null;
  /** IANA time zone for people who chose none; null = not set (use the browser's). */
  defaultTimeZone: string | null;
}

export const EMPTY_ORG_SETTINGS: OrgSettings = {
  defaultLanguage: null,
  defaultTimeZone: null,
};

function isRecord(value: unknown): value is Record<string, unknown> {
  return typeof value === "object" && value !== null && !Array.isArray(value);
}

/** Reads `org_settings` from Clerk `publicMetadata`; anything malformed counts as not set. */
export function parseOrgSettings(publicMetadata: unknown): OrgSettings {
  if (!isRecord(publicMetadata) || !isRecord(publicMetadata.org_settings)) {
    return EMPTY_ORG_SETTINGS;
  }
  const raw = publicMetadata.org_settings;
  const timeZone =
    typeof raw.default_time_zone === "string"
      ? raw.default_time_zone.trim()
      : "";
  return {
    defaultLanguage: isHubLocale(raw.default_language)
      ? raw.default_language
      : null,
    defaultTimeZone: timeZone && isKnownTimeZone(timeZone) ? timeZone : null,
  };
}

/** The person's own choices first; the organization's defaults fill what they left unset. */
export function withOrgDefaults(
  profile: HubProfile,
  settings: OrgSettings,
): HubProfile {
  return {
    displayName: profile.displayName,
    language: profile.language ?? settings.defaultLanguage,
    timeZone: profile.timeZone ?? settings.defaultTimeZone,
  };
}
