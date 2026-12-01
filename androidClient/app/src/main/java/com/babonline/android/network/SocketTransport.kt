package com.babonline.android.network

import io.socket.client.Socket
import okhttp3.Request
import okhttp3.Response
import okhttp3.WebSocket
import okhttp3.WebSocketListener
import okio.ByteString

/**
 * Minimal Socket.IO transport abstraction so [SocketService] can be driven in JVM unit tests
 * with a deterministic fake transport replaying exact server event sequences.
 */
interface SocketTransport {
    val id: String?
    fun connected(): Boolean
    fun on(event: String, listener: (Array<out Any?>) -> Unit)
    fun off()
    fun emit(event: String, vararg args: Any)
    fun connect()
    fun disconnect()
    fun close()
}

/**
 * Wraps an OkHttp [WebSocket.Factory] so graceful server close frames (`onClosing`) are
 * reciprocated immediately with `webSocket.close(...)`.
 *
 * `engine.io-client-java 2.1.0`'s `WebSocket$1` listener does not override `onClosing`, so OkHttp
 * otherwise leaves the socket open until the ping timeout (25s + 20s) on every graceful server
 * deploy (`SIGTERM`) or engine-level close.
 */
class GracefulCloseWebSocketFactory(
    private val delegate: WebSocket.Factory,
) : WebSocket.Factory {
    override fun newWebSocket(request: Request, listener: WebSocketListener): WebSocket =
        delegate.newWebSocket(
            request,
            object : WebSocketListener() {
                override fun onOpen(webSocket: WebSocket, response: Response) {
                    listener.onOpen(webSocket, response)
                }

                override fun onMessage(webSocket: WebSocket, text: String) {
                    listener.onMessage(webSocket, text)
                }

                override fun onMessage(webSocket: WebSocket, bytes: ByteString) {
                    listener.onMessage(webSocket, bytes)
                }

                override fun onClosing(webSocket: WebSocket, code: Int, reason: String) {
                    val safeCode = if (code in 1000..1003 || code in 1007..1014 || code in 3000..4999) {
                        code
                    } else {
                        1000
                    }
                    webSocket.close(safeCode, reason)
                    listener.onClosing(webSocket, code, reason)
                }

                override fun onClosed(webSocket: WebSocket, code: Int, reason: String) {
                    listener.onClosed(webSocket, code, reason)
                }

                override fun onFailure(webSocket: WebSocket, t: Throwable, response: Response?) {
                    listener.onFailure(webSocket, t, response)
                }
            },
        )
}

class SocketIoTransport(private val socket: Socket) : SocketTransport {
    override val id: String? get() = socket.id()
    override fun connected(): Boolean = socket.connected()
    override fun on(event: String, listener: (Array<out Any?>) -> Unit) {
        socket.on(event) { args -> listener(args) }
    }
    override fun off() {
        socket.off()
    }
    override fun emit(event: String, vararg args: Any) {
        socket.emit(event, *args)
    }
    override fun connect() {
        socket.connect()
    }
    override fun disconnect() {
        socket.disconnect()
    }
    override fun close() {
        socket.close()
    }
}
