package com.music.bitchord.data

import okhttp3.Authenticator
import okhttp3.OkHttpClient
import java.net.InetSocketAddress
import java.net.Proxy

/** Per-process route. */
enum class AppProxyKind { DIRECT, HTTP, SOCKS5, WIREGUARD_LOCAL }

data class AppProxyRoute(
    val kind: AppProxyKind = AppProxyKind.DIRECT,
    val host: String = "",
    val port: Int = 0,
) {
    fun validated(): AppProxyRoute {
        if (kind == AppProxyKind.DIRECT) {
            require(host.isEmpty() && port == 0) { "Direct mode cannot specify a proxy" }
            return this
        }
        require(port in 1..65535) { "Proxy port must be 1..65535" }
        require(host.isNotBlank() && host == host.trim()) { "Invalid proxy host" }
        require(host.none { it.isWhitespace() || it == '/' || it == '@' || it == '#' || it.code < 33 || it.code == 127 }) { "Enter a host, not a URL" }
        require(!host.contains("://")) { "Enter a host, not a URL" }
        if (kind == AppProxyKind.WIREGUARD_LOCAL) {
            require(host == "127.0.0.1" || host == "::1") { "WireGuard listener must use loopback" }
        }
        return this
    }

    fun javaProxy(): Proxy = when (validated().kind) {
        AppProxyKind.DIRECT -> Proxy.NO_PROXY
        AppProxyKind.HTTP, AppProxyKind.WIREGUARD_LOCAL ->
            Proxy(Proxy.Type.HTTP, InetSocketAddress(host, port))
        AppProxyKind.SOCKS5 ->
            Proxy(Proxy.Type.SOCKS, InetSocketAddress.createUnresolved(host, port))
    }

    companion object {
        val DIRECT = AppProxyRoute()
        /** Invalid saved proxy settings must never silently fall back to the Internet. */
        val FAIL_CLOSED = AppProxyRoute(AppProxyKind.HTTP, "127.0.0.1", 9)
    }
}

/**
 * The route this process sends its traffic through, chosen once at launch.
 *
 * It lives here rather than inside [Http] so that the upstream file needs a
 * single added line: [Http] builds its clients as plain `val`s, which means the
 * route has to be known before anything touches that object. The application
 * calls [configure] first thing in `onCreate`, and every client that should
 * follow the route passes its builder through [applyTo].
 *
 * There is no way to change the route afterwards. A client already built keeps
 * its connections, so a later change would leave part of the app on the old
 * route without saying so; changing proxy means restarting the process.
 */
object AppProxyStartup {
    @Volatile private var configured: AppProxyRoute = AppProxyRoute.DIRECT
    @Volatile private var proxyAuthorization: String? = null
    @Volatile private var applied = false

    /** The route in force. [AppProxyRoute.DIRECT] until [configure] says otherwise. */
    val route: AppProxyRoute
        get() = configured

    @Synchronized
    fun configure(route: AppProxyRoute, proxyAuthorization: String? = null) {
        check(!applied) { "Proxy changes require restarting BitChord" }
        val validated = route.validated()
        require(validated.kind != AppProxyKind.WIREGUARD_LOCAL || !proxyAuthorization.isNullOrBlank()) {
            "An authenticated local WireGuard proxy requires a startup credential"
        }
        configured = validated
        this.proxyAuthorization = proxyAuthorization
    }

    /**
     * Puts [builder] on the configured route. From here on the route is frozen.
     *
     * Call it last, after everything else that sets a proxy or a proxy
     * authenticator on the builder: OkHttp keeps the last authenticator set,
     * and upstream's own proxy feature (ProxyRouter) sets one too. An explicit
     * proxy outranks upstream's ProxySelector wherever it is set.
     */
    @Synchronized
    fun applyTo(builder: OkHttpClient.Builder): OkHttpClient.Builder {
        applied = true
        return install(builder, configured, proxyAuthorization)
    }

    /** [applyTo] without the process-wide state, so the routing can be tested. */
    internal fun install(
        builder: OkHttpClient.Builder,
        route: AppProxyRoute,
        proxyAuthorization: String?,
    ): OkHttpClient.Builder {
        if (route.kind != AppProxyKind.DIRECT) builder.proxy(route.javaProxy())
        // WireGuard's loopback listener requires per-process Basic auth.
        // OkHttp answers *proxy* 407 challenges, never sends the credential
        // as an Authorization header to Google/YouTube origins.
        if (route.kind == AppProxyKind.WIREGUARD_LOCAL) {
            builder.proxyAuthenticator(Authenticator { _, response ->
                val secret = proxyAuthorization ?: return@Authenticator null
                if (response.request.header("Proxy-Authorization") == secret) {
                    null
                } else {
                    response.request.newBuilder()
                        .header("Proxy-Authorization", secret)
                        .build()
                }
            })
        }
        return builder
    }
}
