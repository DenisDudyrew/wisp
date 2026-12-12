package net.stealthsurf.wisp

import android.util.Base64
import org.json.JSONObject
import java.net.URI
import java.nio.ByteBuffer

internal data class SubscriptionMetadata(
    val title: String? = null,
    val updateIntervalHours: Int? = null,
    val announcement: String? = null,
    val supportUrl: String? = null,
    val uploadBytes: Long? = null,
    val downloadBytes: Long? = null,
    val totalBytes: Long? = null,
    val expiresAt: Long? = null,
) {
    val usedBytes: Long?
        get() {
            if (uploadBytes == null && downloadBytes == null) return null
            val download = downloadBytes ?: 0
            return (uploadBytes ?: 0).coerceAtMost(Long.MAX_VALUE - download) + download
        }

    fun toJson() = JSONObject().apply {
        put("title", title)
        put("updateIntervalHours", updateIntervalHours)
        put("announcement", announcement)
        put("supportUrl", supportUrl)
        put("uploadBytes", uploadBytes)
        put("downloadBytes", downloadBytes)
        put("totalBytes", totalBytes)
        put("expiresAt", expiresAt)
    }

    companion object {
        fun fromJson(json: JSONObject): SubscriptionMetadata {
            fun string(key: String) = json.optString(key, "").takeIf(String::isNotBlank)
            fun count(key: String) = json.optLong(key, -1).takeIf { it >= 0 }
            return SubscriptionMetadata(
                title = string("title"),
                updateIntervalHours = json.optInt("updateIntervalHours").takeIf { it in 1..8_760 },
                announcement = string("announcement"),
                supportUrl = safeSupportUrl(string("supportUrl")),
                uploadBytes = count("uploadBytes"),
                downloadBytes = count("downloadBytes"),
                totalBytes = count("totalBytes"),
                expiresAt = count("expiresAt")?.takeIf { it > 0 },
            )
        }

        fun fromHeaders(header: (String) -> String?): SubscriptionMetadata {
            val usage = mutableMapOf<String, String>()
            header("subscription-userinfo")?.take(4096)?.split(';')?.forEach { field ->
                val key = field.substringBefore('=').trim().lowercase()
                val value = field.substringAfter('=', "").trim()
                if (value.isNotEmpty()) usage[key] = value
            }
            return SubscriptionMetadata(
                title = readableHeader(header("profile-title"), 200),
                updateIntervalHours = header("profile-update-interval")?.trim()?.toIntOrNull()?.takeIf { it in 1..8_760 },
                announcement = readableHeader(header("announce"), 1_000),
                supportUrl = safeSupportUrl(header("support-url")),
                uploadBytes = parseByteCount(usage["upload"]),
                downloadBytes = parseByteCount(usage["download"]),
                totalBytes = parseByteCount(usage["total"]),
                expiresAt = usage["expire"]?.toDoubleOrNull()?.takeIf { it > 0 && it < 41_000_000_000.0 }
                    ?.let { (it * 1000).toLong() },
            )
        }

        private fun safeSupportUrl(raw: String?): String? {
            val value = raw?.trim()?.takeIf { it.length <= 500 } ?: return null
            val uri = runCatching { URI(value) }.getOrNull() ?: return null
            return value.takeIf { uri.scheme.equals("https", ignoreCase = true) && uri.host != null && uri.userInfo == null }
        }

        private fun parseByteCount(raw: String?) = raw?.toLongOrNull()?.takeIf { it >= 0 }
            ?: raw?.toDoubleOrNull()?.takeIf { it >= 0 && it < 1e18 }?.toLong()

        private fun readableHeader(raw: String?, limit: Int): String? {
            val value = raw?.trim()?.take(8192) ?: return null
            val decoded = when {
                value.startsWith("base64:", ignoreCase = true) -> runCatching {
                    val bytes = Base64.decode(value.substring(7).trim(), Base64.DEFAULT)
                    Charsets.UTF_8.newDecoder().decode(ByteBuffer.wrap(bytes)).toString()
                }.getOrDefault(value)
                value.any { it.code > 127 } && value.all { it.code <= 255 } -> runCatching {
                    Charsets.UTF_8.newDecoder().decode(ByteBuffer.wrap(value.toByteArray(Charsets.ISO_8859_1))).toString()
                }.getOrDefault(value)
                else -> value
            }
            return decoded.filter { !it.isISOControl() || it == '\n' || it == '\t' }.trim()
                .take(limit).trimEnd().takeIf(String::isNotBlank)
        }
    }
}
