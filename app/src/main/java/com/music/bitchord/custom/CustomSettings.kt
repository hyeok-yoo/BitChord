package com.music.bitchord.custom

import android.content.Context
import android.content.SharedPreferences
import com.music.bitchord.data.innertube.PlaybackTracker
import com.music.bitchord.data.stats.ListeningRecorder
import kotlinx.coroutines.flow.MutableStateFlow

/**
 * The settings this fork adds, kept out of upstream's `AppSettings`.
 *
 * `AppSettings` is one of the files upstream changes most, and a setting there
 * is five separate edits (the flow, the read, the setter, the key, the row).
 * Here they cost upstream's file nothing.
 *
 * They are stored in the same preference file under the same keys as when they
 * lived in `AppSettings`, so values saved by earlier builds still apply and the
 * settings export and import carry them without knowing they exist.
 */
object CustomSettings {

    /** Open Now Playing on song tap by default; explicit user choices still persist. */
    val openFullPlayerOnSongTap = MutableStateFlow(true)

    /** Nothing is recorded: not to YouTube Music, not to local Replay, not to search history. */
    val pauseListeningHistory = MutableStateFlow(false)

    /** Replay is not shown, and local listening stops shaping Home's picks. */
    val hideReplay = MutableStateFlow(false)

    private var prefs: SharedPreferences? = null

    // A field, not a lambda at the call site: SharedPreferences holds its
    // listeners weakly, and an unreferenced one stops being called.
    private val listener = SharedPreferences.OnSharedPreferenceChangeListener { _, key ->
        // Null is a clear(), which is how a settings import starts.
        if (key == null || key in KEYS) load()
    }

    fun init(context: Context) {
        val opened = context.getSharedPreferences(PREFS, Context.MODE_PRIVATE)
        prefs = opened
        load()
        opened.registerOnSharedPreferenceChangeListener(listener)
    }

    private fun load() {
        val prefs = prefs ?: return
        openFullPlayerOnSongTap.value = prefs.getBoolean(KEY_OPEN_FULL_PLAYER_ON_SONG_TAP, true)
        pauseListeningHistory.value = prefs.getBoolean(KEY_PAUSE_LISTENING_HISTORY, false)
        hideReplay.value = prefs.getBoolean(KEY_HIDE_REPLAY, false)
    }

    fun setOpenFullPlayerOnSongTap(value: Boolean) {
        openFullPlayerOnSongTap.value = value
        prefs?.edit()?.putBoolean(KEY_OPEN_FULL_PLAYER_ON_SONG_TAP, value)?.apply()
    }

    fun setPauseListeningHistory(value: Boolean) {
        pauseListeningHistory.value = value
        prefs?.edit()?.putBoolean(KEY_PAUSE_LISTENING_HISTORY, value)?.apply()
        if (value) {
            // Whatever is playing right now is covered too, not just the next track.
            PlaybackTracker.cancelSession()
            ListeningRecorder.onStopped()
        }
    }

    fun setHideReplay(value: Boolean) {
        hideReplay.value = value
        prefs?.edit()?.putBoolean(KEY_HIDE_REPLAY, value)?.apply()
    }

    /** AppSettings' own file; see the class comment. */
    private const val PREFS = "bitchord_settings"
    private const val KEY_OPEN_FULL_PLAYER_ON_SONG_TAP = "open_full_player_on_song_tap"
    private const val KEY_PAUSE_LISTENING_HISTORY = "pause_listening_history"
    private const val KEY_HIDE_REPLAY = "hide_replay"
    private val KEYS = setOf(
        KEY_OPEN_FULL_PLAYER_ON_SONG_TAP,
        KEY_PAUSE_LISTENING_HISTORY,
        KEY_HIDE_REPLAY,
    )
}
