import 'package:flutter_test/flutter_test.dart';
import 'package:kin_workspace/src/clerk/clerk_api.g.dart';
import 'package:kin_workspace/src/clerk/gate.dart';

void main() {
  WorkspaceGateState gate(
    AuthStatus status, {
    bool clearing = false,
    bool isFresh = true,
    bool hasAccess = true,
  }) => computeGate(
    status: status,
    clearing: clearing,
    isFresh: isFresh,
    hasAccess: hasAccess,
  );

  group('computeGate', () {
    test('loading while Clerk is loading', () {
      expect(gate(AuthStatus.loading), WorkspaceGateState.loading);
    });
    test('loading while clearing, even when signed out', () {
      expect(
        gate(AuthStatus.signedOut, clearing: true),
        WorkspaceGateState.loading,
      );
    });
    test('signedOut when signed out', () {
      expect(gate(AuthStatus.signedOut), WorkspaceGateState.signedOut);
    });
    test('signedOut when the session is pending', () {
      expect(gate(AuthStatus.pending), WorkspaceGateState.signedOut);
    });
    test('loading while the profile is stale', () {
      expect(
        gate(AuthStatus.signedIn, isFresh: false),
        WorkspaceGateState.loading,
      );
    });
    test('noAppAccess without access', () {
      expect(
        gate(AuthStatus.signedIn, hasAccess: false),
        WorkspaceGateState.noAppAccess,
      );
    });
    test('ready when signed in, fresh and allowed', () {
      expect(gate(AuthStatus.signedIn), WorkspaceGateState.ready);
    });
  });
}
