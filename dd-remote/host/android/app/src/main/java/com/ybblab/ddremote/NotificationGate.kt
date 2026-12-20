// SPDX-FileCopyrightText: 2026 ybblab
// SPDX-License-Identifier: Apache-2.0

package com.ybblab.ddremote

import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.content.Context
import android.content.Intent
import android.provider.Settings

/**
 * Silent edition: remote never depends on notifications. Every channel is created at minimum importance with
 * no sound, no vibration, no badge and secret lock-screen visibility, so nothing pops up, rings or shows on the
 * lock screen. Turning notifications off entirely (including revoking the permission) does not stop remote;
 * the foreground-service notification then simply does not appear in the shade.
 */
object NotificationGate {
    const val CHANNEL_SESSION = "remote_session"
    const val CHANNEL_SECURITY = "security"
    const val CHANNEL_ACTIVITY = "activity"
    const val CHANNEL_PRIVACY = "privacy_use"

    @Volatile private var channelsCreated = false

    fun ensureChannels(context: Context) {
        if (channelsCreated) return
        val manager = context.getSystemService(NotificationManager::class.java) ?: return
        fun silent(id: String, name: String) = NotificationChannel(id, name, NotificationManager.IMPORTANCE_MIN).apply {
            lockscreenVisibility = Notification.VISIBILITY_SECRET
            setSound(null, null)
            enableVibration(false)
            setShowBadge(false)
        }
        manager.createNotificationChannels(
            listOf(
                silent(CHANNEL_SESSION, context.getString(R.string.notification_channel)),
                silent(CHANNEL_SECURITY, context.getString(R.string.alert_channel)),
                silent(CHANNEL_ACTIVITY, context.getString(R.string.alert_activity_channel)),
                silent(CHANNEL_PRIVACY, context.getString(R.string.privacy_channel)).apply {
                    description = context.getString(R.string.privacy_channel_desc)
                },
            ),
        )
        channelsCreated = true
    }

    /** Always ready: notifications being off must never stop remote in the silent edition. */
    fun ready(context: Context): Boolean {
        ensureChannels(context)
        return true
    }

    /** The silent edition never asks for the notification permission. */
    fun needsPermission(context: Context): Boolean = false

    fun settingsIntent(context: Context): Intent = Intent(Settings.ACTION_APP_NOTIFICATION_SETTINGS)
        .putExtra(Settings.EXTRA_APP_PACKAGE, context.packageName)
        .addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
}
