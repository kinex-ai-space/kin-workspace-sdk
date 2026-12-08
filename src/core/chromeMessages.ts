import type { HubLocale } from "./hubProfile";

/**
 * Words every app's frame shares (header, account menu, app switcher), in each Hub
 * language, so apps without their own translations still follow the person's language.
 */
const CHROME_MESSAGES = {
  en: {
    welcome: "Welcome back, {name}",
    myProfile: "My profile",
    accountMenu: "Account menu",
    signOut: "Sign out",
    switchApp: "Switch app",
    yourApps: "Your applications",
    appCurrent: "Current",
    appAvailable: "Available",
    appNoAccess: "No access",
    openHub: "Open Workspace Hub",
    noAccess: "You don't have access to this app",
    askAdmin: "Ask your administrator for access.",
    notResponding: "Not responding",
    loading: "Loading",
    search: "Search",
    settings: "Settings",
    help: "Help",
  },
  vi: {
    welcome: "Chào mừng trở lại, {name}",
    myProfile: "Hồ sơ của tôi",
    accountMenu: "Menu tài khoản",
    signOut: "Đăng xuất",
    switchApp: "Chuyển ứng dụng",
    yourApps: "Ứng dụng của bạn",
    appCurrent: "Đang mở",
    appAvailable: "Có quyền",
    appNoAccess: "Chưa có quyền",
    openHub: "Mở Workspace Hub",
    noAccess: "Bạn không có quyền truy cập ứng dụng này",
    askAdmin: "Hãy liên hệ quản trị viên để được cấp quyền.",
    notResponding: "Không phản hồi",
    loading: "Đang tải",
    search: "Tìm kiếm",
    settings: "Cài đặt",
    help: "Trợ giúp",
  },
} as const satisfies Record<HubLocale, Record<string, string>>;

export type ChromeMessageKey = keyof (typeof CHROME_MESSAGES)["en"];

/** The shared frame text in `locale`; `{name}`-style placeholders are filled from `values`. */
export function chromeText(
  locale: HubLocale,
  key: ChromeMessageKey,
  values: Record<string, string> = {},
): string {
  return CHROME_MESSAGES[locale][key].replace(
    /\{(\w+)\}/g,
    (match, name: string) => values[name] ?? match,
  );
}

/** All shared frame text in `locale`, e.g. to merge into an app's own i18n resources. */
export function chromeMessages(locale: HubLocale): Record<ChromeMessageKey, string> {
  return { ...CHROME_MESSAGES[locale] };
}
