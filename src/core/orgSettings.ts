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
  /** The organization wants two-step verification at sign-in. */
  requireTwoFactor: boolean;
  /** Language for people who chose none; null = not set (use the browser's). */
  defaultLanguage: HubLocale | null;
  /** IANA time zone for people who chose none; null = not set (use the browser's). */
  defaultTimeZone: string | null;
}

export const EMPTY_ORG_SETTINGS: OrgSettings = {
  requireTwoFactor: false,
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
    requireTwoFactor: raw.require_two_factor === true,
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

/**
 * True when the organization requires two-step verification and this session has not
 * passed a second factor. Reads Clerk's `fva` session claim: `[firstFactorAgeMinutes,
 * secondFactorAgeMinutes]`, where -1 (or no claim) means no second factor yet.
 */
export function needsTwoStepVerification(
  settings: Pick<OrgSettings, "requireTwoFactor">,
  sessionClaims: unknown,
): boolean {
  if (!settings.requireTwoFactor) return false;
  const fva = isRecord(sessionClaims) ? sessionClaims.fva : undefined;
  if (!Array.isArray(fva) || typeof fva[1] !== "number") return true;
  return fva[1] < 0;
}
