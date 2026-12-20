// SPDX-FileCopyrightText: 2026 ybblab
// SPDX-License-Identifier: Apache-2.0

package com.ybblab.ddremote.ui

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

/** The access password's state in a word, for the settings row. */
@Composable
internal fun passwordState(app: RemoteApp): String = stringResource(R.string.ui_password_on)
