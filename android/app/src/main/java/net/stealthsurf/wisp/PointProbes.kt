package net.stealthsurf.wisp

import android.net.DnsResolver
import android.net.InetAddresses
import android.os.Build
import android.os.CancellationSignal
import android.os.SystemClock
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.flow.channelFlow
import kotlinx.coroutines.isActive
import kotlinx.coroutines.launch
import kotlinx.coroutines.suspendCancellableCoroutine
import kotlinx.coroutines.withTimeoutOrNull
import uniffi.wisp_core.ConfigInfo
import java.io.IOException
import java.net.InetAddress
import java.net.InetSocketAddress
import java.net.Socket
import java.util.concurrent.Executor
import java.util.concurrent.atomic.AtomicInteger
import kotlin.coroutines.resume

internal fun <T, R> probePoints(
    points: List<T>,
    parallelism: Int,
    probe: suspend (T) -> R,
) = channelFlow {
    val next = AtomicInteger()
    repeat(minOf(parallelism, points.size)) {
        launch(Dispatchers.IO) {
            while (isActive) {
                val point = points.getOrNull(next.getAndIncrement()) ?: break
                send(probe(point))
            }
        }
    }
}

internal data class TcpEndpoint(val host: String, val port: Int) {
    companion object {
        fun forPoint(point: ConfigInfo): TcpEndpoint? {
            if (point.protocol in setOf("WireGuard", "Hysteria2", "TUIC") ||
                point.rawUri.startsWith("naive+quic://", ignoreCase = true)
            ) return null
            return TcpEndpoint(point.server.lowercase(), point.port.toInt())
        }
    }

    suspend fun measure(): Int? {
        val addresses = resolve()
        val deadline = SystemClock.elapsedRealtime() + 1_500
        for (address in addresses) {
            val start = SystemClock.elapsedRealtime()
            val remaining = deadline - start
            if (remaining <= 0) break
            try {
                Socket().use { it.connect(InetSocketAddress(address, port), remaining.toInt()) }
                return (SystemClock.elapsedRealtime() - start).coerceAtLeast(1).toInt()
            } catch (_: IOException) {
                continue
            }
        }
        return null
    }

    private suspend fun resolve(): List<InetAddress> {
        if (Build.VERSION.SDK_INT < 29) {
            return try {
                InetAddress.getAllByName(host).toList()
            } catch (_: IOException) {
                emptyList()
            }
        }
        if (InetAddresses.isNumericAddress(host)) return listOf(InetAddresses.parseNumericAddress(host))
        return withTimeoutOrNull(1_500) {
            suspendCancellableCoroutine { result ->
                val cancellation = CancellationSignal()
                result.invokeOnCancellation { cancellation.cancel() }
                DnsResolver.getInstance().query(null, host, DnsResolver.FLAG_EMPTY, Executor { it.run() }, cancellation,
                    object : DnsResolver.Callback<List<InetAddress>> {
                        override fun onAnswer(answer: List<InetAddress>, rcode: Int) = result.resume(answer)
                        override fun onError(error: DnsResolver.DnsException) = result.resume(emptyList())
                    },
                )
            }
        }.orEmpty()
    }
}

internal data class ProbeProgress(val completed: Int, val total: Int)
