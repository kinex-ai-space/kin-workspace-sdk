import { useEffect, useMemo, useRef } from "react";
import {
  type HubLocale,
  type HubProfile,
  localeCookie,
  parseHubProfile,
  preferredName,
  readLocaleCookie,
  resolveHubLocale,
} from "../core/hubProfile";
import { useOptionalWorkspaceContext } from "./WorkspaceProvider";

export interface HubProfileView {
  /** What the person chose on their Hub profile (null fields = not chosen). */
  profile: HubProfile;
  /** Name for the header, avatar and greeting: display name, else real name, else email. */
  name: string;
  /** Language to show the app in. */
  locale: HubLocale;
  /** Time zone for dates; undefined = the browser's own. */
  timeZone: string | undefined;
}

function browserLanguages(): readonly string[] {
  return typeof navigator === "undefined" ? [] : navigator.languages;
}

function rememberedLocale(): string | null {
  return typeof document === "undefined" ? null : readLocaleCookie(document.cookie);
}

/**
 * The signed-in person's Hub profile. It follows changes made in the Hub once the Clerk
 * user is re-read; mount `useLiveUserRefresh` (or call `session.reloadUser`) for that.
 * Outside `<WorkspaceProvider>` (an app's non-Clerk sign-in mode) nothing is chosen and
 * `name` is empty, so the app keeps showing its own user name.
 */
export function useHubProfile(): HubProfileView {
  const session = useOptionalWorkspaceContext()?.session;
  const publicMetadata = session?.publicMetadata ?? null;
  const fullName = session?.fullName ?? null;
  const primaryEmail = session?.primaryEmail ?? null;
  return useMemo(() => {
    const profile = parseHubProfile(publicMetadata);
    return {
      profile,
      name: preferredName(profile, fullName, primaryEmail),
      locale: resolveHubLocale(profile.language, rememberedLocale(), browserLanguages()),
      timeZone: profile.timeZone ?? undefined,
    };
  }, [publicMetadata, fullName, primaryEmail]);
}

/**
 * Keeps the app's i18n library on the person's language: calls `onChange` with the locale
 * now and whenever it changes (e.g. `i18n.changeLanguage`), sets `<html lang>`, and
 * remembers it in a cookie (`cookieDomain` shares it across apps, e.g. ".kinex.ai").
 */
export function useHubLocale(
  onChange?: (locale: HubLocale) => void,
  options: { cookieDomain?: string } = {},
): HubLocale {
  const { locale } = useHubProfile();
  const onChangeRef = useRef(onChange);
  onChangeRef.current = onChange;
  const { cookieDomain } = options;

  useEffect(() => {
    document.documentElement.lang = locale;
    document.cookie = localeCookie(locale, cookieDomain);
    onChangeRef.current?.(locale);
  }, [locale, cookieDomain]);

  return locale;
}
