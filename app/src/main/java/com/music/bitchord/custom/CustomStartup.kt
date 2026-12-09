package com.music.bitchord.custom

import android.app.Application
import android.content.Context
import android.content.Intent
import com.music.bitchord.data.AppProxyKind
import com.music.bitchord.data.AppProxyStartup
import com.music.bitchord.proxy.AppProxyRelaunchActivity
import com.music.bitchord.proxy.AppProxySettingsActivity
import com.music.bitchord.proxy.AppProxyStore
import com.music.bitchord.proxy.AppWireGuard
import com.music.bitchord.proxy.WireGuardProfileStore

/**
 * Everything this fork does at process start, behind one call.
 *
 * The fork's code is kept out of upstream's files wherever it can be: each
 * line added there is a place the next upstream release can conflict with.
 * So `BitChordApplication` carries a single line that calls [onProcessStart],
 * and what that line means is written here instead.
 */
object CustomStartup {

    /**
     * First thing in `Application.onCreate`, before any client or setting.
     *
     * False means this is the one-shot `:proxy_relaunch` process, whose only job
     * is to end the old main process and start a new one with the newly
     * imported profile. It must not start native WireGuard, the player,
     * WorkManager or anything account-shaped, so the caller returns at once.
     */
    fun onProcessStart(app: Application): Boolean {
        if (AppProxyRelaunchActivity.isRelaunchProcess(app)) return false
        // Before InnerTube, playback, downloads and artwork build their clients:
        // the route is frozen the moment the first of them does.
        val selected = AppProxyStore.read(app)
        val tunnel = AppWireGuard.startAtProcessLaunch(app, selected)
        AppProxyStartup.configure(tunnel.route, tunnel.proxyAuthorization)
        CustomSettings.init(app)
        return true
    }

    /**
     * Whether the route the user selected is the one this process started on.
     *
     * Importing a .conf does not make the running process safe to sign in from;
     * only a process that started the native tunnel is. Onboarding opens on its
     * proxy page until this is true.
     */
    fun proxyReady(context: Context): Boolean {
        val selected = AppProxyStore.read(context)
        val active = AppProxyStartup.route
        return when (selected.kind) {
            AppProxyKind.WIREGUARD_LOCAL ->
                WireGuardProfileStore.hasProfile(context) &&
                    AppWireGuard.isReady &&
                    active.kind == AppProxyKind.WIREGUARD_LOCAL
            AppProxyKind.DIRECT -> active.kind == AppProxyKind.DIRECT
            else -> active == selected
        }
    }

    fun openProxySettings(context: Context) {
        context.startActivity(Intent(context, AppProxySettingsActivity::class.java))
    }
}
