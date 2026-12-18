import 'package:flutter_test/flutter_test.dart';
import 'package:kin_workspace/kin_workspace.dart';

import '../support/fixtures.dart';

void main() {
  final fixture = loadObject('chrome_messages.json');

  for (final locale in HubLocale.values) {
    test('chromeMessages(${locale.name}) matches the shared fixture', () {
      expect(chromeMessages(locale), fixture[locale.name]);
    });
  }

  test('chromeText fills placeholders and keeps unknown ones', () {
    expect(
      chromeText(HubLocale.en, ChromeMessageKey.welcome, {'name': 'An'}),
      'Welcome back, An',
    );
    expect(
      chromeText(HubLocale.en, ChromeMessageKey.welcome),
      'Welcome back, {name}',
    );
  });
}
