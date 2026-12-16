package com.music.bitchord.data

import java.net.Proxy
import kotlin.test.Test
import kotlin.test.assertEquals
import kotlin.test.assertFailsWith

class AppProxyRouteTest {
    @Test fun supportsNetworkRoutes() {
        assertEquals(Proxy.Type.DIRECT, AppProxyRoute.DIRECT.javaProxy().type())
        assertEquals(Proxy.Type.HTTP, AppProxyRoute(AppProxyKind.HTTP, "proxy.example", 8080).javaProxy().type())
        assertEquals(Proxy.Type.SOCKS, AppProxyRoute(AppProxyKind.SOCKS5, "proxy.example", 1080).javaProxy().type())
        assertEquals(Proxy.Type.HTTP, AppProxyRoute(AppProxyKind.WIREGUARD_LOCAL, "127.0.0.1", 8080).javaProxy().type())
    }

    @Test fun rejectsInvalidEndpoints() {
        for (route in listOf(
            AppProxyRoute(AppProxyKind.HTTP, "https://proxy.example", 443),
            AppProxyRoute(AppProxyKind.HTTP, "proxy.example/path", 443),
            AppProxyRoute(AppProxyKind.HTTP, "proxy.example", 0),
            AppProxyRoute(AppProxyKind.SOCKS5, "bad host", 1080),
            AppProxyRoute(AppProxyKind.WIREGUARD_LOCAL, "203.0.113.1", 1080),
        )) assertFailsWith<IllegalArgumentException> { route.validated() }
    }

    @Test fun corruptSavedRouteFailsClosed() {
        assertEquals("127.0.0.1", AppProxyRoute.FAIL_CLOSED.host)
        assertEquals(Proxy.Type.HTTP, AppProxyRoute.FAIL_CLOSED.javaProxy().type())
    }

    /** Once a client exists on a route, a later change must fail rather than apply to some clients only. */
    @Test fun routeIsFrozenOnceAClientIsBuilt() {
        val client = AppProxyStartup.applyTo(okhttp3.OkHttpClient.Builder()).build()
        assertEquals(null, client.proxy)
        assertFailsWith<IllegalStateException> {
            AppProxyStartup.configure(AppProxyRoute(AppProxyKind.HTTP, "proxy.example", 8080))
        }
        assertEquals(AppProxyRoute.DIRECT, AppProxyStartup.route)
    }

    /**
     * Upstream's own proxy feature installs a ProxySelector and a proxy
     * authenticator on the shared client. With a WireGuard route the fork's
     * proxy and its credential must still be the ones in force.
     */
    @Test fun wireGuardRouteOutranksUpstreamProxySetup() {
        FakeProxy("Basic c2VjcmV0").use { proxy ->
            val client = AppProxyStartup.install(
                upstreamProxySetup(okhttp3.OkHttpClient.Builder()),
                AppProxyRoute(AppProxyKind.WIREGUARD_LOCAL, "127.0.0.1", proxy.port),
                "Basic c2VjcmV0",
            ).build()
            assertEquals(200, client.get("http://origin.invalid/"))
            assertEquals(true, proxy.authorized)
        }
    }

    /** Why Http.kt applies the fork's route last: set first, the credential is replaced and the tunnel answers 407. */
    @Test fun routeAppliedBeforeUpstreamProxySetupLosesItsCredential() {
        FakeProxy("Basic c2VjcmV0").use { proxy ->
            val client = upstreamProxySetup(
                AppProxyStartup.install(
                    okhttp3.OkHttpClient.Builder(),
                    AppProxyRoute(AppProxyKind.WIREGUARD_LOCAL, "127.0.0.1", proxy.port),
                    "Basic c2VjcmV0",
                ),
            ).build()
            assertEquals(407, client.get("http://origin.invalid/"))
            assertEquals(false, proxy.authorized)
        }
    }

    /** What upstream's Http.kt puts on the shared client. */
    private fun upstreamProxySetup(builder: okhttp3.OkHttpClient.Builder) = builder
        .proxySelector(com.music.bitchord.data.proxy.ProxyRouter.selector)
        .proxyAuthenticator(com.music.bitchord.data.proxy.ProxyRouter.proxyAuthenticator)
        .addInterceptor(com.music.bitchord.data.proxy.ProxyRouter.failClosedInterceptor)

    private fun okhttp3.OkHttpClient.get(url: String): Int =
        newCall(okhttp3.Request.Builder().url(url).build()).execute().use { it.code }

    /** A loopback HTTP proxy that answers 407 until it is shown [secret], like the WireGuard listener. */
    private class FakeProxy(private val secret: String) : AutoCloseable {
        private val server = java.net.ServerSocket(0, 16, java.net.InetAddress.getByName("127.0.0.1"))
        val port: Int get() = server.localPort
        @Volatile var authorized = false

        init {
            kotlin.concurrent.thread(isDaemon = true) {
                while (true) {
                    val socket = try { server.accept() } catch (_: java.io.IOException) { return@thread }
                    socket.use {
                        val reader = it.getInputStream().bufferedReader(Charsets.ISO_8859_1)
                        val headers = generateSequence { reader.readLine() }.takeWhile { line -> line.isNotEmpty() }.toList()
                        val ok = headers.any { h -> h.equals("Proxy-Authorization: $secret", ignoreCase = true) }
                        if (ok) authorized = true
                        val head = if (ok) "HTTP/1.1 200 OK" else
                            "HTTP/1.1 407 Proxy Authentication Required\r\nProxy-Authenticate: Basic realm=\"wg\""
                        it.getOutputStream().write("$head\r\nContent-Length: 0\r\nConnection: close\r\n\r\n".toByteArray())
                        it.getOutputStream().flush()
                    }
                }
            }
        }

        override fun close() = server.close()
    }
}
