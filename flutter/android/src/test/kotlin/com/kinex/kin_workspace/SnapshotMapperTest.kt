package com.kinex.kin_workspace

import com.clerk.api.session.Session.SessionStatus
import kotlin.test.Test
import kotlin.test.assertEquals
import kotlin.test.assertNotNull
import kotlin.test.assertNull
import kotlin.test.assertSame

class SnapshotMapperTest {
    private fun snapshot(initialized: Boolean = true, status: SessionStatus?) =
        snapshotOf(initialized, status, "user_1", "a@b.c", "Ada Lovelace", "{}")

    @Test
    fun `not initialized is loading with no user fields`() {
        val result = snapshot(initialized = false, status = SessionStatus.ACTIVE)
        assertEquals(AuthStatus.LOADING, result.status)
        assertNull(result.userId)
    }

    @Test
    fun `every session status maps to the expected auth status`() {
        val expected = mapOf(
            SessionStatus.ACTIVE to AuthStatus.SIGNED_IN,
            SessionStatus.PENDING to AuthStatus.PENDING,
        )
        for (status in SessionStatus.entries) {
            assertEquals(expected[status] ?: AuthStatus.SIGNED_OUT, snapshot(status = status).status, "$status")
        }
        assertEquals(AuthStatus.SIGNED_OUT, snapshot(status = null).status)
    }

    @Test
    fun `user fields are kept only for active and pending sessions`() {
        for (status in listOf(SessionStatus.ACTIVE, SessionStatus.PENDING)) {
            val result = snapshot(status = status)
            assertEquals("user_1", result.userId)
            assertEquals("a@b.c", result.primaryEmail)
            assertEquals("Ada Lovelace", result.fullName)
            assertEquals("{}", result.publicMetadataJson)
        }
        val revoked = snapshot(status = SessionStatus.REVOKED)
        assertNull(revoked.userId)
        assertNull(revoked.primaryEmail)
        assertNull(revoked.fullName)
        assertNull(revoked.publicMetadataJson)
    }

    @Test
    fun `asFlutterError wraps unknown errors and keeps FlutterError`() {
        assertEquals("unknown", asFlutterError(IllegalStateException("x")).code)
        val original = FlutterError("config_mismatch", "m")
        assertSame(original, asFlutterError(original))
        assertNotNull(asFlutterError(RuntimeException()))
    }
}
