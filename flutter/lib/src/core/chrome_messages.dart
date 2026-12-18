/// Words every app's frame shares (header, account menu, app switcher), in each
/// Hub language, so apps without their own translations still follow the
/// person's language. Same text as the TS SDK (see the contract fixtures).
library;

import 'hub_profile.dart';

enum ChromeMessageKey {
  welcome,
  myProfile,
  accountMenu,
  signOut,
  switchApp,
  yourApps,
  appCurrent,
  appAvailable,
  appNoAccess,
  openHub,
  noAccess,
  askAdmin,
  notResponding,
  loading,
  search,
  settings,
  help,
}

const _messages = <HubLocale, Map<ChromeMessageKey, String>>{
  HubLocale.en: {
    ChromeMessageKey.welcome: 'Welcome back, {name}',
    ChromeMessageKey.myProfile: 'My profile',
    ChromeMessageKey.accountMenu: 'Account menu',
    ChromeMessageKey.signOut: 'Sign out',
    ChromeMessageKey.switchApp: 'Switch app',
    ChromeMessageKey.yourApps: 'Your applications',
    ChromeMessageKey.appCurrent: 'Current',
    ChromeMessageKey.appAvailable: 'Available',
    ChromeMessageKey.appNoAccess: 'No access',
    ChromeMessageKey.openHub: 'Open Workspace Hub',
    ChromeMessageKey.noAccess: 'You don\'t have access to this app',
    ChromeMessageKey.askAdmin: 'Ask your administrator for access.',
    ChromeMessageKey.notResponding: 'Not responding',
    ChromeMessageKey.loading: 'Loading',
    ChromeMessageKey.search: 'Search',
    ChromeMessageKey.settings: 'Settings',
    ChromeMessageKey.help: 'Help',
  },
  HubLocale.vi: {
    ChromeMessageKey.welcome: 'Chào mừng trở lại, {name}',
    ChromeMessageKey.myProfile: 'Hồ sơ của tôi',
    ChromeMessageKey.accountMenu: 'Menu tài khoản',
    ChromeMessageKey.signOut: 'Đăng xuất',
    ChromeMessageKey.switchApp: 'Chuyển ứng dụng',
    ChromeMessageKey.yourApps: 'Ứng dụng của bạn',
    ChromeMessageKey.appCurrent: 'Đang mở',
    ChromeMessageKey.appAvailable: 'Có quyền',
    ChromeMessageKey.appNoAccess: 'Chưa có quyền',
    ChromeMessageKey.openHub: 'Mở Workspace Hub',
    ChromeMessageKey.noAccess: 'Bạn không có quyền truy cập ứng dụng này',
    ChromeMessageKey.askAdmin: 'Hãy liên hệ quản trị viên để được cấp quyền.',
    ChromeMessageKey.notResponding: 'Không phản hồi',
    ChromeMessageKey.loading: 'Đang tải',
    ChromeMessageKey.search: 'Tìm kiếm',
    ChromeMessageKey.settings: 'Cài đặt',
    ChromeMessageKey.help: 'Trợ giúp',
  },
};

/// The shared frame text in [locale]; `{name}`-style placeholders are filled
/// from [values] and left as they are when no value is given.
String chromeText(
  HubLocale locale,
  ChromeMessageKey key, [
  Map<String, String> values = const {},
]) => _messages[locale]![key]!.replaceAllMapped(
  RegExp(r'\{(\w+)\}'),
  (match) => values[match[1]] ?? match[0]!,
);

/// All shared frame text in [locale], keyed by [ChromeMessageKey.name].
Map<String, String> chromeMessages(HubLocale locale) => {
  for (final entry in _messages[locale]!.entries) entry.key.name: entry.value,
};
