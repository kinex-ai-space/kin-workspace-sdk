# kin_workspace

KiNex Workspace Hub SDK for Flutter apps on iOS and Android.

It signs the user in with the native Clerk SDKs (`clerk-ios`, `clerk-android`). On top of the session it gives your app the same Hub behaviour as the React SDK:

- access gate;
- app switcher;
- Hub profile and language;
- bearer tokens for your API, with one retry on a 401;
- account issues.

The SDK is **headless**: it never draws your screens or opens URLs. The one exception is the native Clerk sign-in screen.

- [1. Before you start](#1-before-you-start)
- [2. Install](#2-install)
- [3. Start the SDK](#3-start-the-sdk)
- [4. Show the right screen](#4-show-the-right-screen)
- [5. Sign in and sign out](#5-sign-in-and-sign-out)
- [6. Call your API](#6-call-your-api)
- [7. Profile, language and app switcher](#7-profile-language-and-app-switcher)
- [8. API reference](#8-api-reference)
- [9. Errors](#9-errors)
- [10. Troubleshooting](#10-troubleshooting)
- [11. Coming from the React SDK](#11-coming-from-the-react-sdk)

## 1. Before you start

**Clerk Dashboard.** Use the Hub's Clerk instance; dev and prod are separate instances. On each one:

1. Enable the **Native API**.
2. Under **Native applications**, register both apps:
   - iOS: your bundle ID and Apple Team ID;
   - Android: your package name, plus the SHA-256 of the signing certificate if Clerk asks for it.
3. Copy the publishable key (`pk_test_…` or `pk_live_…`).

**The Hub.** Your app must be listed in the Hub's `allowed_apps`. Its `baseUrl` origin is the value you pass as `appOrigin`.

**Your server.** It must:

- verify the `hub-api` JWT template (it includes `email`) and map `sub` to your user;
- answer `401` when the session is gone;
- answer `403` with `{ "error": "<code>" }` when the user cannot use the app, where the code is `no_app_access`, `account_not_linked` or `account_inactive`.

**Toolchain.**

| Platform | Requirement                                                                                     |
| -------- | ----------------------------------------------------------------------------------------------- |
| Flutter  | 3.50.1 or later                                                                                  |
| iOS      | Deployment target 17.0 or later, Xcode 26 or later, Swift Package Manager (no CocoaPods)        |
| Android  | `minSdk` 24, `compileSdk` 36, Kotlin 2.4.x, AGP 9.1.1 or later, Gradle 9.3.1 or later           |

## 2. Install

```yaml
# pubspec.yaml
dependencies:
  kin_workspace:
    git:
      url: https://github.com/kinex-ai-space/kin-workspace-sdk
      path: flutter
      ref: flutter-v0.1.0 # always pin a tag
```

### iOS

1. In Xcode, set the Runner target's minimum deployment to iOS 17.0.
2. The plugin ships as a Swift package only. If your app still builds with CocoaPods, turn on Swift Package Manager:

```bash
flutter config --enable-swift-package-manager
```

### Android

The plugin uses Compose and AAR files that need `compileSdk` 36 and Gradle 9. An app on older tooling needs four changes:

1. `android/settings.gradle.kts`: set AGP to `9.1.1` and Kotlin to `2.4.21`.
2. `android/gradle/wrapper/gradle-wrapper.properties`: set Gradle to `9.3.1`.
3. `android/app/build.gradle.kts`: replace `kotlinOptions { jvmTarget = ... }` with:

```kotlin
kotlin { compilerOptions { jvmTarget = org.jetbrains.kotlin.gradle.dsl.JvmTarget.JVM_17 } }
```

4. `android/build.gradle.kts` (root): force `compileSdk = 36` on every library subproject.

A plugin that still calls `jcenter()` no longer builds on Gradle 9. Upgrade it or replace it.

There is no manifest change. The plugin declares its own non-exported sign-in Activity.

## 3. Start the SDK

Call `KinWorkspace.init` once, at the top of `main`. It validates the key, configures native Clerk and returns a controller that already holds the restored session, if any.

```dart
import 'package:flutter/material.dart';
import 'package:kin_workspace/kin_workspace.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  final workspace = await KinWorkspace.init(
    WorkspaceConfig(
      publishableKey: const String.fromEnvironment('CLERK_PUBLISHABLE_KEY'),
      appOrigin: 'https://chat.example.com', // the baseUrl origin the Hub stores for this app
      hubUrl: 'https://hub.example.com',
      clearLocalState: () async {
        // Delete everything cached for the previous user: database, files, caches.
      },
    ),
  );
  runApp(MyApp(workspace: workspace));
}
```

Pass the key at build or run time. **Never commit it.**

```bash
flutter run --dart-define=CLERK_PUBLISHABLE_KEY=pk_test_...
```

`clearLocalState` is awaited every time the user changes: sign-out, a session revoked on another device, or a switch to a different account. While it runs, the gate stays `loading`, so the next user never sees the previous user's data.

Keep one controller for the life of the app. Pass it down with your usual dependency injection (constructor, `InheritedWidget`, Provider, Riverpod and so on).

## 4. Show the right screen

The gate tells you which screen to show:

| `WorkspaceGateState` | Show                                                                 |
| -------------------- | -------------------------------------------------------------------- |
| `loading`            | A spinner. Once `isStuck` is true, also offer a retry.                |
| `signedOut`          | Your sign-in page, with a button that calls `presentAuth()`.          |
| `noAppAccess`        | "You have no access to this app; ask your admin". Link to the Hub.   |
| `ready`              | The app.                                                              |

`gate` emits only on changes. Always start from `gateState`, the current value:

```dart
StreamBuilder<WorkspaceGateState>(
  stream: workspace.gate,
  initialData: workspace.gateState,
  builder: (context, snapshot) => switch (snapshot.data!) {
    WorkspaceGateState.loading => LoadingPage(workspace: workspace),
    WorkspaceGateState.signedOut => SignInPage(workspace: workspace),
    WorkspaceGateState.noAppAccess => const NoAccessPage(),
    WorkspaceGateState.ready => HomePage(workspace: workspace),
  },
);
```

`isStuck` is not part of the gate. To react to it, listen to `changes`, which fires after every state change, `isStuck` included:

```dart
StreamBuilder<void>(
  stream: workspace.changes,
  builder: (context, _) => workspace.isStuck
      ? FilledButton(onPressed: workspace.retry, child: const Text('Try again'))
      : const CircularProgressIndicator(),
);
```

## 5. Sign in and sign out

`presentAuth()` opens the native Clerk sign-in screen. On iOS it is a sheet; on Android it is a full-screen Activity. It returns:

- `true` once the user is signed in;
- `false` when the user closes the screen.

The gate updates by itself, so you rarely need the return value.

```dart
FilledButton(
  onPressed: () async {
    try {
      await workspace.presentAuth();
    } on PlatformException catch (e) {
      // see section 9; `already_presenting` is safe to ignore
      showError(e.code);
    }
  },
  child: const Text('Sign in'),
);
```

`signOut()` runs `clearLocalState` while the token still works, then signs out natively. It never throws for network errors: both native SDKs sign out on the device anyway.

```dart
await workspace.signOut();
```

**A session is over only when `status == AuthStatus.signedOut`.** `loading` and `pending` are not sign-outs. An app that starts offline with a cached session stays signed in.

## 6. Call your API

`withTokenRetry` adds the bearer token. If the server answers 401, it retries once with a freshly minted token. It works with any HTTP client. `send` may run twice, so build the request inside it.

```dart
import 'package:http/http.dart' as http;

Future<http.Response> apiGet(Uri uri) => withTokenRetry(
  getToken: workspace.getToken,
  send: (token) => http.get(uri, headers: {
    if (token != null) 'Authorization': 'Bearer $token',
  }),
  isUnauthorized: (r) => r.statusCode == 401,
);
```

`getToken` never throws; a failure is a `null` token. A `null` token while signed in is a temporary failure, not a sign-out. By default it mints the `hub-api` template. Set `jwtTemplate: null` in the config to get the plain session token instead.

**Handle 403.** Read the body with `parseAccountIssue`:

```dart
final response = await apiGet(uri);
if (response.statusCode == 403) {
  final body = jsonDecode(response.body);
  final issue = parseAccountIssue(body);
  if (issue != null) {
    // account_not_linked / account_inactive: tell the rest of the app
    workspace.reportAccountIssue(issue);
  } else if (body is Map && body['error'] == 'no_app_access') {
    // access was revoked in the Hub: reload the user, and the gate moves to noAppAccess
    await workspace.reloadUser();
  }
}
```

Show the issue in one place by listening to `accountIssues`:

```dart
workspace.accountIssues.listen((issue) => switch (issue.reason) {
  AccountIssueReason.notLinked => showNotLinked(issue.email),
  AccountIssueReason.inactive => showInactive(),
  AccountIssueReason.loadFailed => showRetry(),
});
```

## 7. Profile, language and app switcher

The user's profile, language and allowed apps come from Clerk metadata that the Hub writes. They refresh on every native state change, and when the app calls `reloadUser()`.

```dart
workspace.profile.name      // display name chosen in the Hub, else full name, else email
workspace.profile.locale    // HubLocale.en or HubLocale.vi
workspace.profile.timeZone  // IANA name, or null
workspace.userId            // Clerk user ID
```

The language comes from the first source that has one: the Hub profile, then the company default, then the device language, then English. To follow it, listen to `localeChanges`, which emits only when the language changes:

```dart
workspace.localeChanges.listen((locale) => setAppLocale(Locale(locale.name)));
```

`chromeText` returns the words every Hub app frame shares (header, account menu, app switcher) in each Hub language. Your app can use them without its own translations.

```dart
chromeText(workspace.locale, ChromeMessageKey.welcome, {'name': workspace.profile.name});
```

**App switcher.** `appSwitcher` lists the Hub's apps in the Hub's order. Each item carries a status:

- `current`: this app;
- `available`: the user can open it;
- `noAccess`: the Hub lists it, but the user has no access.

`href` is null when the tile must not navigate. The SDK never opens URLs, so open `href` yourself, for example with `url_launcher`:

```dart
for (final item in workspace.appSwitcher)
  ListTile(
    title: Text(item.app.name),
    subtitle: Text(chromeText(workspace.locale, switch (item.status) {
      AppSwitcherStatus.current => ChromeMessageKey.appCurrent,
      AppSwitcherStatus.available => ChromeMessageKey.appAvailable,
      AppSwitcherStatus.noAccess => ChromeMessageKey.appNoAccess,
    })),
    onTap: item.href == null ? null : () => launchUrl(Uri.parse(item.href!)),
  );
```

## 8. API reference

### `WorkspaceConfig`

| Field             | Default             | Meaning                                                                       |
| ----------------- | ------------------- | ----------------------------------------------------------------------------- |
| `publishableKey`  | required            | Clerk publishable key, from `--dart-define`                                    |
| `appOrigin`       | required            | This app's origin as the Hub stores it; decides access                        |
| `originAliases`   | `[]`                | Extra origins that also count as this app (local development)                |
| `hubUrl`          | `null`              | Hub address, returned by `hubUrl` for your own links                           |
| `jwtTemplate`     | `'hub-api'`         | Template for `getToken`; `null` asks for the plain session token              |
| `clearLocalState` | `null`              | Wipes the previous user's data; awaited whenever the user changes             |
| `stuckAfter`      | 10 s                | How long `loading` may last before `isStuck` turns true                       |
| `freshTimeout`    | 5 s                 | How long a new user waits for the profile reload before the gate moves on    |

### `WorkspaceController`

| Member                         | What it does                                                                    |
| ------------------------------ | ------------------------------------------------------------------------------- |
| `gateState`, `gate`            | Current gate value; stream of gate changes                                      |
| `status`                       | `AuthStatus`: `loading`, `signedIn`, `signedOut` or `pending`                   |
| `isStuck`                      | `loading` has lasted longer than `stuckAfter`                                  |
| `changes`                      | Fires after every state change                                                  |
| `userId`, `isFresh`            | Clerk user ID; true once the new user's profile has been reloaded               |
| `profile`                      | `HubProfileView`: `name`, `locale`, `timeZone`, and the raw `profile`          |
| `locale`, `localeChanges`      | Current language; stream of language changes                                   |
| `allowedApps`, `appSwitcher`   | Hub apps for the signed-in user (empty when signed out)                         |
| `hubUrl`                       | From the config                                                                  |
| `getToken({forceRefresh})`     | Bearer token or `null`; never throws. `tokenGetter` is the same function.       |
| `presentAuth()`                | Opens the native sign-in; `true` once signed in                                  |
| `signOut()`                    | Clears local data, then signs out natively                                      |
| `reloadUser()`                 | Reads the user again from Clerk (after a 403, or after a Hub change)            |
| `retry()`                      | Asks native Clerk to load again (when stuck)                                    |
| `accountIssues`                | Stream of issues passed to `reportAccountIssue`                                 |
| `reportAccountIssue(issue)`    | Publishes an account issue to `accountIssues`                                   |
| `dispose()`                    | Closes the streams; the app normally never calls it                             |

### Helpers

| Function                                 | What it does                                                     |
| ---------------------------------------- | ---------------------------------------------------------------- |
| `withTokenRetry(getToken, send, isUnauthorized)` | Sends with a token, retries once on 401                  |
| `parseAccountIssue(body)`                | Reads `account_not_linked` / `account_inactive` from a 403 body  |
| `chromeText(locale, key, values)`        | Shared frame text; `{name}` placeholders filled from `values`    |
| `chromeMessages(locale)`                 | All shared frame text in `locale`, keyed by `ChromeMessageKey.name` |

## 9. Errors

Only the calls your app makes directly throw `PlatformException`:

| `code`               | Thrown by     | When                                                       |
| -------------------- | ------------- | ---------------------------------------------------------- |
| `invalid_key`        | `init`        | The publishable key is empty, malformed or rejected        |
| `config_mismatch`    | `init`        | Native Clerk is already configured with a different key    |
| `already_presenting` | `presentAuth` | The sign-in screen is already open                          |
| `no_activity`        | `presentAuth` | No foreground Activity (Android) or view controller (iOS)  |
| `cancelled`          | `presentAuth` | The Flutter engine detached while the screen was open      |
| `unknown`            | any call      | Anything else; the message never contains a token          |

`getToken` never throws, and `signOut` swallows network errors.

## 10. Troubleshooting

| Symptom                                    | Check                                                                                         |
| ------------------------------------------ | --------------------------------------------------------------------------------------------- |
| `isStuck` turns true right after start     | The Native API is enabled for the Clerk instance, and the device is online                    |
| Always `noAppAccess`                       | `appOrigin` matches the origin of the app's `baseUrl` in the Hub (scheme, host, port)          |
| `invalid_key` on a key that looks right    | The key belongs to the instance where you registered the app; dev and prod are separate       |
| Android build fails on Gradle or AGP       | The four changes in [Android install](#android)                                               |
| iOS build cannot find the package          | Swift Package Manager is enabled, and the deployment target is 17.0                           |

Not yet confirmed on devices for 0.1.0: OAuth sign-in (Google) on iOS may need a URL scheme or an associated domain set up in Xcode. See the Clerk iOS docs if the Google button fails.

## 11. Coming from the React SDK

| React                                    | Dart                                                                                       |
| ---------------------------------------- | ------------------------------------------------------------------------------------------ |
| `WorkspaceProvider` config               | `WorkspaceConfig`; `appOrigin` is required because a mobile app has no page origin         |
| `useWorkspaceGate()`                     | `gate` and `gateState`; no `signInUrl`, call `presentAuth()`                               |
| `useAllowedApps()`, `useAppSwitcher()`   | `allowedApps`, `appSwitcher`, `hubUrl`                                                     |
| `useClerkTokenGetter()`                  | `getToken`                                                                                 |
| `createAuthorizedFetch`                  | `withTokenRetry`                                                                           |
| `onAccountIssue`, `dispatchAccountIssue` | `accountIssues`, `reportAccountIssue`                                                      |
| `useWorkspaceSignOut(clearLocalState)`   | `signOut()`; `clearLocalState` is set once in the config                                   |
| `useHubProfile()`, `useHubLocale()`      | `profile`, `localeChanges` (company language and time zone defaults are applied)           |
| `useLiveUserRefresh()`                   | Done once per new user; call `reloadUser()` after a 403                                    |
| Sign-in redirect helpers, locale cookie  | Not ported (browser only)                                                                  |
