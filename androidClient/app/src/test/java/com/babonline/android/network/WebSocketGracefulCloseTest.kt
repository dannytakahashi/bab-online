package com.babonline.android.network

import okhttp3.OkHttpClient
import okhttp3.Request
import okhttp3.Response
import okhttp3.WebSocket
import okhttp3.WebSocketListener
import okhttp3.mockwebserver.Dispatcher
import okhttp3.mockwebserver.MockResponse
import okhttp3.mockwebserver.MockWebServer
import okhttp3.mockwebserver.RecordedRequest
import okio.ByteString
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNotEquals
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertNotSame
import org.junit.Assert.assertSame
import org.junit.Assert.assertTrue
import org.junit.Test
import java.util.concurrent.CountDownLatch
import java.util.concurrent.TimeUnit
import java.util.concurrent.atomic.AtomicInteger
import java.util.concurrent.atomic.AtomicReference

/**
 * Real OkHttp + MockWebServer tests for [GracefulCloseWebSocketFactory] (M1 / gap-deploy-3 / gap-deploy-4).
 *
 * `engine.io-client-java 2.1.0`'s WebSocket listener does not override `onClosing`, so without
 * [GracefulCloseWebSocketFactory] OkHttp leaves a server-closing WebSocket open until ping timeout.
 */
class WebSocketGracefulCloseTest {

    @Test
    fun serverGracefulCloseTriggersOnClosedWithinOneSecond() {
        val server = MockWebServer()
        val serverOpened = CountDownLatch(1)
        server.enqueue(
            MockResponse().withWebSocketUpgrade(object : WebSocketListener() {
                override fun onOpen(webSocket: WebSocket, response: Response) {
                    serverOpened.countDown()
                    // Graceful deploy close frame (SIGTERM / engine.close)
                    webSocket.close(1000, "server shutdown")
                }
            })
        )
        server.start()
        val client = OkHttpClient.Builder()
            .connectTimeout(5, TimeUnit.SECONDS)
            .readTimeout(35, TimeUnit.SECONDS)
            .build()
        try {
            val closedLatch = CountDownLatch(1)
            val closedCode = AtomicInteger(-1)
            val factory = GracefulCloseWebSocketFactory(client)
            val request = Request.Builder().url(server.url("/socket.io/")).build()

            // Bare listener intentionally NOT overriding onClosing (mirrors engine.io-client-java 2.1.0 WebSocket$1).
            factory.newWebSocket(
                request,
                object : WebSocketListener() {
                    override fun onClosed(webSocket: WebSocket, code: Int, reason: String) {
                        closedCode.set(code)
                        closedLatch.countDown()
                    }
                },
            )

            assertTrue("Server should accept WebSocket upgrade", serverOpened.await(3, TimeUnit.SECONDS))
            assertTrue(
                "Client onClosed must fire within 1s of graceful server close (M1)",
                closedLatch.await(1, TimeUnit.SECONDS),
            )
            assertEquals(1000, closedCode.get())
        } finally {
            client.dispatcher.executorService.shutdown()
            client.connectionPool.evictAll()
            server.shutdown()
        }
    }

    @Test
    fun serverCloseWithGoingAwayCode1001ReciprocatesAndClosesPromptly() {
        val server = MockWebServer()
        server.enqueue(
            MockResponse().withWebSocketUpgrade(object : WebSocketListener() {
                override fun onOpen(webSocket: WebSocket, response: Response) {
                    webSocket.close(1001, "going away")
                }
            })
        )
        server.start()
        val client = OkHttpClient.Builder()
            .connectTimeout(5, TimeUnit.SECONDS)
            .readTimeout(35, TimeUnit.SECONDS)
            .build()
        try {
            val closedLatch = CountDownLatch(1)
            val factory = GracefulCloseWebSocketFactory(client)
            factory.newWebSocket(
                Request.Builder().url(server.url("/socket.io/")).build(),
                object : WebSocketListener() {
                    override fun onClosed(webSocket: WebSocket, code: Int, reason: String) {
                        closedLatch.countDown()
                    }
                },
            )
            assertTrue("onClosed must fire within 1s on 1001 close", closedLatch.await(1, TimeUnit.SECONDS))
        } finally {
            client.dispatcher.executorService.shutdown()
            client.connectionPool.evictAll()
            server.shutdown()
        }
    }

    private fun newTestSocketService(): SocketService = SocketService(
        scope = kotlinx.coroutines.CoroutineScope(kotlinx.coroutines.Dispatchers.Unconfined),
        store = com.babonline.android.store.BabAppStore(),
        credentials = object : com.babonline.android.platform.CredentialStorage {
            override fun loadCredentials() = null
            override fun loadSavedUsername() = null
            override fun saveCredentials(username: String, sessionToken: String) {}
            override fun clearSessionToken(keepUsername: Boolean) {}
            override fun loadStatsScope() = com.babonline.android.model.StatsScope.HUMAN
            override fun saveStatsScope(scope: com.babonline.android.model.StatsScope) {}
            override fun savePendingCrashReport(report: String?) {}
            override fun loadPendingCrashReport() = null
        },
        sound = null,
        haptics = null,
    )

    @Test
    fun socketServiceOptionsWireGracefulCloseFactoryAndTimeouts() {
        val service = newTestSocketService()
        val http = service.buildOkHttpClient()
        try {
            // M4: timeouts must remain configured on SocketService's real OkHttpClient
            assertEquals("readTimeoutMillis must be 35s (M4)", 35_000, http.readTimeoutMillis)
            assertEquals("pingIntervalMillis must be 15s (M4)", 15_000, http.pingIntervalMillis)
            assertEquals("connectTimeoutMillis must be 10s", 10_000, http.connectTimeoutMillis)

            // M1: createSocketOptions MUST wire GracefulCloseWebSocketFactory (not raw http)
            val opts = service.createSocketOptions(http)
            assertSame("callFactory must be the OkHttpClient", http, opts.callFactory)
            assertTrue(
                "webSocketFactory must be GracefulCloseWebSocketFactory (M1)",
                opts.webSocketFactory is GracefulCloseWebSocketFactory,
            )
        } finally {
            http.dispatcher.executorService.shutdown()
            http.connectionPool.evictAll()
        }
    }

    @Test
    fun emptyCloseFrameCode1005ReciprocatesCloseWith1000() {
        // Real Node ws sends an empty close frame which OkHttp delivers to onClosing with code 1005.
        val closedCode = AtomicInteger(-1)
        val capturedListener = AtomicReference<WebSocketListener>()
        val fakeWs = object : WebSocket {
            override fun cancel() {}
            override fun close(code: Int, reason: String?): Boolean {
                closedCode.set(code)
                return true
            }
            override fun queueSize(): Long = 0L
            override fun request(): Request = Request.Builder().url("http://localhost/").build()
            override fun send(text: String): Boolean = true
            override fun send(bytes: ByteString): Boolean = true
        }
        val delegateFactory = WebSocket.Factory { _, listener ->
            capturedListener.set(listener)
            fakeWs
        }
        val factory = GracefulCloseWebSocketFactory(delegateFactory)
        factory.newWebSocket(
            Request.Builder().url("http://localhost/socket.io/").build(),
            object : WebSocketListener() {},
        )
        capturedListener.get().onClosing(fakeWs, 1005, "")
        assertEquals("Empty close (1005) must reciprocate with valid wire close code 1000", 1000, closedCode.get())
    }

    @Test
    fun retireHttpClientEvictsConnectionPoolOffCallerThread() {
        // B1: closing an idle TLS socket in evictAll() throws NetworkOnMainThreadException if run on the caller/main thread.
        val service = newTestSocketService()
        val http = service.buildOkHttpClient()
        val callerThread = Thread.currentThread()
        val evictThread = AtomicReference<Thread>()
        val latch = CountDownLatch(1)
        service.retireHttpClient(http) {
            evictThread.set(Thread.currentThread())
            http.connectionPool.evictAll()
            latch.countDown()
        }
        assertTrue("evictAll must run asynchronously on OkHttp dispatcher", latch.await(3, TimeUnit.SECONDS))
        assertNotEquals("evictAll must NOT run on the caller/main thread (B1)", callerThread, evictThread.get())
    }

    @Test
    fun realSocketServiceForceReconnectAgainstMockWebServerReplacesAndRetiresHttpClient() {
        // Real SocketService (NO socketFactory) against a MockWebServer speaking Engine.IO v4 / Socket.IO v4
        // HTTP long-polling handshake: proves connect() -> forceReconnect() builds a fresh OkHttpClient,
        // retires the previous client off-thread, and completes a second real Socket.IO handshake (B1 / r5-net-1).
        val server = MockWebServer()
        val handshakeCounter = AtomicInteger(0)
        val connectedSids = java.util.Collections.synchronizedSet(mutableSetOf<String>())
        server.dispatcher = object : Dispatcher() {
            override fun dispatch(request: RecordedRequest): MockResponse {
                val url = request.requestUrl ?: return MockResponse().setResponseCode(404)
                val sid = url.queryParameter("sid")
                if (request.method == "GET" && sid == null) {
                    val newSid = "mock-sid-${handshakeCounter.incrementAndGet()}"
                    return MockResponse()
                        .setResponseCode(200)
                        .addHeader("Content-Type", "text/plain; charset=UTF-8")
                        .setBody("""0{"sid":"$newSid","upgrades":[],"pingInterval":25000,"pingTimeout":20000}""")
                }
                if (request.method == "POST" && sid != null) {
                    return MockResponse()
                        .setResponseCode(200)
                        .addHeader("Content-Type", "text/plain; charset=UTF-8")
                        .setBody("ok")
                }
                if (request.method == "GET" && sid != null) {
                    if (connectedSids.add(sid)) {
                        return MockResponse()
                            .setResponseCode(200)
                            .addHeader("Content-Type", "text/plain; charset=UTF-8")
                            .setBody("""40{"sid":"ns-$sid"}""")
                    }
                    // Keep subsequent long-poll brief so shutdown doesn't block
                    return MockResponse()
                        .setResponseCode(200)
                        .setBodyDelay(500, TimeUnit.MILLISECONDS)
                        .addHeader("Content-Type", "text/plain; charset=UTF-8")
                        .setBody("2")
                }
                return MockResponse().setResponseCode(404)
            }
        }
        server.start()

        val previousOverride = ServerConfig.overrideUrl
        val service = newTestSocketService()
        try {
            ServerConfig.overrideUrl = server.url("/").toString().trimEnd('/')
            service.connect()

            val deadline1 = System.currentTimeMillis() + 5_000L
            while (!service.store.connection.value.isConnected && System.currentTimeMillis() < deadline1) {
                Thread.sleep(20)
            }
            assertTrue("First real Socket.IO handshake against MockWebServer must connect", service.store.connection.value.isConnected)
            val http1 = service.activeOkHttpClient
            assertNotNull("SocketService must own an active OkHttpClient", http1)

            // Now forceReconnect() on the real stack and verify OkHttpClient retires off the caller thread (B1)
            val callerThread = Thread.currentThread()
            val retireThread = AtomicReference<Thread>()
            val retireLatch = CountDownLatch(1)
            service.onRetireHttpThreadForTest = { t ->
                retireThread.set(t)
                retireLatch.countDown()
            }
            service.forceReconnect()

            assertTrue("retireSocket() must retire OkHttpClient asynchronously (B1)", retireLatch.await(3, TimeUnit.SECONDS))
            assertNotEquals("retireSocket() must NOT evict OkHttpClient on the caller/main thread (B1)", callerThread, retireThread.get())

            val deadline2 = System.currentTimeMillis() + 5_000L
            while (!service.store.connection.value.isConnected && System.currentTimeMillis() < deadline2) {
                Thread.sleep(20)
            }
            assertTrue("Second real Socket.IO handshake after forceReconnect() must connect", service.store.connection.value.isConnected)
            val http2 = service.activeOkHttpClient
            assertNotNull(http2)
            assertNotSame("forceReconnect() must create a fresh OkHttpClient instance (M4 / B1)", http1, http2)
            assertTrue("MockWebServer must have served at least 2 Engine.IO handshakes", handshakeCounter.get() >= 2)

            val retireDeadline = System.currentTimeMillis() + 3_000L
            while (!http1!!.dispatcher.executorService.isShutdown && System.currentTimeMillis() < retireDeadline) {
                Thread.sleep(20)
            }
            assertTrue("Retired OkHttpClient executor must shut down asynchronously (B1)", http1.dispatcher.executorService.isShutdown)
        } finally {
            service.disconnect()
            ServerConfig.overrideUrl = previousOverride
            server.shutdown()
        }
    }

    @Test
    fun upgradeGateRule13PinnedUserAgentSentOnPollingAndWebSocketAndVersionNameValid() {
        val versionName = com.babonline.android.BuildConfig.VERSION_NAME
        val versionCode = com.babonline.android.BuildConfig.VERSION_CODE
        assertTrue(
            "VERSION_NAME '$versionName' must match [A-Za-z0-9_.+-]{1,32}",
            Regex("^[A-Za-z0-9_.+-]{1,32}$").matches(versionName),
        )
        assertTrue("VERSION_CODE must be in 1..2147483647", versionCode in 1..Int.MAX_VALUE)
        val expectedUa = "BABOnlineAndroid/$versionName (build $versionCode)"
        assertEquals("ServerConfig.userAgent must remain frozen (Rule 13)", expectedUa, ServerConfig.userAgent)

        val server = MockWebServer()
        server.enqueue(MockResponse().setResponseCode(200).setBody("ok"))
        val wsOpened = CountDownLatch(1)
        server.enqueue(
            MockResponse().withWebSocketUpgrade(object : WebSocketListener() {
                override fun onOpen(webSocket: WebSocket, response: Response) {
                    wsOpened.countDown()
                    webSocket.close(1000, "done")
                }
            }),
        )
        server.start()

        val service = newTestSocketService()
        val http = service.buildOkHttpClient()
        val opts = service.createSocketOptions(http)
        try {
            // 1. Polling request via opts.callFactory
            val pollReq = Request.Builder().url(server.url("/socket.io/?EIO=4&transport=polling")).build()
            opts.callFactory.newCall(pollReq).execute().use { resp ->
                assertEquals(200, resp.code)
            }
            val recordedPoll = server.takeRequest(3, TimeUnit.SECONDS)
            assertEquals("Polling User-Agent must match frozen string", expectedUa, recordedPoll?.getHeader("User-Agent"))

            // 2. WebSocket-only upgrade handshake via opts.webSocketFactory
            val wsReq = Request.Builder().url(server.url("/socket.io/?EIO=4&transport=websocket")).build()
            opts.webSocketFactory.newWebSocket(wsReq, object : WebSocketListener() {})
            assertTrue("WebSocket upgrade should succeed", wsOpened.await(3, TimeUnit.SECONDS))
            val recordedWs = server.takeRequest(3, TimeUnit.SECONDS)
            assertEquals("WebSocket User-Agent must match frozen string", expectedUa, recordedWs?.getHeader("User-Agent"))
        } finally {
            http.dispatcher.executorService.shutdown()
            http.connectionPool.evictAll()
            server.shutdown()
        }
    }
}
