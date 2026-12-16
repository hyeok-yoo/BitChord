package com.music.bitchord.custom

import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.setValue
import androidx.lifecycle.compose.collectAsStateWithLifecycle
import com.music.bitchord.data.model.PlaybackSourceType
import com.music.bitchord.data.model.Song
import com.music.bitchord.data.model.UserPlaylist
import com.music.bitchord.ui.MainViewModel
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.Job
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.delay
import kotlinx.coroutines.launch

/*
 * Compose state the fork needs inside MainActivity's BitChordApp.
 *
 * It is here, not inline, for a hard reason: BitChordApp compiles to a single
 * JVM method that upstream keeps within about 1 KB of the 64 KB limit, and
 * every statement written directly in its body counts against that. Past the
 * limit the app does not compile ("Method too large"). So the fork puts one
 * call per feature in that body and keeps the code here.
 */

/**
 * The song a tap just asked for, shown in the player before Media3 has it.
 *
 * UI-only: never sent into Media3 or a stream resolver. It stops being shown
 * once playback reaches that song, and is dropped after four seconds either
 * way, so a refused or failed session command cannot leave a fake Now Playing
 * track on screen.
 *
 * An object rather than state remembered in BitChordApp, because of the size
 * limit described above: [show] is called from click handlers, and [shown]
 * costs the body one call.
 */
internal object TapPreview {
    private var pending by mutableStateOf<Song?>(null)
    @Volatile private var reached = false
    private val scope = CoroutineScope(SupervisorJob() + Dispatchers.Main.immediate)
    private var expiry: Job? = null

    fun show(song: Song) {
        reached = false
        pending = song
        expiry?.cancel()
        expiry = scope.launch {
            delay(4_000)
            pending = null
        }
    }

    /** What the player should show while [playing] is what Media3 has. */
    fun shown(playing: Song?): Song? {
        val preview = pending ?: return playing
        if (playing?.videoId == preview.videoId) reached = true
        return if (reached) playing else preview
    }
}

/** Whether Replay is hidden, as state the caller recomposes on. */
@Composable
internal fun hideReplay(): Boolean {
    val hidden by CustomSettings.hideReplay.collectAsStateWithLifecycle()
    return hidden
}

/**
 * The playlist a song menu may offer "Remove from this playlist" for.
 *
 * On a playlist page it is that page's playlist, as upstream has it. In Now
 * Playing it is the playlist the *playing queue* came from, not the page that
 * happens to be underneath, and only once the account is known to own it.
 * Either way the row must carry this occurrence's setVideoId, so a duplicate
 * entry is never the one removed.
 */
@Composable
internal fun editablePlaylistFor(
    viewModel: MainViewModel,
    song: Song,
    fromPlayer: Boolean,
    pageBrowseId: String?,
): UserPlaylist? {
    val playbackPlaylistId = song.playbackSourceId?.takeIf {
        fromPlayer && song.playbackSourceType == PlaybackSourceType.BROWSE &&
            it.startsWith("VL") && song.setVideoId != null
    }
    val playlists by viewModel.playlists.collectAsStateWithLifecycle()
    val playlistOwnership by viewModel.playlistOwned.collectAsStateWithLifecycle()
    LaunchedEffect(playbackPlaylistId, playlists) {
        if (playbackPlaylistId != null) {
            viewModel.loadPlaylists()
            if (playlists.any { it.browseId == playbackPlaylistId }) {
                viewModel.resolvePlaylistOwnership(playbackPlaylistId)
            }
        }
    }
    return (if (fromPlayer) playbackPlaylistId else pageBrowseId)
        ?.takeIf { song.setVideoId != null }
        ?.let(viewModel::editablePlaylist)
        ?.takeIf { !fromPlayer || playlistOwnership[it.browseId] == true }
}
