import ClerkKit

func snapshotOf(
  isLoaded: Bool,
  status: Session.SessionStatus?,
  userId: String?,
  email: String?,
  firstName: String?,
  lastName: String?,
  metadataJson: String?
) -> AuthSnapshot {
  let authStatus = authStatusOf(isLoaded: isLoaded, status: status)
  // A revoked or ended session can still hold a user. Dropping it here lets
  // the Dart side see the userId change and clear local data.
  let hasUser = authStatus == .signedIn || authStatus == .pending
  guard hasUser else { return AuthSnapshot(status: authStatus) }
  return AuthSnapshot(
    status: authStatus,
    userId: userId,
    primaryEmail: email,
    fullName: fullNameOf(firstName: firstName, lastName: lastName),
    publicMetadataJson: metadataJson
  )
}

private func authStatusOf(isLoaded: Bool, status: Session.SessionStatus?) -> AuthStatus {
  guard isLoaded else { return .loading }
  switch status {
  case .active: return .signedIn
  case .pending: return .pending
  // No session, ended/expired/revoked/removed and any status this SDK version does not know.
  default: return .signedOut
  }
}

private func fullNameOf(firstName: String?, lastName: String?) -> String? {
  let parts = [firstName, lastName].compactMap { $0 }.filter { !$0.isEmpty }
  return parts.isEmpty ? nil : parts.joined(separator: " ")
}

/// The message comes from the native SDK and must never contain a token.
func asPigeonError(_ error: Error) -> PigeonError {
  if let pigeonError = error as? PigeonError { return pigeonError }
  return PigeonError(code: "unknown", message: error.localizedDescription, details: nil)
}
