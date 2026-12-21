package com.kinex.kin_workspace

import android.app.Activity
import android.content.Context
import android.content.Intent
import android.util.Log
import com.clerk.api.Clerk
import com.clerk.api.network.serialization.ClerkResult
import com.clerk.api.session.GetTokenOptions
import io.flutter.embedding.engine.plugins.FlutterPlugin
import io.flutter.embedding.engine.plugins.activity.ActivityAware
import io.flutter.embedding.engine.plugins.activity.ActivityPluginBinding
import io.flutter.plugin.common.PluginRegistry
import kotlinx.coroutines.CancellableContinuation
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.Job
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.cancel
import kotlinx.coroutines.flow.combine
import kotlinx.coroutines.flow.distinctUntilChanged
import kotlinx.coroutines.launch
import kotlinx.coroutines.suspendCancellableCoroutine
import kotlin.coroutines.resume
import kotlin.coroutines.resumeWithException

class KinWorkspacePlugin :
    FlutterPlugin,
    ActivityAware,
    PluginRegistry.ActivityResultListener,
    ClerkHostApi {

    private var appContext: Context? = null
    private var events: ClerkEventsApi? = null
    private val scope = CoroutineScope(SupervisorJob() + Dispatchers.Main)
    private var stateJob: Job? = null

    private var activityBinding: ActivityPluginBinding? = null
    private var pendingAuth: CancellableContinuation<Boolean>? = null

    // Only wires the channels. A background engine (FCM) attaches this plugin too and must not touch Clerk.
    override fun onAttachedToEngine(flutterPluginBinding: FlutterPlugin.FlutterPluginBinding) {
        appContext = flutterPluginBinding.applicationContext
        events = ClerkEventsApi(flutterPluginBinding.binaryMessenger)
        ClerkHostApi.setUp(flutterPluginBinding.binaryMessenger, this)
    }

    override fun onDetachedFromEngine(binding: FlutterPlugin.FlutterPluginBinding) {
        ClerkHostApi.setUp(binding.binaryMessenger, null)
        failPendingAuth()
        scope.cancel()
    }

    // region ActivityAware

    override fun onAttachedToActivity(binding: ActivityPluginBinding) = attach(binding)

    // Keeps pendingAuth: the auth Activity survives a rotation and still reports its result.
    override fun onDetachedFromActivityForConfigChanges() = detach()

    override fun onReattachedToActivityForConfigChanges(binding: ActivityPluginBinding) = attach(binding)

    override fun onDetachedFromActivity() {
        detach()
        failPendingAuth()
    }

    private fun attach(binding: ActivityPluginBinding) {
        activityBinding = binding
        binding.addActivityResultListener(this)
    }

    private fun detach() {
        activityBinding?.removeActivityResultListener(this)
        activityBinding = null
    }

    // endregion

    // region ClerkHostApi

    override suspend fun configure(publishableKey: String) = guarded {
        // Not Clerk.publishableKey: Clerk stores the key before it validates it.
        val configuredKey = initializedKey
        if (configuredKey != null && configuredKey != publishableKey) {
            throw FlutterError("config_mismatch", "Clerk is already configured with a different key")
        }
        if (configuredKey == null) {
            try {
                Clerk.initialize(requireNotNull(appContext), publishableKey)
            } catch (e: IllegalArgumentException) {
                throw FlutterError("invalid_key", e.message)
            } catch (e: IllegalStateException) {
                throw FlutterError("invalid_key", e.message)
            }
            initializedKey = publishableKey
        }
        startStateUpdates()
    }

    override fun currentState(): AuthSnapshot {
        val user = Clerk.userFlow.value
        return snapshotOf(
            initialized = Clerk.isInitialized.value,
            status = Clerk.sessionFlow.value?.status,
            userId = user?.id,
            email = user?.primaryEmailAddress?.emailAddress,
            fullName = user?.let { listOfNotNull(it.firstName, it.lastName).joinToString(" ").ifBlank { null } },
            metadataJson = user?.publicMetadata?.toString(),
        )
    }

    override suspend fun presentAuth(): Boolean = guarded {
        if (Clerk.activeSession != null) return@guarded true
        if (pendingAuth != null) throw FlutterError("already_presenting", "AuthView is already open")
        val activity = activityBinding?.activity ?: throw FlutterError("no_activity", "No foreground Activity")
        suspendCancellableCoroutine { continuation ->
            pendingAuth = continuation
            continuation.invokeOnCancellation { pendingAuth = null }
            activity.startActivityForResult(Intent(activity, KinClerkAuthActivity::class.java), AUTH_REQUEST_CODE)
        }
    }

    override suspend fun getToken(template: String?, skipCache: Boolean): String? = guarded {
        val result = Clerk.auth.getToken(GetTokenOptions(template = template, skipCache = skipCache))
        (result as? ClerkResult.Success)?.value
    }

    override suspend fun reloadUser() = guarded {
        Clerk.refreshClient() // A failed refresh keeps the cached user.
        emitCurrentState()
    }

    override suspend fun retry() = guarded {
        // refreshClient alone never makes isInitialized true; that needs the environment too.
        if (Clerk.isInitialized.value) Clerk.refreshClient() else Clerk.reinitialize()
        emitCurrentState()
    }

    override suspend fun signOut() = guarded {
        Clerk.auth.signOut() // Clears the local session even when the server call fails.
        emitCurrentState()
    }

    // endregion

    override fun onActivityResult(requestCode: Int, resultCode: Int, data: Intent?): Boolean {
        if (requestCode != AUTH_REQUEST_CODE) return false
        val continuation = pendingAuth ?: return true
        pendingAuth = null
        if (resultCode == Activity.RESULT_OK) {
            // Dart must see the new state before the presentAuth future completes.
            scope.launch {
                emitCurrentState()
                continuation.resume(true)
            }
        } else {
            continuation.resume(false)
        }
        return true
    }

    private fun failPendingAuth() {
        val continuation = pendingAuth ?: return
        pendingAuth = null
        continuation.resumeWithException(FlutterError("cancelled", "Auth was cancelled before it finished"))
    }

    private fun startStateUpdates() {
        stateJob?.cancel()
        stateJob = scope.launch {
            combine(Clerk.isInitialized, Clerk.sessionFlow, Clerk.userFlow) { _, _, _ -> currentState() }
                .distinctUntilChanged()
                .collect { emit(it) }
        }
    }

    private suspend fun emitCurrentState() = emit(currentState())

    // Dart may not be listening (hot restart, engine teardown). A failed emit must not
    // crash the app or fail the command that triggered it; the next snapshot catches up.
    private suspend fun emit(snapshot: AuthSnapshot) {
        try {
            events?.onState(snapshot)
        } catch (e: CancellationException) {
            throw e
        } catch (e: Exception) {
            Log.w(TAG, "Could not emit auth state: ${e.javaClass.simpleName}")
        }
    }

    private suspend fun <T> guarded(block: suspend () -> T): T =
        try {
            block()
        } catch (e: CancellationException) {
            throw e
        } catch (e: Throwable) {
            throw asFlutterError(e)
        }

    private companion object {
        const val TAG = "KinWorkspace"
        const val AUTH_REQUEST_CODE = 7301

        /** Process-wide, like Clerk itself: set only once `Clerk.initialize` has returned normally. */
        @Volatile
        var initializedKey: String? = null
    }
}
