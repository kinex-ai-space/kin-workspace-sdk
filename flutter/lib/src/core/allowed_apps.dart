/// `allowed_apps`: the apps KiNex Workspace Hub grants a user, pushed into Clerk
/// `user.publicMetadata`. The Hub writes `allowed_apps` (snake_case); `allowedApps`
/// is read too for older writers. Only publicMetadata is trusted: unsafeMetadata is
/// user-editable and session claims may be stale.
library;

/// One entry of `allowed_apps`. `access: false` = listed (visible) but not granted.
class WorkspaceAllowedApp {
  const WorkspaceAllowedApp({
    required this.id,
    required this.name,
    required this.slug,
    required this.baseUrl,
    required this.access,
    this.color,
    this.description,
    this.iconUrl,
  });

  final String id;
  final String name;

  /// Lower-cased Hub slug; free text set by admins, so never used to match the
  /// current app.
  final String slug;
  final String baseUrl;
  final bool access;
  final String? color;
  final String? description;

  /// Absolute http(s) URL of the app icon, or null when unset or not http(s).
  final String? iconUrl;

  Map<String, Object?> toJson() => {
    'id': id,
    'name': name,
    'slug': slug,
    'baseUrl': baseUrl,
    'access': access,
    'color': color,
    'description': description,
    'iconUrl': iconUrl,
  };
}

/// Which origins count as "this app".
class CurrentAppOptions {
  const CurrentAppOptions({
    required this.currentOrigin,
    this.originAliases = const [],
  });

  /// Origin of the running app.
  final String currentOrigin;

  /// Extra URLs whose origins also count as this app: for local dev, where the
  /// app runs on `http://localhost:PORT` but the Hub knows its deployed baseUrl.
  final List<String> originAliases;

  Set<String> get _origins => {
    for (final url in [currentOrigin, ...originAliases]) ?originOf(url),
  };
}

const _listKeys = ['allowed_apps', 'allowedApps'];
const _defaultPorts = {'http': 80, 'https': 443};

/// First non-blank string among [values], trimmed; null when there is none.
String? _readString(List<Object?> values) {
  for (final value in values) {
    if (value is String && value.trim().isNotEmpty) return value.trim();
  }
  return null;
}

/// First non-blank string among [values] that is an absolute http(s) URL.
String? _readHttpUrl(List<Object?> values) {
  final url = _readString(values);
  final uri = url == null ? null : Uri.tryParse(url);
  return uri != null &&
          uri.hasAuthority &&
          _defaultPorts.containsKey(uri.scheme.toLowerCase())
      ? url
      : null;
}

/// Lower-cased `scheme://host[:port]` of an http(s) URL, or null when [url] is
/// not an absolute http(s) URL with a host. Default ports are dropped.
String? originOf(String? url) {
  final uri = url == null ? null : Uri.tryParse(url);
  if (uri == null || uri.host.isEmpty) return null;
  final scheme = uri.scheme.toLowerCase();
  final defaultPort = _defaultPorts[scheme];
  if (defaultPort == null) return null;
  final host = uri.host.toLowerCase();
  final bracketed = host.contains(':') ? '[$host]' : host;
  final port = uri.hasPort && uri.port != defaultPort ? ':${uri.port}' : '';
  return '$scheme://$bracketed$port';
}

WorkspaceAllowedApp? _toAllowedApp(Object? raw, int index) {
  if (raw is! Map) return null;
  final baseUrl = _readString([raw['baseUrl'], raw['base_url'], raw['url']]);
  if (baseUrl == null || originOf(baseUrl) == null) return null;
  final slug = (_readString([raw['slug'], raw['key']]) ?? '').toLowerCase();
  final access = raw['access'];
  return WorkspaceAllowedApp(
    id:
        _readString([raw['id'], raw['appId'], raw['app_id']]) ??
        '${slug.isEmpty ? 'app' : slug}:$index',
    name:
        _readString([raw['name'], raw['label']]) ??
        (slug.isEmpty ? baseUrl : slug),
    slug: slug,
    baseUrl: baseUrl,
    access: access is bool ? access : true,
    color: _readString([raw['color']]),
    description: _readString([raw['description']]),
    iconUrl: _readHttpUrl([raw['iconUrl'], raw['icon_url']]),
  );
}

/// Parses `allowed_apps` from Clerk `publicMetadata`. Malformed entries and entries
/// without an absolute `baseUrl` are dropped; duplicates (same id) keep the first.
List<WorkspaceAllowedApp> parseAllowedApps(Object? publicMetadata) {
  if (publicMetadata is! Map) return [];
  final list = _listKeys
      .map((key) => publicMetadata[key])
      .firstWhere((value) => value is List, orElse: () => null);
  if (list is! List) return [];
  final apps = <String, WorkspaceAllowedApp>{};
  for (final (index, raw) in list.indexed) {
    final app = _toAllowedApp(raw, index);
    if (app != null) apps.putIfAbsent(app.id, () => app);
  }
  return apps.values.toList();
}

/// True when the app's `baseUrl` is this app (the current origin or one of its
/// aliases).
bool isCurrentApp(WorkspaceAllowedApp app, CurrentAppOptions options) =>
    options._origins.contains(originOf(app.baseUrl));

/// True when the Hub grants an app hosted at the current origin.
bool hasAccessToCurrentApp(
  List<WorkspaceAllowedApp> apps,
  CurrentAppOptions options,
) => apps.any((app) => app.access && isCurrentApp(app, options));

/// How an app shows in an app switcher.
enum AppSwitcherStatus {
  /// The app the user is in now.
  current('current'),

  /// Granted; links to the app.
  available('available'),

  /// Listed by the Hub but not granted.
  noAccess('no_access');

  const AppSwitcherStatus(this.wire);

  /// Value shared with the TS SDK and the contract fixtures.
  final String wire;
}

class AppSwitcherItem {
  const AppSwitcherItem({required this.app, required this.status, this.href});

  final WorkspaceAllowedApp app;
  final AppSwitcherStatus status;

  /// Where the tile links, or null when it must not navigate (current / no access).
  final String? href;
}

/// Apps in switcher order (as the Hub sent them) with their status and link.
List<AppSwitcherItem> appSwitcherItems(
  List<WorkspaceAllowedApp> apps,
  CurrentAppOptions options,
) => [
  for (final app in apps)
    switch (isCurrentApp(app, options)) {
      true => AppSwitcherItem(app: app, status: AppSwitcherStatus.current),
      false when app.access => AppSwitcherItem(
        app: app,
        status: AppSwitcherStatus.available,
        href: app.baseUrl,
      ),
      false => AppSwitcherItem(app: app, status: AppSwitcherStatus.noAccess),
    },
];

/// Origin aliases from a comma-separated value (e.g. an env/dart-define setting).
List<String> parseOriginAliases(String? raw) => [
  for (final value in (raw ?? '').split(','))
    if (originOf(value.trim()) != null) value.trim(),
];
