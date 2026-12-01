package com.babonline.android.network

import io.socket.client.Socket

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
