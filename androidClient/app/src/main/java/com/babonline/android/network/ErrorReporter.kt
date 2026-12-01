package com.babonline.android.network

import com.babonline.android.BuildConfig
import com.babonline.android.platform.CredentialStorage
import org.json.JSONObject
import java.util.concurrent.atomic.AtomicBoolean

/**
 * Deduplicated `clientError` reporter matching `iOSClient/Networking/ErrorReporter.swift`.
 * - Once per `kind` per launch, max 20 kinds per launch, max 5 buffered offline.
 * - Captures uncaught exceptions synchronously via `commit()` and reports on next launch.
 */
class ErrorReporter(
    private val credentialStore: CredentialStorage,
    private val emitError: (JSONObject) -> Unit,
    private val isConnected: () -> Boolean,
) {
    private val reportedKinds = mutableSetOf<String>()
    private val buffered = mutableListOf<JSONObject>()
    private val kindRegex = Regex("^[A-Za-z][A-Za-z0-9_.-]{0,31}$")

    fun installUncaughtHandler() {
        if (!uncaughtHandlerInstalled.compareAndSet(false, true)) return
        val previous = Thread.getDefaultUncaughtExceptionHandler()
        Thread.setDefaultUncaughtExceptionHandler { thread, throwable ->
            runCatching {
                val stack = throwable.stackTrace.take(12).joinToString("\n") { it.toString() }.take(2000)
                val payload = JSONObject().apply {
                    put("kind", "uncaughtException")
                    put("message", (throwable.message ?: throwable.javaClass.simpleName).take(300))
                    put("stack", stack)
                    put("where", thread.name.take(200))
                    put("build", BuildConfig.VERSION_CODE.toString())
                }
                credentialStore.savePendingCrashReport(payload.toString())
            }
            previous?.uncaughtException(thread, throwable)
        }
    }

    fun report(
        kind: String,
        message: String,
        stack: String? = null,
        where: String? = null,
        page: String? = null,
    ) {
        if (!kindRegex.matches(kind)) return
        if (reportedKinds.size >= 20 || !reportedKinds.add(kind)) return

        val payload = JSONObject().apply {
            put("kind", kind)
            put("message", message.take(300).ifEmpty { kind })
            if (!stack.isNullOrBlank()) put("stack", stack.take(2000))
            if (!where.isNullOrBlank()) put("where", where.take(200))
            put("build", BuildConfig.VERSION_CODE.toString())
            if (!page.isNullOrBlank()) put("page", page.take(32))
        }

        if (isConnected()) {
            emitError(payload)
        } else if (buffered.size < 5) {
            buffered.add(payload)
        }
    }

    fun flushPending() {
        if (!isConnected()) return
        credentialStore.loadPendingCrashReport()?.let { raw ->
            runCatching { JSONObject(raw) }.getOrNull()?.let { emitError(it) }
            credentialStore.savePendingCrashReport(null)
        }
        val toSend = buffered.toList()
        buffered.clear()
        toSend.forEach { emitError(it) }
    }

    companion object {
        private val uncaughtHandlerInstalled = AtomicBoolean(false)
    }
}
