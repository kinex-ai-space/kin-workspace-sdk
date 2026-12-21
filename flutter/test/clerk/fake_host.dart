import 'dart:async';

import 'package:flutter/services.dart';
import 'package:kin_workspace/src/clerk/clerk_api.g.dart';
import 'package:kin_workspace/src/clerk/workspace_controller.dart';

/// Stands in for the native side. Every call is appended to [calls]; a test can
/// hold a call open with [gates] or make it fail with [errors] (keyed by method).
class FakeHost implements ClerkHostApi {
  final calls = <String>[];
  final gates = <String, Completer<void>>{};
  final errors = <String, Object>{};

  AuthSnapshot state = AuthSnapshot(status: AuthStatus.loading);
  String? token = 'token';
  bool presentAuthResult = true;
  String? lastTemplate;

  /// Set by the test once the controller exists.
  WorkspaceController? controller;

  /// When set, every call pushes this snapshot to [controller] before it returns,
  /// as native does when a command changes the session.
  AuthSnapshot? emitBeforeReturn;

  @override
  // ignore: non_constant_identifier_names
  BinaryMessenger? get pigeonVar_binaryMessenger => null;

  @override
  // ignore: non_constant_identifier_names
  String get pigeonVar_messageChannelSuffix => '';

  Future<T> _call<T>(String name, T Function() result) async {
    calls.add(name);
    final snapshot = emitBeforeReturn;
    if (snapshot != null) controller!.onState(snapshot);
    await gates[name]?.future;
    final error = errors[name];
    if (error != null) throw error;
    return result();
  }

  @override
  Future<void> configure(String publishableKey) => _call('configure', () {});

  @override
  Future<AuthSnapshot> currentState() => _call('currentState', () => state);

  @override
  Future<bool> presentAuth() => _call('presentAuth', () => presentAuthResult);

  @override
  Future<String?> getToken(String? template, bool skipCache) {
    lastTemplate = template;
    return _call('getToken', () => token);
  }

  @override
  Future<void> reloadUser() => _call('reloadUser', () {});

  @override
  Future<void> retry() => _call('retry', () {});

  @override
  Future<void> signOut() => _call('host.signOut', () {});
}
