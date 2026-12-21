import 'clerk_api.g.dart';

enum WorkspaceGateState { loading, signedOut, noAppAccess, ready }

/// Decides what the UI shows. The order of the checks matters.
WorkspaceGateState computeGate({
  required AuthStatus status,
  required bool clearing,
  required bool isFresh,
  required bool hasAccess,
}) {
  if (status == AuthStatus.loading || clearing) {
    return WorkspaceGateState.loading;
  }
  if (status == AuthStatus.signedOut || status == AuthStatus.pending) {
    return WorkspaceGateState.signedOut;
  }
  if (!isFresh) return WorkspaceGateState.loading;
  if (!hasAccess) return WorkspaceGateState.noAppAccess;
  return WorkspaceGateState.ready;
}
