import 'package:flutter_test/flutter_test.dart';
import 'package:kin_workspace/kin_workspace.dart';

import '../support/fixtures.dart';

void main() {
  group('parseAllowedApps', () {
    for (final c in loadCases('allowed_apps.json')) {
      test(c['name'] as String, () {
        expect(
          parseAllowedApps(c['publicMetadata']).map((a) => a.toJson()).toList(),
          c['expected'],
        );
      });
    }
  });

  group('app switcher', () {
    for (final c in loadCases('app_switcher.json')) {
      final apps = parseAllowedApps(c['publicMetadata']);
      final options = CurrentAppOptions(
        currentOrigin: c['currentOrigin'] as String,
        originAliases: (c['originAliases'] as List).cast<String>(),
      );

      test('${c['name']}: items', () {
        expect(
          appSwitcherItems(apps, options)
              .map(
                (i) => {
                  'id': i.app.id,
                  'status': i.status.wire,
                  'href': i.href,
                },
              )
              .toList(),
          c['expectedItems'],
        );
      });

      test('${c['name']}: access', () {
        expect(hasAccessToCurrentApp(apps, options), c['expectedHasAccess']);
      });
    }
  });

  group('parseOriginAliases', () {
    for (final c in loadCases('origin_aliases.json')) {
      test(c['name'] as String, () {
        expect(parseOriginAliases(c['raw'] as String?), c['expected']);
      });
    }
  });

  group('originOf', () {
    test('lower-cases and drops default ports', () {
      expect(
        originOf('HTTPS://Chat.Example.com:443/x?y=1'),
        'https://chat.example.com',
      );
      expect(originOf('http://localhost:5173/a'), 'http://localhost:5173');
      expect(originOf('http://a.com:80'), 'http://a.com');
    });

    test('rejects non-http(s) and hostless values', () {
      expect(originOf(null), isNull);
      expect(originOf('/relative'), isNull);
      expect(originOf('ftp://a.com'), isNull);
      expect(originOf('https://'), isNull);
    });
  });
}
