package com.kinex.kin_workspace

import android.app.Activity
import android.os.Bundle
import androidx.activity.ComponentActivity
import androidx.activity.compose.setContent
import com.clerk.ui.auth.AuthMode
import com.clerk.ui.auth.AuthView

/**
 * Hosts Clerk's AuthView in its own Activity, so a configuration change does not
 * cancel a sign-in. The default result is RESULT_CANCELED (back button, system kill).
 */
class KinClerkAuthActivity : ComponentActivity() {
    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        setContent {
            AuthView(
                mode = AuthMode.SignIn,
                isDismissible = true,
                onDismiss = { finishWith(Activity.RESULT_CANCELED) },
                onAuthComplete = { finishWith(Activity.RESULT_OK) },
            )
        }
    }

    private fun finishWith(result: Int) {
        setResult(result)
        finish()
    }
}
