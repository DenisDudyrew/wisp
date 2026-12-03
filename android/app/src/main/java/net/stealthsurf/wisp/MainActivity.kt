package net.stealthsurf.wisp

import android.os.Bundle
import androidx.activity.ComponentActivity
import androidx.activity.compose.setContent
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.items
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.ui.Modifier
import androidx.compose.ui.unit.dp
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext
import org.json.JSONArray
import java.nio.ByteBuffer
import java.security.KeyStore
import javax.crypto.Cipher
import javax.crypto.KeyGenerator
import javax.crypto.SecretKey
import javax.crypto.spec.GCMParameterSpec
import android.security.keystore.KeyGenParameterSpec
import android.security.keystore.KeyProperties
import uniffi.wisp_core.ConfigInfo
import uniffi.wisp_core.SkippedProfiles
import uniffi.wisp_core.SubscriptionImport
import uniffi.wisp_core.parseConfig
import uniffi.wisp_core.parseSubscriptionReport
import uniffi.wisp_core.singboxSmartConfig

private val modes = listOf("auto", "speed", "stability", "manual")

class MainActivity : ComponentActivity() {
    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        setContent { WispScreen() }
    }
}

@Composable
private fun WispScreen() {
    val context = androidx.compose.ui.platform.LocalContext.current as ComponentActivity
    val scope = rememberCoroutineScope()
    var configs by remember { mutableStateOf<List<ConfigInfo>>(emptyList()) }
    var selected by remember { mutableStateOf<String?>(null) }
    var mode by remember { mutableStateOf("auto") }
    var importText by remember { mutableStateOf("") }
    var message by remember { mutableStateOf("Импортируй ссылку или HTTPS-подписку") }
    var showImport by remember { mutableStateOf(false) }
    var smartConfig by remember { mutableStateOf("") }

    LaunchedEffect(Unit) {
        val raw = runCatching { ConfigVault.load(context) }.getOrNull()
        configs = raw?.let { runCatching { decodeConfigs(it) }.getOrNull() }.orEmpty()
        selected = configs.firstOrNull()?.rawUri
        updateSmartConfig(configs, selected, mode) { smartConfig = it }
    }

    MaterialTheme(colorScheme = darkColorScheme(primary = androidx.compose.ui.graphics.Color(0xFFB7F34A))) {
        Surface(Modifier.fillMaxSize()) {
            Column(Modifier.fillMaxSize().padding(20.dp), verticalArrangement = Arrangement.spacedBy(14.dp)) {
                Text("Wisp", style = MaterialTheme.typography.headlineMedium)
                Text(message, style = MaterialTheme.typography.bodyMedium)
                Row(horizontalArrangement = Arrangement.spacedBy(6.dp)) {
                    modes.forEach { item ->
                        FilterChip(selected = mode == item, onClick = {
                            mode = item
                            updateSmartConfig(configs, selected, mode) { smartConfig = it }
                        }, label = { Text(item) })
                    }
                }
                if (configs.isEmpty()) Text("Пока нет конфигов", modifier = Modifier.weight(1f))
                else LazyColumn(Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(8.dp)) {
                    items(configs, key = { it.id }) { cfg ->
                        ElevatedCard(onClick = {
                            selected = cfg.rawUri
                            updateSmartConfig(configs, selected, mode) { smartConfig = it }
                        }) {
                            Column(Modifier.fillMaxWidth().padding(14.dp)) {
                                Text(cfg.name, style = MaterialTheme.typography.titleMedium)
                                Text("${cfg.protocol} · ${cfg.server}:${cfg.port}")
                                if (selected == cfg.rawUri) Text("Выбрана")
                            }
                        }
                    }
                }
                Text("Smart config: ${if (smartConfig.isBlank()) "ожидает точки" else "готов"}")
                Button(onClick = { showImport = true }, modifier = Modifier.fillMaxWidth()) { Text("Импортировать конфиг / подписку") }
            }
        }
    }

    if (showImport) AlertDialog(
        onDismissRequest = { showImport = false },
        title = { Text("Импорт") },
        text = {
            Column {
                OutlinedTextField(importText, { importText = it }, label = { Text("URI или HTTPS URL подписки") }, minLines = 4)
                Text("Поддерживаются протоколы ядра Wisp и подписки plain/base64.")
            }
        },
        confirmButton = {
            TextButton(onClick = {
                scope.launch {
                    try {
                        val report = importConfigs(importText)
                        val imported = report.configs
                        val warning = report.skipped.importWarning()
                        if (imported.isEmpty()) {
                            message = warning ?: "В источнике не найдено поддерживаемых конфигов"
                        } else {
                            val updated = (configs + imported).distinctBy { it.id }
                            withContext(Dispatchers.IO) {
                                check(ConfigVault.save(context, encodeConfigs(updated))) { "Не удалось сохранить конфиги" }
                            }
                            configs = updated
                            selected = selected ?: configs.firstOrNull()?.rawUri
                            updateSmartConfig(configs, selected, mode) { smartConfig = it }
                            message = listOfNotNull("Добавлено точек: ${imported.size}", warning).joinToString("\n")
                            importText = ""
                            showImport = false
                        }
                    } catch (error: Exception) {
                        message = error.message ?: "Не удалось импортировать конфиг"
                    }
                }
            }) { Text("Импортировать") }
        },
        dismissButton = { TextButton(onClick = { showImport = false }) { Text("Отмена") } }
    )
}

private fun SkippedProfiles.importWarning(): String? {
    fun describe(reason: String, count: UInt, lines: List<UInt>): String? {
        if (count == 0u) return null
        val suffix = if (count > lines.size.toUInt()) ", …" else ""
        return "$reason — $count (строки ${lines.joinToString()}$suffix)"
    }
    val reasons = listOfNotNull(
        describe("неподдерживаемый транспорт", unsupportedTransport, unsupportedTransportLines),
        describe("неподдерживаемый формат ссылки", unsupportedScheme, unsupportedSchemeLines),
        describe("некорректная конфигурация", invalid, invalidLines),
    )
    return if (reasons.isEmpty()) null else "Пропущенные точки: ${reasons.joinToString()}"
}

private suspend fun importConfigs(source: String): SubscriptionImport {
    val value = source.trim()
    if (value.startsWith("https://", ignoreCase = true)) {
        return withContext(Dispatchers.IO) {
            val connection = java.net.URL(value).openConnection() as java.net.HttpURLConnection
            connection.connectTimeout = 15_000
            connection.readTimeout = 20_000
            connection.setRequestProperty("Accept", "text/plain, */*;q=0.8")
            connection.setRequestProperty("User-Agent", "Wisp Android")
            if (connection.responseCode !in 200..299) error("Сервер подписки вернул HTTP ${connection.responseCode}")
            parseSubscriptionReport(connection.inputStream.bufferedReader().use { it.readText() })
        }
    }
    return if (value.contains("\n") || !value.contains("://")) parseSubscriptionReport(source)
    else SubscriptionImport(listOf(parseConfig(value)), SkippedProfiles(0u, emptyList(), 0u, emptyList(), 0u, emptyList()))
}

private fun updateSmartConfig(nodes: List<ConfigInfo>, selected: String?, mode: String, result: (String) -> Unit) {
    result(if (nodes.isEmpty()) "" else runCatching {
        singboxSmartConfig(nodes.map { it.rawUri }, selected.orEmpty(), mode, emptyList(), emptyList(), "wisp0")
    }.getOrElse { "Ошибка конфигурации: ${it.message}" })
}

private fun encodeConfigs(configs: List<ConfigInfo>): String = JSONArray().apply {
    configs.forEach { put(it.rawUri) }
}.toString()

private fun decodeConfigs(raw: String): List<ConfigInfo> {
    val values = JSONArray(raw)
    return (0 until values.length()).mapNotNull { index -> runCatching { parseConfig(values.getString(index)) }.getOrNull() }
}

private object ConfigVault {
    private const val alias = "wisp-configs-v1"
    private const val prefs = "wisp-secure"
    private const val key = "encrypted-configs"

    fun save(context: android.content.Context, value: String): Boolean {
        val cipher = Cipher.getInstance("AES/GCM/NoPadding")
        cipher.init(Cipher.ENCRYPT_MODE, secretKey())
        val encrypted = cipher.doFinal(value.toByteArray(Charsets.UTF_8))
        val packed = ByteBuffer.allocate(cipher.iv.size + encrypted.size).put(cipher.iv).put(encrypted).array()
        return context.getSharedPreferences(prefs, android.content.Context.MODE_PRIVATE).edit()
            .putString(key, android.util.Base64.encodeToString(packed, android.util.Base64.NO_WRAP))
            .commit()
    }

    fun load(context: android.content.Context): String? {
        val encoded = context.getSharedPreferences(prefs, android.content.Context.MODE_PRIVATE).getString(key, null) ?: return null
        val packed = android.util.Base64.decode(encoded, android.util.Base64.NO_WRAP)
        require(packed.size > 12) { "Повреждено зашифрованное хранилище" }
        val iv = packed.copyOfRange(0, 12)
        val ciphertext = packed.copyOfRange(12, packed.size)
        val cipher = Cipher.getInstance("AES/GCM/NoPadding")
        cipher.init(Cipher.DECRYPT_MODE, secretKey(), GCMParameterSpec(128, iv))
        return cipher.doFinal(ciphertext).toString(Charsets.UTF_8)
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
