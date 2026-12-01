package com.babonline.android.network

import okhttp3.OkHttpClient
import okhttp3.Request
import okhttp3.Response
import okhttp3.WebSocket
import okhttp3.WebSocketListener
import okhttp3.mockwebserver.MockResponse
import okhttp3.mockwebserver.MockWebServer
import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Test
import java.util.concurrent.CountDownLatch
import java.util.concurrent.TimeUnit
import java.util.concurrent.atomic.AtomicInteger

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
}
