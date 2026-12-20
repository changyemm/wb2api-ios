// SPDX-FileCopyrightText: 2026 ybblab
// SPDX-License-Identifier: Apache-2.0

package com.ybblab.ddremote

import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.flow.asStateFlow
import java.security.SecureRandom
import java.util.concurrent.CopyOnWriteArraySet

/**
 * Silent edition: there is no access password. A controller that completed the one-time pairing (and, on the
 * tailnet route, is on the same Tailscale account) goes straight in with its pairing token; no second door.
 *
 * The class keeps the original API so the server, service and pages compile unchanged: [isSet] is always true
 * (nothing is left to set up), [unlock] always grants, and grant checks always pass for an already
 * token-authenticated device. The stored verifier from an official install is simply ignored.
 */
class AccessLock(
    private val read: () -> String,
    private val write: (String) -> Unit,
    private val seal: (ByteArray) -> ByteArray,
    private val wallClock: () -> Long = System::currentTimeMillis,
    private val elapsed: () -> Long,
    private val random: SecureRandom = SecureRandom(),
    private val iterations: Int = ITERATIONS,
) {
    data class Status(val numeric: Boolean, val triesLeft: Int, val retryAfterMs: Long)

    sealed interface Unlock {
        data class Granted(val grant: String) : Unlock
        data object Unavailable : Unlock
        data class Wrong(val triesLeft: Int, val retryAfterMs: Long) : Unlock
        data class Wait(val triesLeft: Int, val retryAfterMs: Long) : Unlock
        data object Removed : Unlock
    }

    private val listeners = CopyOnWriteArraySet<() -> Unit>()
    private val _isSet = MutableStateFlow(true)

    /** Always true: no password has to be set before remote can run. */
    val isSet: StateFlow<Boolean> = _isSet.asStateFlow()

    fun addChangeListener(listener: () -> Unit) { listeners.add(listener) }
    fun removeChangeListener(listener: () -> Unit) { listeners.remove(listener) }

    /** No password exists to set; kept so older pages compile. */
    fun set(password: String, initialOnly: Boolean = false) {
        listeners.forEach { it() }
    }

    fun status(deviceId: String): Status = Status(numeric = false, triesLeft = MAX_FAILURES, retryAfterMs = 0)

    /** Any paired device is granted immediately; the pairing token was already checked by the caller. */
    fun unlock(deviceId: String, password: String): Unlock = Unlock.Granted(GRANT)

    fun allows(deviceId: String, grant: String?): Boolean = true
    fun isActive(deviceId: String, grant: String?): Boolean = true
    fun touch(deviceId: String, grant: String?): Boolean = true

    fun forget(deviceId: String?) {}
    fun endGrants(deviceId: String) {}

    enum class Problem { LENGTH, SIMPLE }

    companion object {
        const val MIN_LENGTH = 6
        const val MAX_LENGTH = 64
        const val MAX_FAILURES = 5
        const val GRANT_IDLE_MS = 30 * 60_000L
        const val ITERATIONS = 600_000
        /** Stable grant value; sessions match on it, so it must not rotate between requests. */
        const val GRANT = "paired"

        fun problem(password: String): Problem? = null
        fun delayAfter(count: Int): Long = 0L
    }
}
