package net.stealthsurf.wisp

import java.net.HttpURLConnection
import kotlin.coroutines.EmptyCoroutineContext
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.suspendCancellableCoroutine

// Blocking DNS and readLine can outlive a coroutine. Never wait for them on STOP.
internal suspend fun <T> HttpURLConnection.execute(block: (active: () -> Boolean) -> T): T =
    suspendCancellableCoroutine { continuation ->
        continuation.invokeOnCancellation {
            Dispatchers.IO.dispatch(EmptyCoroutineContext) { runCatching { disconnect() } }
        }
        Dispatchers.IO.dispatch(EmptyCoroutineContext) {
            try {
                if (continuation.isActive) {
                    continuation.resumeWith(runCatching { block { continuation.isActive } })
                }
            } finally {
                runCatching { disconnect() }
            }
        }
    }
