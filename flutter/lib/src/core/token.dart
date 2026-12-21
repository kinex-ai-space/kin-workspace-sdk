/// Bearer tokens for app APIs and the one-shot 401 retry. HTTP-client independent:
/// the caller supplies `send`. Tokens are never logged or put in error messages.
library;

/// The JWT template the Hub's apps verify (`email` claim included).
const String kDefaultJwtTemplate = 'hub-api';

/// Gets a bearer token; `forceRefresh` asks Clerk for a newly minted one (after a
/// 401). Returns null when signed out or when no token can be minted.
typedef TokenGetter = Future<String?> Function({bool forceRefresh});

/// Sends a request with the current token and, on a 401, retries once with a freshly
/// minted token (a cached token can expire between mint and use). Without a token the
/// request is sent as-is; if the fresh token is missing or unchanged, the 401 is
/// returned. [send] must be safe to call twice (re-sendable body).
Future<R> withTokenRetry<R>({
  required TokenGetter getToken,
  required Future<R> Function(String? token) send,
  required bool Function(R response) isUnauthorized,
}) async {
  final token = await getToken();
  final response = await send(token);
  if (token == null || !isUnauthorized(response)) return response;
  final fresh = await getToken(forceRefresh: true);
  if (fresh == null || fresh == token) return response;
  return send(fresh);
}
