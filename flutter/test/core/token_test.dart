import 'package:flutter_test/flutter_test.dart';
import 'package:kin_workspace/kin_workspace.dart';

void main() {
  test('default template is hub-api', () {
    expect(kDefaultJwtTemplate, 'hub-api');
  });

  group('withTokenRetry', () {
    late List<bool> refreshFlags;
    late List<String?> sent;

    /// Getter that returns [tokens] in order and records each forceRefresh.
    TokenGetter getter(List<String?> tokens) {
      refreshFlags = [];
      sent = [];
      var i = 0;
      return ({bool forceRefresh = false}) async {
        refreshFlags.add(forceRefresh);
        return tokens[i++];
      };
    }

    Future<int> run(TokenGetter getToken, int Function(String?) status) =>
        withTokenRetry<int>(
          getToken: getToken,
          send: (token) async {
            sent.add(token);
            return status(token);
          },
          isUnauthorized: (code) => code == 401,
        );

    test('401 then fresh token resends once', () async {
      final result = await run(
        getter(['a', 'b']),
        (token) => token == 'a' ? 401 : 200,
      );
      expect(result, 200);
      expect(sent, ['a', 'b']);
      expect(refreshFlags, [false, true]);
    });

    test('401 with same token is returned as is', () async {
      final result = await run(getter(['a', 'a']), (_) => 401);
      expect(result, 401);
      expect(sent, ['a']);
    });

    test('no token sends without retry', () async {
      final result = await run(getter([null]), (_) => 401);
      expect(result, 401);
      expect(sent, [null]);
      expect(refreshFlags, [false]);
    });

    test('non-401 is not retried', () async {
      final result = await run(getter(['a']), (_) => 500);
      expect(result, 500);
      expect(sent, ['a']);
    });
  });
}
