/// Company settings from KiNex Workspace Hub that every app applies. The Hub
/// writes them to each person's Clerk `user.publicMetadata.org_settings`.
library;

import 'hub_profile.dart';

class OrgSettings {
  const OrgSettings({this.defaultLanguage, this.defaultTimeZone});

  factory OrgSettings.fromJson(Map<String, Object?> json) => OrgSettings(
    defaultLanguage: HubLocale.tryParse(json['defaultLanguage']),
    defaultTimeZone: json['defaultTimeZone'] as String?,
  );

  /// Language for people who chose none; null = not set.
  final HubLocale? defaultLanguage;

  /// IANA time zone for people who chose none; null = not set.
  final String? defaultTimeZone;
}

const OrgSettings emptyOrgSettings = OrgSettings();

/// Reads `org_settings` from Clerk `publicMetadata`; anything malformed counts
/// as not set.
OrgSettings parseOrgSettings(Object? publicMetadata) {
  if (publicMetadata is! Map) return emptyOrgSettings;
  final raw = publicMetadata['org_settings'];
  if (raw is! Map) return emptyOrgSettings;
  final timeZone = raw['default_time_zone'];
  final trimmedZone = timeZone is String ? timeZone.trim() : '';
  return OrgSettings(
    defaultLanguage: HubLocale.tryParse(raw['default_language']),
    defaultTimeZone: isKnownTimeZone(trimmedZone) ? trimmedZone : null,
  );
}

/// The person's own choices first; the organization's defaults fill the rest.
HubProfile withOrgDefaults(HubProfile profile, OrgSettings settings) =>
    HubProfile(
      displayName: profile.displayName,
      language: profile.language ?? settings.defaultLanguage,
      timeZone: profile.timeZone ?? settings.defaultTimeZone,
    );
