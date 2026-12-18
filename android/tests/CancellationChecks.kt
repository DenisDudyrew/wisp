package net.stealthsurf.wisp

import java.net.HttpURLConnection
import java.net.URL
import java.util.concurrent.CountDownLatch
import java.util.concurrent.TimeUnit
import kotlinx.coroutines.*

// JVM regression check. Model a DNS/read call that ignores disconnect until its timeout.
fun main() = runBlocking {
    val started = CompletableDeferred<Unit>()
    val disconnected = CompletableDeferred<Unit>()
    val release = CountDownLatch(1)
    val request = object : HttpURLConnection(URL("http://localhost")) {
        override fun connect() = Unit
        override fun usingProxy() = false
        override fun disconnect() { disconnected.complete(Unit) }
    }
    try {
        val job = launch {
            request.execute {
                started.complete(Unit)
                release.await(10, TimeUnit.SECONDS)
            }
            error("Cancelled request delivered a stale result")
        }
        withTimeout(2000) { started.await() }
        withTimeout(500) {
            job.cancelAndJoin()
            disconnected.await()
        }
        check(release.count == 1L)
        println("STOP completed while the network read was still blocked")
    } finally {
        release.countDown()
    }
}
