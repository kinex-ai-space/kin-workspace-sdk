import '../core/token.dart';

/// What an app tells the SDK once, at startup.
class WorkspaceConfig {
  const WorkspaceConfig({
    required this.publishableKey,
    required this.appOrigin,
    this.originAliases = const [],
    this.hubUrl,
    this.jwtTemplate = kDefaultJwtTemplate,
    this.clearLocalState,
    this.stuckAfter = const Duration(seconds: 10),
    this.freshTimeout = const Duration(seconds: 5),
  });

  /// Clerk publishable key (`pk_test_...` / `pk_live_...`), from `--dart-define`.
  final String publishableKey;

  /// Origin of this app as the Hub knows it; decides whether the user has access.
  final String appOrigin;

  /// Extra origins that also count as this app (local development).
  final List<String> originAliases;

  /// Where the Hub lives; exposed to the app for its own links.
  final String? hubUrl;

  /// Clerk JWT template for [WorkspaceController.getToken]; null asks for the
  /// plain session token.
  final String? jwtTemplate;

  /// Wipes everything cached for the previous user. Awaited by the controller
  /// whenever the user changes, for any reason; the gate stays `loading` meanwhile.
  final Future<void> Function()? clearLocalState;

  /// How long `loading` may last before [WorkspaceController.isStuck] turns true.
  final Duration stuckAfter;

  /// How long a new user waits for the profile reload before the gate moves on.
  final Duration freshTimeout;
}
