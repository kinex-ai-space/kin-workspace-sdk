import 'package:flutter_test/flutter_test.dart';
import 'package:kin_workspace/kin_workspace.dart';

import '../support/fixtures.dart';

void main() {
  group('parseAccountIssue', () {
    for (final c in loadCases('account_issue.json')) {
      test(c['name'] as String, () {
        final issue = parseAccountIssue(c['body']);
        expect(
          issue == null
              ? null
              : {'reason': issue.reason.wire, 'email': issue.email},
          c['expected'],
        );
      });
    }
  });
}
