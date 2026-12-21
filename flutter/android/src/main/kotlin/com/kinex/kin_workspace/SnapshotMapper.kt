package com.kinex.kin_workspace

import com.clerk.api.session.Session.SessionStatus

internal fun snapshotOf(
    initialized: Boolean,
    status: SessionStatus?,
    userId: String?,
    email: String?,
    fullName: String?,
    metadataJson: String?,
): AuthSnapshot {
    val authStatus = when {
        !initialized -> AuthStatus.LOADING
        status == SessionStatus.ACTIVE -> AuthStatus.SIGNED_IN
        status == SessionStatus.PENDING -> AuthStatus.PENDING
        else -> AuthStatus.SIGNED_OUT
    }
    // A revoked or ended session can still hold a user. Dropping it here lets
    // the Dart side see the userId change and clear local data.
    val hasUser = authStatus == AuthStatus.SIGNED_IN || authStatus == AuthStatus.PENDING
    return AuthSnapshot(
        status = authStatus,
        userId = userId.takeIf { hasUser },
        primaryEmail = email.takeIf { hasUser },
        fullName = fullName.takeIf { hasUser },
        publicMetadataJson = metadataJson.takeIf { hasUser },
    )
}

/** The message comes from the native SDK and must never contain a token. */
internal fun asFlutterError(e: Throwable): FlutterError =
    e as? FlutterError ?: FlutterError("unknown", e.message, null)
