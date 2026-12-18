import 'package:pigeon/pigeon.dart';

@ConfigurePigeon(
  PigeonOptions(
    dartOut: 'lib/src/clerk/clerk_api.g.dart',
    dartPackageName: 'kin_workspace',
    kotlinOut: 'android/src/main/kotlin/com/kinex/kin_workspace/ClerkApi.g.kt',
    kotlinOptions: KotlinOptions(package: 'com.kinex.kin_workspace'),
    swiftOut: 'ios/kin_workspace/Sources/kin_workspace/ClerkApi.g.swift',
  ),
)
enum AuthStatus { loading, signedOut, pending, signedIn }

class AuthSnapshot {
  AuthSnapshot({
    required this.status,
    this.userId,
    this.primaryEmail,
    this.fullName,
    this.publicMetadataJson,
  });

  AuthStatus status;
  String? userId;
  String? primaryEmail;

  /// iOS joins firstName and lastName.
  String? fullName;

  /// A JSON string, to avoid mapping metadata types across three languages.
  String? publicMetadataJson;
}

@HostApi()
abstract class ClerkHostApi {
  @async
  void configure(String publishableKey);

  AuthSnapshot currentState();

  /// Completes with true once the user is signed in.
  @async
  bool presentAuth();

  /// Completes with null when there is no token.
  @async
  String? getToken(String? template, bool skipCache);

  @async
  void reloadUser();

  /// Re-initializes the environment and client when stuck in loading.
  @async
  void retry();

  @async
  void signOut();
}

@FlutterApi()
abstract class ClerkEventsApi {
  void onState(AuthSnapshot snapshot);
}
