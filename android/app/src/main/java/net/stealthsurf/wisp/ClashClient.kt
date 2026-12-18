package net.stealthsurf.wisp

import android.net.Network
import kotlinx.coroutines.launch
import kotlinx.coroutines.delay
import kotlinx.coroutines.currentCoroutineContext
import kotlinx.coroutines.withTimeoutOrNull
import kotlinx.coroutines.isActive
import org.json.JSONObject
import org.json.JSONException
import java.io.IOException
import java.net.HttpURLConnection
import java.net.Proxy
import java.net.URL
import java.net.URLEncoder
import kotlin.system.measureTimeMillis

internal class ClashClient(private val port: Int, private val secret: String) {
    sealed interface PointProbe {
        data class Reachable(val milliseconds: Int) : PointProbe
        data object Failed : PointProbe
        data object Unavailable : PointProbe
    }

    companion object {
        val probes = listOf(
            URL("https://www.gstatic.com/generate_204"),
            URL("https://cp.cloudflare.com/generate_204"),
        )
    }

    private fun connection(path: String, timeout: Int = 3_000) =
        (URL("http://127.0.0.1:$port/$path").openConnection(Proxy.NO_PROXY) as HttpURLConnection).apply {
            connectTimeout = 1_000
            readTimeout = timeout
            instanceFollowRedirects = false
            setRequestProperty("Authorization", "Bearer $secret")
        }

    private fun segment(value: String) = URLEncoder.encode(value, "UTF-8")

    fun select(tag: String): Boolean {
        val request = connection("proxies/wisp-ranked", 1000)
        return try {
            request.requestMethod = "PUT"
            request.doOutput = true
            request.setRequestProperty("Content-Type", "application/json")
            request.outputStream.use { it.write(JSONObject().put("name", tag).toString().toByteArray()) }
            request.responseCode in 200..299
        } catch (_: java.io.IOException) {
            false
        } finally {
            request.disconnect()
        }
    }

    suspend fun probePoint(tag: String): PointProbe {
        var uncertain = false
        for (url in probes) {
            if (!currentCoroutineContext().isActive) return PointProbe.Unavailable
            val request = connection("proxies/${segment(tag)}/delay?timeout=2400&url=${segment(url.toString())}")
            val result = try {
                request.execute {
                    when (request.responseCode) {
                        200 -> {
                            val delay = request.inputStream.bufferedReader().use { JSONObject(it.readText()).optInt("delay") }
                            if (delay > 0) PointProbe.Reachable(delay) else PointProbe.Unavailable
                        }
                        503, 504 -> PointProbe.Failed
                        else -> PointProbe.Unavailable
                    }
                }
            } catch (_: IOException) {
                PointProbe.Unavailable
            } catch (_: JSONException) {
                PointProbe.Unavailable
            }
            if (result is PointProbe.Reachable) return result
            if (result == PointProbe.Unavailable) uncertain = true
        }
        return if (uncertain) PointProbe.Unavailable else PointProbe.Failed
    }

    suspend fun verifiedDelay(network: Network): Int? = withTimeoutOrNull(3200L) {
        // Stagger the backup request so a fast primary costs one probe.
        val answers = kotlinx.coroutines.channels.Channel<Int?>(probes.size)
        val jobs = probes.mapIndexed { index, url ->
            launch {
                if (index > 0) delay(400)
                val result = try {
                    val request = network.openConnection(url, Proxy.NO_PROXY) as HttpURLConnection
                    request.execute {
                        request.connectTimeout = 2500
                        request.readTimeout = 2500
                        request.instanceFollowRedirects = false
                        request.useCaches = false
                        request.setRequestProperty("Connection", "close")
                        var response: Int
                        val elapsed = measureTimeMillis { response = request.responseCode }
                        if (response == 204) elapsed.coerceAtLeast(1).toInt() else null
                    }
                } catch (_: IOException) { null }
                answers.send(result)
            }
        }
        try {
            repeat(jobs.size) {
                answers.receive()?.let { return@withTimeoutOrNull it }
            }
            null
        } finally {
            jobs.forEach { it.cancel() }
        }
    }

    suspend fun readTraffic(receive: (up: Long, down: Long) -> Unit) {
        val request = connection("traffic", 4_000)
        request.execute { active ->
            request.inputStream.bufferedReader().use { stream ->
                while (active()) {
                    val stats = JSONObject(stream.readLine() ?: break)
                    if (active()) receive(stats.optLong("up"), stats.optLong("down"))
                }
            }
        }
    }
}
