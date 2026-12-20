// SPDX-FileCopyrightText: 2026 ybblab
// SPDX-License-Identifier: Apache-2.0

package com.ybblab.ddremote.ui

import android.app.KeyguardManager
import android.content.Context
import android.hardware.biometrics.BiometricManager
import android.hardware.biometrics.BiometricManager.Authenticators
import android.hardware.biometrics.BiometricPrompt
import android.os.CancellationSignal
import android.util.Log
import java.util.concurrent.atomic.AtomicBoolean
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.verticalScroll
import androidx.compose.runtime.Composable
import androidx.compose.ui.Modifier
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.unit.dp
import com.ybblab.ddremote.R
import com.ybblab.ddremote.RemoteApp

/**
 * Silent edition: there is no access password to set or change. A device pairs once with the pairing code and
 * then goes straight in with its pairing token (on the tailnet route, from the same Tailscale account).
 * This page only explains that; removing a device in the device list is how access is revoked.
 */
@Composable
fun PasswordScreen(app: RemoteApp, onBack: () -> Unit, setup: Boolean = false, onNext: () -> Unit = {}) {
    SubScreen(stringResource(R.string.ui_password_title), onBack = onBack) { padding ->
        Column(Modifier.padding(padding).verticalScroll(rememberScrollState()).padding(horizontal = 16.dp, vertical = 8.dp)) {
            Card {
                InfoRuleItem(
                    stringResource(R.string.ui_password_off_title),
                    stringResource(R.string.ui_password_off_desc),
                )
            }
            GroupFooter(stringResource(R.string.ui_password_off_footer))
        }
    }
}

/**
 * Picks the safest authenticator mask for [BiometricPrompt]: combine strong biometrics with device credential only
 * when strong biometrics are actually ready; otherwise go straight to device credential to avoid OEM combined-dialog hangs.
 */
internal fun preferredOwnerAuthenticators(strongBiometricStatus: Int, credentialOnly: Boolean): Int =
    if (!credentialOnly && strongBiometricStatus == BiometricManager.BIOMETRIC_SUCCESS) {
        Authenticators.BIOMETRIC_STRONG or Authenticators.DEVICE_CREDENTIAL
    } else {
        Authenticators.DEVICE_CREDENTIAL
    }

/** Verifies the owner with a secure screen lock or biometrics before [onConfirmed]. */
internal fun confirmOwner(
    context: Context,
    title: String,
    credentialOnly: Boolean = false,
    onCancelled: () -> Unit = {},
    onConfirmed: () -> Unit,
): CancellationSignal? {
    val keyguard = context.getSystemService(KeyguardManager::class.java)
    if (keyguard?.isDeviceSecure != true) {
        onCancelled()
        return null
    }
    val strongStatus = runCatching {
        context.getSystemService(BiometricManager::class.java)?.canAuthenticate(Authenticators.BIOMETRIC_STRONG)
    }.getOrNull() ?: BiometricManager.BIOMETRIC_ERROR_NO_HARDWARE
    val authenticators = preferredOwnerAuthenticators(strongStatus, credentialOnly)
    val signal = CancellationSignal()
    val finished = AtomicBoolean(false)
    val complete: (() -> Unit) -> Unit = { action ->
        if (finished.compareAndSet(false, true)) action()
    }
    val started = runCatching {
        BiometricPrompt.Builder(context)
            .setTitle(title)
            .setAllowedAuthenticators(authenticators)
            .build()
            .authenticate(signal, context.mainExecutor, object : BiometricPrompt.AuthenticationCallback() {
                override fun onAuthenticationSucceeded(result: BiometricPrompt.AuthenticationResult) = complete(onConfirmed)
                override fun onAuthenticationError(errorCode: Int, errString: CharSequence?) = complete(onCancelled)
            })
    }
    if (started.isFailure) {
        Log.w("DDRemote", "Owner verification could not start (${started.exceptionOrNull()?.javaClass?.simpleName})")
        complete(onCancelled)
        return null
    }
    return signal
}

/** The access password's state in a word, for the settings row. */
@Composable
internal fun passwordState(app: RemoteApp): String = stringResource(R.string.ui_password_on)
