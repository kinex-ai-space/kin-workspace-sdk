import 'dart:async';
import 'dart:convert';

import 'package:fake_async/fake_async.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kin_workspace/kin_workspace.dart';
import 'package:kin_workspace/src/clerk/clerk_api.g.dart';

import 'fake_host.dart';

const _origin = 'https://app.example.com';

AuthSnapshot _signedIn(
  String id, {
  Object? metadata,
  String? email,
  String? fullName,
}) => AuthSnapshot(
  status: AuthStatus.signedIn,
  userId: id,
  primaryEmail: email,
  fullName: fullName,
  publicMetadataJson: jsonEncode(metadata ?? _grant),
);

final _signedOutSnapshot = AuthSnapshot(status: AuthStatus.signedOut);

const _grant = {
  'allowed_apps': [
    {
      'id': '1',
      'name': 'App',
      'slug': 'app',
      'baseUrl': _origin,
      'access': true,
    },
  ],
};

/// A controller on a [FakeHost], driven inside [FakeAsync].
class _Env {
  _Env(
    this.async, {
    List<String> deviceLanguages = const [],
    String? jwtTemplate = 'hub-api',
  }) {
    final config = WorkspaceConfig(
      publishableKey: 'pk_test_x',
      appOrigin: _origin,
      jwtTemplate: jwtTemplate,
      clearLocalState: _clearLocalState,
    );
    KinWorkspace.init(
      config,
      host: fake,
      deviceLanguages: deviceLanguages,
    ).then((value) => controller = value);
    async.flushMicrotasks();
    fake
      ..controller = controller
      ..calls.clear();
    controller.gate.listen(gates.add);
    controller.changes.listen((_) => changes++);
  }

  final FakeAsync async;
  final fake = FakeHost();
  late final WorkspaceController controller;
  final gates = <WorkspaceGateState>[];
  var changes = 0;

  /// Hold `clearLocalState` open by setting this; make it fail with [clearError].
  Completer<void>? clearGate;
  Object? clearError;

  Future<void> _clearLocalState() async {
    fake.calls.add('clear');
    await clearGate?.future;
    if (clearError != null) throw clearError!;
  }

  int count(String call) => fake.calls.where((c) => c == call).length;

  void emit(AuthSnapshot snapshot) {
    controller.onState(snapshot);
    async.flushMicrotasks();
  }

  /// Runs [action] to completion (microtasks only) and returns its result.
  T? settle<T>(Future<T> action) {
    T? result;
    Object? error;
    action.then<void>(
      (value) {
        result = value;
      },
      onError: (Object e) {
        error = e;
      },
    );
    async.flushMicrotasks();
    if (error != null) throw error!;
    return result;
  }
}

void _test(String name, void Function(_Env env) body, {List<String>? device}) {
  test(name, () {
    fakeAsync((async) {
      final env = _Env(async, deviceLanguages: device ?? const []);
      body(env);
      env.controller.dispose();
    });
  });
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final originalDebugPrint = debugPrint;
  setUpAll(() => debugPrint = (message, {wrapWidth}) {});
  tearDownAll(() => debugPrint = originalDebugPrint);

  _test('restored session goes loading → ready after reload settles', (env) {
    final reload = env.fake.gates['reloadUser'] = Completer<void>();
    env.emit(_signedIn('A'));
    expect(env.controller.gateState, WorkspaceGateState.loading);
    expect(env.controller.isFresh, isFalse);

    reload.complete();
    env.async.flushMicrotasks();
    expect(env.controller.isFresh, isTrue);
    expect(env.controller.gateState, WorkspaceGateState.ready);
    expect(env.gates, [WorkspaceGateState.ready]);
  });

  _test('isFresh turns true when reload fails', (env) {
    env.fake.errors['reloadUser'] = PlatformException(code: 'unknown');
    env.emit(_signedIn('A'));
    expect(env.controller.isFresh, isTrue);
    expect(env.controller.gateState, WorkspaceGateState.ready);
  });

  _test('isFresh turns true after 5s when reload hangs', (env) {
    env.fake.gates['reloadUser'] = Completer<void>();
    env.emit(_signedIn('A'));
    env.async.elapse(const Duration(milliseconds: 4900));
    expect(env.controller.isFresh, isFalse);

    env.async.elapse(const Duration(milliseconds: 100));
    expect(env.controller.isFresh, isTrue);
    expect(env.controller.gateState, WorkspaceGateState.ready);
  });

  _test('a stale reload timer does not mark a later session fresh', (env) {
    env.fake.gates['reloadUser'] = Completer<void>();
    env.emit(_signedIn('A'));
    env.async.elapse(const Duration(seconds: 3));
    env.emit(_signedOutSnapshot);
    env.emit(_signedIn('A'));
    expect(env.controller.isFresh, isFalse);

    env.async.elapse(const Duration(milliseconds: 2500)); // first timer fires
    expect(env.controller.isFresh, isFalse);

    env.async.elapse(const Duration(milliseconds: 2500)); // second timer fires
    expect(env.controller.isFresh, isTrue);
  });

  _test('reportAccountIssue after dispose is ignored', (env) {
    env.controller.dispose();
    env.controller.reportAccountIssue(
      const AccountIssue(reason: AccountIssueReason.inactive),
    );
  });

  _test('no grant gives noAppAccess', (env) {
    env.emit(_signedIn('A', metadata: {'allowed_apps': []}));
    expect(env.controller.gateState, WorkspaceGateState.noAppAccess);
  });

  _test('pending maps to signedOut', (env) {
    env.emit(AuthSnapshot(status: AuthStatus.pending));
    expect(env.controller.gateState, WorkspaceGateState.signedOut);
  });

  _test('allowedApps empty when signed out', (env) {
    env.emit(_signedIn('A'));
    expect(env.controller.allowedApps, hasLength(1));
    expect(env.controller.appSwitcher, hasLength(1));

    env.emit(_signedOutSnapshot);
    expect(env.controller.allowedApps, isEmpty);
  });

  _test('switch A→B clears once before B is ready', (env) {
    env.emit(_signedIn('A'));
    env.fake.calls.clear();
    env.gates.clear();

    env.clearGate = Completer<void>();
    env.fake.gates['reloadUser'] = Completer<void>();
    env.emit(_signedOutSnapshot);
    env.emit(_signedIn('B'));
    expect(env.count('clear'), 1);
    expect(env.controller.gateState, WorkspaceGateState.loading);

    env.clearGate!.complete();
    env.async.flushMicrotasks();
    expect(env.count('clear'), 1);
    expect(env.controller.userId, 'B');
    expect(
      env.controller.gateState,
      WorkspaceGateState.loading,
    ); // not fresh yet

    env.fake.gates['reloadUser']!.complete();
    env.async.flushMicrotasks();
    expect(env.controller.gateState, WorkspaceGateState.ready);
    expect(env.gates, [
      WorkspaceGateState.loading,
      WorkspaceGateState
          .signedOut, // A's `null` snapshot, applied after the clear
      WorkspaceGateState.loading,
      WorkspaceGateState.ready,
    ]);
  });

  _test('clearLocalState throwing on A→B still reaches ready', (env) {
    env.emit(_signedIn('A'));
    env.clearError = StateError('disk full');
    env.emit(_signedIn('B'));
    expect(env.count('clear'), 1);
    expect(env.controller.userId, 'B');
    expect(env.controller.gateState, WorkspaceGateState.ready);
  });

  _test('signOut: gate loading during clear, then clear → host.signOut, '
      'no second clear', (env) {
    env.emit(_signedIn('A'));
    env.fake.calls.clear();
    env.clearGate = Completer<void>();
    env.fake.emitBeforeReturn = _signedOutSnapshot;

    var done = false;
    env.controller.signOut().then((_) => done = true);
    env.async.flushMicrotasks();
    expect(done, isFalse);
    expect(env.controller.gateState, WorkspaceGateState.loading);
    expect(env.fake.calls, ['clear']);

    env.clearGate!.complete();
    env.async.flushMicrotasks();
    expect(env.fake.calls, ['clear', 'host.signOut']);
    expect(done, isTrue);
    expect(env.controller.gateState, WorkspaceGateState.signedOut);
  });

  _test('signOut twice in a row clears once', (env) {
    env.emit(_signedIn('A'));
    env.settle(
      Future.wait([env.controller.signOut(), env.controller.signOut()]),
    );
    expect(env.count('clear'), 1);
  });

  _test('signOut continues when clearLocalState throws', (env) {
    env.emit(_signedIn('A'));
    env.fake.calls.clear();
    env.clearError = StateError('boom');
    env.fake.emitBeforeReturn = _signedOutSnapshot;

    env.settle(env.controller.signOut());
    expect(env.fake.calls, ['clear', 'host.signOut']);
    expect(env.controller.gateState, WorkspaceGateState.signedOut);
  });

  _test('host.signOut failure is swallowed', (env) {
    env.emit(_signedIn('A'));
    env.fake.errors['host.signOut'] = PlatformException(code: 'unknown');

    env.settle(env.controller.signOut());
    expect(env.count('clear'), 1);
    // Native never signed out, so the gate must not stay on loading.
    expect(env.controller.gateState, WorkspaceGateState.ready);

    // The failed sign-out must not suppress the clear when A is revoked later.
    env.emit(_signedOutSnapshot);
    expect(env.count('clear'), 2);
  });

  _test('status is signedOut right after await signOut()', (env) {
    env.emit(_signedIn('A'));
    env.fake.emitBeforeReturn = _signedOutSnapshot;
    env.settle(env.controller.signOut());
    expect(env.controller.status, AuthStatus.signedOut);
  });

  // Host commands must not return while the queue still holds snapshots emitted
  // before they returned. A pending clear keeps the queue busy; status stays
  // `pending` (not signedIn) so presentAuth reaches the host.
  void expectDrainsQueue(
    _Env env,
    Future<Object?> Function() command,
    AuthSnapshot emitted,
    void Function() expectAfter,
  ) {
    env.emit(AuthSnapshot(status: AuthStatus.pending, userId: 'A'));
    env.clearGate = Completer<void>();
    env.emit(_signedOutSnapshot); // queue now waits on A's clear
    env.fake.emitBeforeReturn = emitted;

    var done = false;
    command().then((_) => done = true);
    env.async.flushMicrotasks();
    expect(done, isFalse);

    env.clearGate!.complete();
    env.async.flushMicrotasks();
    expect(done, isTrue);
    expectAfter();
  }

  _test('signedIn right after presentAuth() returns true', (env) {
    expectDrainsQueue(
      env,
      env.controller.presentAuth,
      _signedIn('B'),
      () => expect(env.controller.status, AuthStatus.signedIn),
    );
  });

  _test('not loading right after retry()', (env) {
    expectDrainsQueue(
      env,
      env.controller.retry,
      AuthSnapshot(status: AuthStatus.signedOut),
      () => expect(env.controller.gateState, WorkspaceGateState.signedOut),
    );
  });

  _test('state is applied right after reloadUser()', (env) {
    expectDrainsQueue(
      env,
      env.controller.reloadUser,
      _signedIn('B'),
      () => expect(env.controller.userId, 'B'),
    );
  });

  _test('same user signs in again then is revoked: clears again', (env) {
    env.emit(_signedIn('A'));
    env.fake.emitBeforeReturn = _signedOutSnapshot;
    env.settle(env.controller.signOut());
    expect(env.count('clear'), 1);

    env.fake.emitBeforeReturn = null;
    env.emit(_signedIn('A'));
    env.emit(_signedOutSnapshot); // revoked elsewhere
    expect(env.count('clear'), 2);
  });

  _test('null token while signedIn clears nothing', (env) {
    env.emit(_signedIn('A'));
    env.fake.token = null;
    env.fake.calls.clear();

    expect(env.settle(env.controller.getToken()), isNull);
    expect(env.settle(env.controller.getToken(forceRefresh: true)), isNull);
    expect(env.count('clear'), 0);
    expect(env.controller.status, AuthStatus.signedIn);
    expect(env.controller.gateState, WorkspaceGateState.ready);
  });

  _test('getToken uses the template and turns errors into null', (env) {
    expect(env.settle(env.controller.getToken()), 'token');
    expect(env.fake.lastTemplate, 'hub-api');

    env.fake.errors['getToken'] = PlatformException(code: 'unknown');
    expect(env.settle(env.controller.getToken()), isNull);
  });

  _test('concurrent forceRefresh share one host call', (env) {
    final gate = env.fake.gates['getToken'] = Completer<void>();
    final first = env.controller.getToken(forceRefresh: true);
    final second = env.controller.getToken(forceRefresh: true);
    env.async.flushMicrotasks();
    expect(env.count('getToken'), 1);

    gate.complete();
    String? a, b;
    first.then((v) => a = v);
    second.then((v) => b = v);
    env.async.flushMicrotasks();
    expect([a, b], ['token', 'token']);
  });

  _test('stuck timer', (env) {
    env.async.elapse(const Duration(milliseconds: 9900));
    expect(env.controller.isStuck, isFalse);
    expect(env.changes, 0);

    env.async.elapse(const Duration(milliseconds: 100));
    expect(env.controller.isStuck, isTrue);
    expect(env.changes, 1);

    env.settle(env.controller.retry());
    expect(env.fake.calls, ['retry']);

    env.emit(_signedOutSnapshot);
    expect(env.controller.isStuck, isFalse);
  });

  _test('presentAuth when signedIn returns true without host', (env) {
    env.emit(_signedIn('A'));
    env.fake.calls.clear();
    expect(env.settle(env.controller.presentAuth()), isTrue);
    expect(env.fake.calls, isEmpty);
  });

  _test('second presentAuth while open throws already_presenting', (env) {
    final gate = env.fake.gates['presentAuth'] = Completer<void>();
    env.controller.presentAuth();
    env.async.flushMicrotasks();

    expect(
      () => env.settle(env.controller.presentAuth()),
      throwsA(
        isA<PlatformException>().having(
          (e) => e.code,
          'code',
          'already_presenting',
        ),
      ),
    );
    gate.complete();
    env.async.flushMicrotasks();
  });

  _test('presentAuth can be called again after the host throws', (env) {
    env.fake.errors['presentAuth'] = PlatformException(code: 'no_activity');
    expect(() => env.settle(env.controller.presentAuth()), throwsA(anything));

    env.fake.errors.clear();
    expect(env.settle(env.controller.presentAuth()), isTrue);
  });

  for (final json in ['not json', '[]', null]) {
    _test('malformed metadata is empty ($json)', (env) {
      env.emit(
        AuthSnapshot(
          status: AuthStatus.signedIn,
          userId: 'A',
          primaryEmail: 'a@example.com',
          publicMetadataJson: json,
        ),
      );
      expect(env.controller.allowedApps, isEmpty);
      expect(env.controller.profile.profile.displayName, isNull);
      expect(env.controller.profile.name, 'a@example.com');
      expect(env.controller.gateState, WorkspaceGateState.noAppAccess);
    });
  }

  _test('locale follows profile, then org default, then device', (env) {
    final locales = <HubLocale>[];
    env.controller.localeChanges.listen(locales.add);
    expect(env.controller.locale, HubLocale.vi);

    env.emit(
      _signedIn(
        'A',
        metadata: {
          'org_settings': {'default_language': 'en'},
        },
      ),
    );
    expect(env.controller.locale, HubLocale.en);

    env.emit(
      _signedIn(
        'A',
        metadata: {
          'org_settings': {'default_language': 'en'},
          'profile': {'language': 'vi'},
        },
      ),
    );
    expect(env.controller.locale, HubLocale.vi);
    expect(locales, [HubLocale.en, HubLocale.vi]);
  }, device: ['vi-VN']);

  test('disposing an old controller keeps the newer one connected', () async {
    final config = WorkspaceConfig(
      publishableKey: 'pk_test_x',
      appOrigin: _origin,
    );
    final older = await KinWorkspace.init(config, host: FakeHost());
    final newer = await KinWorkspace.init(config, host: FakeHost());
    older.dispose();

    const channel = 'dev.flutter.pigeon.kin_workspace.ClerkEventsApi.onState';
    await TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .handlePlatformMessage(
          channel,
          ClerkEventsApi.pigeonChannelCodec.encodeMessage([_signedIn('A')]),
          (_) {},
        );
    await Future<void>.delayed(Duration.zero);
    expect(newer.userId, 'A');
    newer.dispose();
  });

  test('invalid key throws before host', () async {
    final fake = FakeHost();
    final config = WorkspaceConfig(publishableKey: 'abc', appOrigin: _origin);
    await expectLater(
      KinWorkspace.init(config, host: fake),
      throwsA(
        isA<PlatformException>().having((e) => e.code, 'code', 'invalid_key'),
      ),
    );
    expect(fake.calls, isEmpty);
  });
}
