/// The person's own profile choices from KiNex Workspace Hub: display name,
/// language and time zone. The Hub writes them to Clerk
/// `user.publicMetadata.profile`. Apps show the display name in their header
/// and greeting (lists keep the real name), and use the language and time zone
/// for their UI.
library;

/// Languages the Hub offers.
enum HubLocale {
  en,
  vi;

  /// The locale named by [value], or null when it is not a Hub language.
  static HubLocale? tryParse(Object? value) =>
      values.where((locale) => locale.name == value).firstOrNull;
}

const HubLocale defaultHubLocale = HubLocale.en;

/// The person's choices; a null field means "not chosen".
class HubProfile {
  const HubProfile({this.displayName, this.language, this.timeZone});

  factory HubProfile.fromJson(Map<String, Object?> json) => HubProfile(
    displayName: json['displayName'] as String?,
    language: HubLocale.tryParse(json['language']),
    timeZone: json['timeZone'] as String?,
  );

  /// Name chosen for headers and greetings; null = use the real name.
  final String? displayName;

  /// Chosen UI language; null = use the device's.
  final HubLocale? language;

  /// Chosen IANA time zone; null = use the device's.
  final String? timeZone;

  Map<String, Object?> toJson() => {
    'displayName': displayName,
    'language': language?.name,
    'timeZone': timeZone,
  };
}

const HubProfile emptyHubProfile = HubProfile();

/// A profile resolved for display: org defaults applied, name and locale final.
class HubProfileView {
  const HubProfileView({
    required this.profile,
    required this.name,
    required this.locale,
    this.timeZone,
  });

  final HubProfile profile;
  final String name;
  final HubLocale locale;
  final String? timeZone;
}

final _timeZoneShape = RegExp(r'^(UTC|[A-Za-z]+(?:/[A-Za-z0-9_+\-]+)+)$');

/// True when [value] looks like an IANA time zone (`UTC` or `Area/Location`).
/// Shape check only: Dart has no time zone database, so unknown names such as
/// `Mars/Base` pass; the TS SDK asks the runtime instead.
bool isKnownTimeZone(String value) => _timeZoneShape.hasMatch(value);

/// [value] trimmed, or null when it is not a string or is blank.
String? _trimmed(Object? value) {
  if (value is! String) return null;
  final text = value.trim();
  return text.isEmpty ? null : text;
}

/// Reads `profile` from Clerk `publicMetadata`; anything malformed counts as
/// not chosen.
HubProfile parseHubProfile(Object? publicMetadata) {
  if (publicMetadata is! Map) return emptyHubProfile;
  final raw = publicMetadata['profile'];
  if (raw is! Map) return emptyHubProfile;
  final timeZone = _trimmed(raw['timeZone']);
  return HubProfile(
    displayName: _trimmed(raw['displayName']),
    language: HubLocale.tryParse(raw['language']),
    timeZone: timeZone != null && isKnownTimeZone(timeZone) ? timeZone : null,
  );
}

/// The name to greet a person by: display name, else real name, else email.
String preferredName(HubProfile profile, String? fullName, String? email) =>
    profile.displayName ?? _trimmed(fullName) ?? _trimmed(email) ?? '';

/// The language to show: the profile choice, else the first supported device
/// language, else [defaultHubLocale].
HubLocale resolveHubLocale(
  HubLocale? profileLanguage,
  List<String> deviceLanguages,
) {
  if (profileLanguage != null) return profileLanguage;
  for (final tag in deviceLanguages) {
    final locale = HubLocale.tryParse(tag.toLowerCase().split('-').first);
    if (locale != null) return locale;
  }
  return defaultHubLocale;
}
