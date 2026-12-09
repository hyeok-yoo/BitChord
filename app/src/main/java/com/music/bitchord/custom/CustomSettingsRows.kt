package com.music.bitchord.custom

import android.widget.Toast
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.rounded.DeleteSweep
import androidx.compose.material.icons.rounded.Fullscreen
import androidx.compose.material.icons.rounded.History
import androidx.compose.material.icons.rounded.VisibilityOff
import androidx.compose.material.icons.rounded.Wifi
import androidx.compose.material3.AlertDialog
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.setValue
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.res.stringResource
import androidx.lifecycle.compose.collectAsStateWithLifecycle
import com.music.bitchord.R
import com.music.bitchord.data.stats.ListeningStats
import com.music.bitchord.ui.components.IosSwitch
import com.music.bitchord.ui.screens.SettingsRow
import kotlinx.coroutines.launch

/**
 * One row this fork adds to Settings: what the search field matches it by, and
 * what it draws.
 *
 * The Settings screen keeps its rows in a private DSL, so a row cannot add
 * itself from another file. Instead the screen walks one of the lists below
 * with a single line at the place the rows belong,
 *
 *     CustomSettingsRows.privacy.forEach { r -> val t = r.title(); row(t, *r.keywords) { r.content(t) } }
 *
 * and each row brings its own state with it, so nothing else in that file
 * (imports, collected flows, dialog flags) has to know about it.
 */
internal class CustomSettingsRow(
    val title: @Composable () -> String,
    val keywords: Array<String>,
    val content: @Composable (title: String) -> Unit,
)

internal object CustomSettingsRows {

    /** Under Audio quality, after Sources. */
    val network = listOf(
        CustomSettingsRow(
            title = { "App-local proxy" },
            keywords = arrayOf("proxy", "socks5", "http", "wireguard"),
        ) { title ->
            val context = LocalContext.current
            SettingsRow(
                icon = Icons.Rounded.Wifi,
                title = title,
                subtitle = "HTTP / SOCKS5 (restart required)",
                onClick = { CustomStartup.openProxySettings(context) },
            )
        },
    )

    /** Under Your data, after Replay. */
    val privacy = listOf(
        CustomSettingsRow(
            title = { stringResource(R.string.custom_pause_listening_history) },
            keywords = arrayOf("privacy", "incognito", "history", "pause"),
        ) { title ->
            val paused by CustomSettings.pauseListeningHistory.collectAsStateWithLifecycle()
            SettingsRow(
                icon = Icons.Rounded.History,
                title = title,
                subtitle = stringResource(R.string.custom_pause_listening_history_subtitle),
                trailing = {
                    IosSwitch(
                        checked = paused,
                        onCheckedChange = CustomSettings::setPauseListeningHistory,
                    )
                },
                onClick = { CustomSettings.setPauseListeningHistory(!paused) },
            )
        },
        CustomSettingsRow(
            title = { stringResource(R.string.custom_hide_replay) },
            keywords = arrayOf("replay", "experience", "hide", "privacy"),
        ) { title ->
            val hidden by CustomSettings.hideReplay.collectAsStateWithLifecycle()
            SettingsRow(
                icon = Icons.Rounded.VisibilityOff,
                title = title,
                subtitle = stringResource(R.string.custom_hide_replay_subtitle),
                trailing = {
                    IosSwitch(
                        checked = hidden,
                        onCheckedChange = CustomSettings::setHideReplay,
                    )
                },
                onClick = { CustomSettings.setHideReplay(!hidden) },
            )
        },
        CustomSettingsRow(
            title = { stringResource(R.string.custom_clear_listening_stats) },
            keywords = arrayOf("replay", "clear", "reset", "delete", "history"),
        ) { title ->
            val context = LocalContext.current
            val scope = rememberCoroutineScope()
            var confirm by remember { mutableStateOf(false) }
            SettingsRow(
                icon = Icons.Rounded.DeleteSweep,
                title = title,
                subtitle = stringResource(R.string.custom_clear_listening_stats_subtitle),
                onClick = { confirm = true },
            )
            if (confirm) {
                AlertDialog(
                    onDismissRequest = { confirm = false },
                    title = { Text(stringResource(R.string.custom_clear_listening_stats_title)) },
                    text = { Text(stringResource(R.string.custom_clear_listening_stats_warning)) },
                    confirmButton = {
                        TextButton(onClick = {
                            confirm = false
                            scope.launch {
                                ListeningStats.clearCurrentScope()
                                Toast.makeText(
                                    context,
                                    context.getString(R.string.custom_clear_listening_stats_done),
                                    Toast.LENGTH_SHORT,
                                ).show()
                            }
                        }) {
                            Text(stringResource(R.string.clear))
                        }
                    },
                    dismissButton = {
                        TextButton(onClick = { confirm = false }) {
                            Text(stringResource(R.string.cancel))
                        }
                    },
                )
            }
        },
    )

    /** At the top of Miscellaneous. */
    val player = listOf(
        CustomSettingsRow(
            title = { stringResource(R.string.fourpril_open_full_player_on_tap) },
            keywords = arrayOf("player", "mini player", "full player", "now playing", "tap"),
        ) { title ->
            val openFull by CustomSettings.openFullPlayerOnSongTap.collectAsStateWithLifecycle()
            SettingsRow(
                icon = Icons.Rounded.Fullscreen,
                title = title,
                subtitle = stringResource(R.string.fourpril_open_full_player_on_tap_subtitle),
                trailing = {
                    IosSwitch(
                        checked = openFull,
                        onCheckedChange = CustomSettings::setOpenFullPlayerOnSongTap,
                    )
                },
                onClick = { CustomSettings.setOpenFullPlayerOnSongTap(!openFull) },
            )
        },
    )
}
