import 'package:flutter_test/flutter_test.dart';
import 'package:kin_workspace/kin_workspace.dart';

import '../support/fixtures.dart';

void main() {
  group('parseOrgSettings', () {
    for (final c in loadCases('org_settings.json')) {
      test(c['name'] as String, () {
        final s = parseOrgSettings(c['publicMetadata']);
        expect({
          'defaultLanguage': s.defaultLanguage?.name,
          'defaultTimeZone': s.defaultTimeZone,
        }, c['expectedDart'] ?? c['expected']);
      });
    }
  });

  group('withOrgDefaults', () {
    for (final c in loadCases('with_org_defaults.json')) {
      test(c['name'] as String, () {
        expect(
          withOrgDefaults(
            HubProfile.fromJson(c['profile'] as Map<String, Object?>),
            OrgSettings.fromJson(c['settings'] as Map<String, Object?>),
          ).toJson(),
          c['expected'],
        );
      });
    }
  });
}
