import 'package:flutter_test/flutter_test.dart';
import 'package:kin_workspace/kin_workspace.dart';

import '../support/fixtures.dart';

void main() {
  group('parseHubProfile', () {
    for (final c in loadCases('hub_profile.json')) {
      test(c['name'] as String, () {
        expect(
          parseHubProfile(c['publicMetadata']).toJson(),
          c['expectedDart'] ?? c['expected'],
        );
      });
    }
  });

  group('preferredName', () {
    for (final c in loadCases('preferred_name.json')) {
      test(c['name'] as String, () {
        expect(
          preferredName(
            HubProfile(displayName: c['displayName'] as String?),
            c['fullName'] as String?,
            c['email'] as String?,
          ),
          c['expected'],
        );
      });
    }
  });

  group('resolveHubLocale', () {
    for (final c in loadCases('resolve_locale.json')) {
      test(c['name'] as String, () {
        expect(
          resolveHubLocale(
            HubLocale.tryParse(c['profileLanguage']),
            List<String>.from(c['deviceLanguages'] as List),
          ).name,
          c['expected'],
        );
      });
    }
  });

  group('isKnownTimeZone', () {
    test('accepts IANA-shaped names and UTC', () {
      expect(isKnownTimeZone('UTC'), isTrue);
      expect(isKnownTimeZone('Asia/Ho_Chi_Minh'), isTrue);
      expect(isKnownTimeZone('America/Argentina/Buenos_Aires'), isTrue);
    });

    test('rejects other shapes', () {
      expect(isKnownTimeZone(''), isFalse);
      expect(isKnownTimeZone('Asia'), isFalse);
      expect(isKnownTimeZone('Asia/ Tokyo'), isFalse);
    });
  });

  test('HubLocale.tryParse only accepts Hub languages', () {
    expect(HubLocale.tryParse('vi'), HubLocale.vi);
    expect(HubLocale.tryParse('fr'), isNull);
    expect(HubLocale.tryParse(null), isNull);
    expect(HubLocale.tryParse(1), isNull);
  });

  test('HubProfile JSON round trip', () {
    const profile = HubProfile(
      displayName: 'Lan',
      language: HubLocale.vi,
      timeZone: 'Asia/Tokyo',
    );
    expect(HubProfile.fromJson(profile.toJson()).toJson(), profile.toJson());
  });
}
