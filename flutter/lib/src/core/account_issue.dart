/// Account issues: the user is signed in to Clerk (the Hub's instance) but this
/// app cannot use the identity. App APIs answer 403 with
/// `{ error: "<code>", email? }`.
library;

enum AccountIssueReason {
  /// No app account is linked to the Clerk user / email.
  notLinked('account_not_linked'),

  /// The linked app account is disabled.
  inactive('account_inactive'),

  /// The app account could not be loaded (network / unexpected API error).
  loadFailed('load_failed');

  const AccountIssueReason(this.wire);

  /// Value shared with the TS SDK and the contract fixtures.
  final String wire;
}

class AccountIssue {
  const AccountIssue({required this.reason, this.email});

  final AccountIssueReason reason;

  /// Email the API matched against, when the response carries it.
  final String? email;
}

/// API error codes per reason; LKS answers `clerk_user_not_provisioned` for
/// "not linked".
const _apiCodes = {
  'account_not_linked': AccountIssueReason.notLinked,
  'clerk_user_not_provisioned': AccountIssueReason.notLinked,
  'account_inactive': AccountIssueReason.inactive,
};

/// Reads an account issue from an API error body: `{ error: "account_not_linked" }`
/// or the nested `{ error: { code: "account_inactive" } }`. Null for anything else.
AccountIssue? parseAccountIssue(Object? body) {
  if (body is! Map) return null;
  final error = body['error'];
  final code = switch (error) {
    final String code => code,
    {'code': final String code} => code,
    _ => null,
  };
  final reason = _apiCodes[code];
  if (reason == null) return null;
  final email = body['email'];
  return AccountIssue(reason: reason, email: email is String ? email : null);
}
