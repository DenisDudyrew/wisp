package net.stealthsurf.wisp

import android.content.Context
import android.util.AtomicFile
import java.io.File
import java.net.URL
import javax.net.ssl.HttpsURLConnection
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.async
import kotlinx.coroutines.coroutineScope
import kotlinx.coroutines.CancellationException
import uniffi.wisp_core.compileRussianLists
import uniffi.wisp_core.validRussianLists

internal object RussianLists {
    private const val LIMIT = 1_048_576

    fun cached(context: Context): String? = runCatching {
        val cache = AtomicFile(File(context.noBackupFilesDir, "ru-routes-v1.json"))
        cache.openRead().bufferedReader().use { it.readText() }.takeIf { validRussianLists(it) }
    }.getOrNull()

    // Called on the service IO dispatcher, only in the opt-in regional mode.
    suspend fun load(context: Context): String {
        val cache = AtomicFile(File(context.noBackupFilesDir, "ru-routes-v1.json"))
        val previous = cached(context)
        if (previous != null && System.currentTimeMillis() - cache.baseFile.lastModified() in 0L until 86_400_000L) {
            return previous
        }
        return try {
            val next = coroutineScope {
                val sites = async(Dispatchers.IO) { download("geosite/category-ru") }
                val networks = async(Dispatchers.IO) { download("geoip/ru") }
                compileRussianLists(sites.await(), networks.await())
            }
            val stream = cache.startWrite()
            try {
                stream.write(next.toByteArray())
                cache.finishWrite(stream)
            } catch (failure: Exception) {
                cache.failWrite(stream)
                throw failure
            }
            next
        } catch (cancelled: CancellationException) {
            throw cancelled
        } catch (_: Exception) {
            previous.orEmpty()
        }
    }

    private fun download(path: String): String {
        val url = URL("https://raw.githubusercontent.com/MetaCubeX/meta-rules-dat/sing/geo/$path.json")
        val connection = url.openConnection() as HttpsURLConnection
        try {
            connection.instanceFollowRedirects = false
            connection.connectTimeout = 4000
            connection.readTimeout = 4000
            check(connection.responseCode == 200)
            val deadline = android.os.SystemClock.elapsedRealtime() + 8000
            return connection.inputStream.use { input ->
                val data = ByteArray(LIMIT + 1)
                var size = 0
                while (true) {
                    check(android.os.SystemClock.elapsedRealtime() < deadline)
                    val read = input.read(data, size, data.size - size)
                    if (read < 0) break
                    size += read
                    check(size <= LIMIT)
                }
                String(data, 0, size, Charsets.UTF_8)
            }
        } finally {
            connection.disconnect()
        }
    }
}
