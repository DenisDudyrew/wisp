package net.stealthsurf.wisp

import android.content.Context
import android.security.keystore.KeyGenParameterSpec
import android.security.keystore.KeyProperties
import android.util.Base64
import org.json.JSONArray
import org.json.JSONObject
import uniffi.wisp_core.ConfigInfo
import uniffi.wisp_core.SkippedProfiles
import uniffi.wisp_core.SubscriptionImport
import uniffi.wisp_core.mergeSubscriptionFormats
import uniffi.wisp_core.parseConfig
import uniffi.wisp_core.parseSubscriptionReport
import java.io.ByteArrayOutputStream
import java.net.HttpURLConnection
import java.net.URI
import java.nio.ByteBuffer
import java.security.KeyStore
import java.security.MessageDigest
import javax.crypto.Cipher
import javax.crypto.KeyGenerator
import javax.crypto.SecretKey
import javax.crypto.spec.GCMParameterSpec

internal fun Context.uiPreferences() = getSharedPreferences("wisp-ui", Context.MODE_PRIVATE)

internal data class Subscription(
    val url: String,
    val configs: List<ConfigInfo>,
    val refreshedAt: Long,
    val metadata: SubscriptionMetadata? = null,
    val importWarning: String? = null,
    val lastFailure: String? = null,
    val retryAt: Long? = null,
) {
    val name: String get() = metadata?.title ?: URI(url).host ?: "Подписка"
    val nextRefreshAt: Long get() = retryAt ?: (refreshedAt + (metadata?.updateIntervalHours ?: 12) * 3_600_000L)
    val id: String = MessageDigest.getInstance("SHA-256").digest(url.toByteArray())
        .joinToString("") { "%02x".format(it) }
}

internal data class Profiles(
    val standalone: List<ConfigInfo> = emptyList(),
    val subscriptions: List<Subscription> = emptyList(),
) {
    val points: List<ConfigInfo> = (standalone + subscriptions.flatMap { it.configs }).distinctBy { it.id }

    fun withSubscription(url: String, imported: ImportedProfiles): Profiles {
        val updated = Subscription(
            url, imported.report.configs, System.currentTimeMillis(), imported.metadata,
            imported.report.skipped.importWarning(),
        )
        return copy(subscriptions = if (subscriptions.any { it.url == url }) {
            subscriptions.map { if (it.url == url) updated else it }
        } else {
            subscriptions + updated
        })
    }
}

internal fun subscriptionUrl(source: String): String? {
    val value = source.trim()
    if (!value.startsWith("https://", ignoreCase = true) || '\n' in value) return null
    val uri = URI(value)
    // An authenticated HTTPS proxy uses the same scheme as a subscription URL.
    return value.takeIf { uri.userInfo == null && uri.host != null && !(uri.port != -1 && uri.fragment != null) }
}

internal data class ImportedProfiles(val report: SubscriptionImport, val metadata: SubscriptionMetadata? = null)

internal fun importProfiles(source: String, url: String? = subscriptionUrl(source)): ImportedProfiles {
    if (url != null) {
        val requests = listOf("Wisp Android", "Happ/2.0", "Clash.Meta/1.19", "sing-box/1.14.6").map { agent ->
            subscriptionPool.submit<Feed> { downloadProfiles(url, agent) }
        }
        val responses = mutableListOf<Feed>()
        var failure: Throwable? = null
        try {
            for (request in requests) {
                try {
                    responses.add(request.get())
                } catch (error: java.util.concurrent.ExecutionException) {
                    if (failure == null) failure = error.cause
                }
            }
        } finally {
            requests.forEach { it.cancel(true) }
        }
        if (responses.isEmpty()) throw (failure ?: IllegalStateException("Нет ответа подписки"))
        return ImportedProfiles(mergeSubscriptionFormats(responses.map { it.body }), responses.first().metadata)
    }

    val value = source.trim()
    if ('\n' in value || !value.contains("://") || value.startsWith("[") || value.startsWith("{") || value.startsWith("proxies:"))
        return ImportedProfiles(parseSubscriptionReport(source))
    return ImportedProfiles(SubscriptionImport(
        listOf(parseConfig(value)), SkippedProfiles(0u, emptyList(), 0u, emptyList(), 0u, emptyList()),
    ))
}

private val subscriptionPool = java.util.concurrent.Executors.newFixedThreadPool(4) { task ->
    Thread(task, "Wisp subscription").apply { isDaemon = true }
}
private data class Feed(val body: String, val metadata: SubscriptionMetadata)

private fun downloadProfiles(url: String, agent: String): Feed {
    val connection = URI(url).toURL().openConnection() as HttpURLConnection
    return try {
        connection.connectTimeout = 12_000
        connection.readTimeout = 15_000
        connection.setRequestProperty("Accept", "text/plain, */*;q=0.8")
        connection.setRequestProperty("User-Agent", agent)
        val status = connection.responseCode
        if (status !in 200..299) error("Сервер подписки вернул HTTP $status")
        val limit = 4 * 1024 * 1024
        val result = ByteArrayOutputStream()
        connection.inputStream.use { input ->
            val buffer = ByteArray(8192)
            while (true) {
                val count = input.read(buffer)
                if (count < 0) break
                check(result.size() + count <= limit) { "Подписка больше 4 МБ" }
                result.write(buffer, 0, count)
            }
        }
        Feed(
            result.toString(Charsets.UTF_8.name()),
            SubscriptionMetadata.fromHeaders(connection::getHeaderField),
        )
    } finally {
        connection.disconnect()
    }
}

internal object ProfileStore {
    private const val alias = "wisp-configs-v1"
    private const val prefs = "wisp-secure"
    private const val key = "encrypted-configs"

    private fun encode(configs: List<ConfigInfo>) = JSONArray(configs.map { it.rawUri })

    private fun decode(values: JSONArray) = (0 until values.length()).mapNotNull { index ->
        runCatching { parseConfig(values.getString(index)) }.getOrNull()
    }

    @Synchronized
    fun save(context: Context, profiles: Profiles) {
        val data = JSONObject().apply {
            put("standalone", encode(profiles.standalone))
            put("subscriptions", JSONArray().apply {
                profiles.subscriptions.forEach { subscription ->
                    put(JSONObject().apply {
                        put("url", subscription.url)
                        put("refreshedAt", subscription.refreshedAt)
                        put("points", encode(subscription.configs))
                        put("metadata", subscription.metadata?.toJson())
                        put("lastFailure", subscription.lastFailure)
                        put("retryAt", subscription.retryAt)
                        put("importWarning", subscription.importWarning)
                    })
                }
            })
        }
        val cipher = Cipher.getInstance("AES/GCM/NoPadding")
        cipher.init(Cipher.ENCRYPT_MODE, secretKey())
        val encrypted = cipher.doFinal(data.toString().toByteArray(Charsets.UTF_8))
        val packed = ByteBuffer.allocate(cipher.iv.size + encrypted.size).put(cipher.iv).put(encrypted).array()
        check(context.getSharedPreferences(prefs, Context.MODE_PRIVATE).edit()
            .putString(key, Base64.encodeToString(packed, Base64.NO_WRAP)).commit()) { "Не удалось сохранить точки" }
    }

    @Synchronized
    fun load(context: Context): Profiles {
        val encoded = context.getSharedPreferences(prefs, Context.MODE_PRIVATE)
            .getString(key, null) ?: return Profiles()
        val packed = Base64.decode(encoded, Base64.NO_WRAP)
        require(packed.size > 12)
        val cipher = Cipher.getInstance("AES/GCM/NoPadding")
        cipher.init(Cipher.DECRYPT_MODE, secretKey(), GCMParameterSpec(128, packed.copyOfRange(0, 12)))
        val raw = cipher.doFinal(packed, 12, packed.size - 12).toString(Charsets.UTF_8)
        if (raw.startsWith("[")) return Profiles(standalone = decode(JSONArray(raw)))
        val data = JSONObject(raw)
        val subscriptions = data.getJSONArray("subscriptions")
        return Profiles(
            standalone = decode(data.getJSONArray("standalone")),
            subscriptions = (0 until subscriptions.length()).map { index ->
                val item = subscriptions.getJSONObject(index)
                Subscription(
                    url = item.getString("url"),
                    configs = decode(item.getJSONArray("points")),
                    refreshedAt = item.getLong("refreshedAt"),
                    metadata = item.optJSONObject("metadata")?.let(SubscriptionMetadata::fromJson),
                    lastFailure = item.optString("lastFailure").takeIf(String::isNotBlank),
                    retryAt = item.optLong("retryAt").takeIf { it > 0 },
                    importWarning = item.optString("importWarning").takeIf(String::isNotBlank),
                )
            },
        )
    }

    private fun secretKey(): SecretKey {
        val store = KeyStore.getInstance("AndroidKeyStore").apply { load(null) }
        (store.getKey(alias, null) as? SecretKey)?.let { return it }
        val generator = KeyGenerator.getInstance(KeyProperties.KEY_ALGORITHM_AES, "AndroidKeyStore")
        generator.init(KeyGenParameterSpec.Builder(alias, KeyProperties.PURPOSE_ENCRYPT or KeyProperties.PURPOSE_DECRYPT)
            .setBlockModes(KeyProperties.BLOCK_MODE_GCM)
            .setEncryptionPaddings(KeyProperties.ENCRYPTION_PADDING_NONE)
            .setRandomizedEncryptionRequired(true)
            .build())
        return generator.generateKey()
    }
}

internal fun SkippedProfiles.importWarning(): String? {
    fun describe(reason: String, count: UInt, lines: List<UInt>): String? {
        if (count == 0u) return null
        if (lines.isEmpty()) return "$reason — $count"
        val suffix = if (count > lines.size.toUInt()) ", …" else ""
        return "$reason — $count (строки ${lines.joinToString()}$suffix)"
    }
    val reasons = listOfNotNull(
        describe("неподдерживаемый транспорт", unsupportedTransport, unsupportedTransportLines),
        describe("неподдерживаемая ссылка", unsupportedScheme, unsupportedSchemeLines),
        describe("некорректная конфигурация", invalid, invalidLines),
    )
    return if (reasons.isEmpty()) null else "Пропущенные точки: ${reasons.joinToString()}"
}
