package net.stealthsurf.wisp

import android.content.Context.MODE_PRIVATE
import android.os.Bundle
import androidx.activity.ComponentActivity
import androidx.activity.compose.setContent
import androidx.compose.animation.AnimatedVisibility
import androidx.compose.animation.core.animateFloatAsState
import androidx.compose.foundation.BorderStroke
import androidx.compose.foundation.Canvas
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.verticalScroll
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.lazy.rememberLazyListState
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.alpha
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.geometry.Size
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.StrokeCap
import androidx.compose.ui.graphics.drawscope.Stroke
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.semantics.clearAndSetSemantics
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.selected
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.unit.dp
import kotlinx.coroutines.CancellationException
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

private val modes = linkedMapOf(
    "auto" to "Авто",
    "speed" to "Скорость",
    "stability" to "Стабильность",
    "manual" to "Вручную",
)

class MainActivity : ComponentActivity() {
    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        setContent { WispScreen() }
    }
}

@Composable
private fun WispScreen() {
    val context = androidx.compose.ui.platform.LocalContext.current
    val scope = rememberCoroutineScope()
    val preferences = remember(context) { context.getSharedPreferences("wisp-ui", MODE_PRIVATE) }
    var configs by remember { mutableStateOf<List<ConfigInfo>>(emptyList()) }
    var selectedId by remember { mutableStateOf<String?>(null) }
    var mode by remember { mutableStateOf("auto") }
    var loading by remember { mutableStateOf(true) }
    var modeMenuOpen by remember { mutableStateOf(false) }
    var showImport by remember { mutableStateOf(false) }
    var importText by remember { mutableStateOf("") }
    var importing by remember { mutableStateOf(false) }
    var importError by remember { mutableStateOf<String?>(null) }
    var statusMessage by remember { mutableStateOf<String?>(null) }
    var configError by remember { mutableStateOf<String?>(null) }

    fun select(id: String?) {
        selectedId = id
        preferences.edit().putString("selected-point", id).apply()
    }

    fun submitImport() {
        if (importing || importText.isBlank()) return
        importing = true
        importError = null
        val source = importText
        scope.launch {
            try {
                val report = withContext(Dispatchers.IO) { importConfigs(source) }
                val warning = report.skipped.importWarning()
                if (report.configs.isEmpty()) {
                    importError = warning ?: "В источнике не найдено поддерживаемых точек"
                } else {
                    val updated = (configs + report.configs).distinctBy { it.id }
                    val added = updated.size - configs.size
                    if (added > 0) {
                        withContext(Dispatchers.IO) {
                            check(ConfigVault.save(context, encodeConfigs(updated))) { "Не удалось сохранить точки" }
                        }
                        configs = updated
                        if (selectedId == null) select(configs.firstOrNull()?.id)
                    }
                    val result = if (added > 0) "Добавлено точек: $added" else "Эти точки уже в списке"
                    statusMessage = listOfNotNull(result, warning).joinToString("\n")
                    importText = ""
                    showImport = false
                }
            } catch (error: CancellationException) {
                throw error
            } catch (error: Exception) {
                importError = error.message ?: "Не удалось импортировать точки"
            } finally {
                importing = false
            }
        }
    }

    LaunchedEffect(Unit) {
        try {
            configs = withContext(Dispatchers.IO) {
                ConfigVault.load(context)?.let(::decodeConfigs).orEmpty().distinctBy { it.id }
            }
            val savedSelection = preferences.getString("selected-point", null)
            selectedId = configs.firstOrNull { it.id == savedSelection }?.id ?: configs.firstOrNull()?.id
            mode = preferences.getString("mode", "auto")?.takeIf { it in modes } ?: "auto"
        } catch (error: CancellationException) {
            throw error
        } catch (error: Exception) {
            configError = "Не удалось прочитать локальные профили"
        } finally {
            loading = false
        }
    }

    LaunchedEffect(configs, selectedId, mode) {
        if (configs.isNotEmpty()) {
            val nodes = configs
            val selected = nodes.firstOrNull { it.id == selectedId }?.rawUri.orEmpty()
            val activeMode = mode
            configError = withContext(Dispatchers.IO) {
                runCatching {
                    singboxSmartConfig(nodes.map { it.rawUri }, selected, activeMode, emptyList(), emptyList(), "wisp0")
                }.exceptionOrNull()?.let { "Ошибка конфигурации: ${it.message}" }
            }
        }
    }

    MaterialTheme(
        colorScheme = darkColorScheme(
            primary = Color(0xFFD4F58A),
            onPrimary = Color(0xFF243313),
            background = Color(0xFF111310),
            surface = Color(0xFF1A1D18),
            onSurface = Color(0xFFEFF1E9),
            onSurfaceVariant = Color(0xFFB2BAAB),
            outline = Color(0xFF56634E),
        ),
    ) {
        Surface(Modifier.fillMaxSize(), color = MaterialTheme.colorScheme.background) {
            BoxWithConstraints(Modifier.fillMaxSize()) {
                val narrow = maxWidth < 345.dp
                Column(
                    Modifier.fillMaxSize().safeDrawingPadding().padding(16.dp),
                    verticalArrangement = Arrangement.spacedBy(12.dp),
                ) {
                    val listState = rememberLazyListState()
                    val compactThreshold = with(LocalDensity.current) { 56.dp.roundToPx() }
                    val compact by remember(listState, compactThreshold) {
                        derivedStateOf {
                            listState.firstVisibleItemIndex > 0 || listState.firstVisibleItemScrollOffset >= compactThreshold
                        }
                    }
                    val compactAlpha by animateFloatAsState(if (compact) 1f else 0f, label = "VPN header")
                    val compactHeader = Modifier.alpha(compactAlpha)
                        .then(if (compact) Modifier else Modifier.clearAndSetSemantics {})

                    Row(
                        Modifier.fillMaxWidth().heightIn(min = 48.dp),
                        verticalAlignment = Alignment.CenterVertically,
                        horizontalArrangement = Arrangement.spacedBy(12.dp),
                    ) {
                        Column(Modifier.weight(1f)) {
                            Text("Wisp", style = MaterialTheme.typography.headlineSmall)
                            Text(androidVpnStatus, modifier = compactHeader, style = MaterialTheme.typography.bodySmall)
                        }
                        Button(
                            onClick = {},
                            enabled = false,
                            modifier = compactHeader.semantics { contentDescription = "Подключить VPN" },
                        ) {
                            if (narrow) PowerIcon(Modifier.size(18.dp)) else Text("Подключить VPN")
                        }
                    }
                    HorizontalDivider()

                    LazyColumn(
                        Modifier.weight(1f),
                        state = listState,
                        verticalArrangement = Arrangement.spacedBy(8.dp),
                    ) {
                        item(key = "connect") { AndroidConnectionPanel(compact) }
                        item(key = "points") {
                            Row(Modifier.fillMaxWidth(), verticalAlignment = Alignment.CenterVertically) {
                                Text("Точки", style = MaterialTheme.typography.titleMedium, modifier = Modifier.weight(1f))
                                Box {
                                    OutlinedButton(onClick = { modeMenuOpen = true }, enabled = configs.isNotEmpty() && !importing) {
                                        Text(modes.getValue(mode))
                                    }
                                    DropdownMenu(expanded = modeMenuOpen, onDismissRequest = { modeMenuOpen = false }) {
                                        modes.forEach { (value, label) ->
                                            DropdownMenuItem(text = { Text(label) }, onClick = {
                                                mode = value
                                                preferences.edit().putString("mode", value).apply()
                                                modeMenuOpen = false
                                            })
                                        }
                                    }
                                }
                            }
                        }
                        if (configs.isEmpty()) {
                            item(key = "empty") {
                                Box(Modifier.fillMaxWidth().padding(24.dp), contentAlignment = Alignment.Center) {
                                    if (loading) {
                                        CircularProgressIndicator()
                                    } else {
                                        Text(
                                            "Нет точек. Добавьте ссылку на точку или подписку.",
                                            textAlign = TextAlign.Center,
                                            color = MaterialTheme.colorScheme.onSurfaceVariant,
                                        )
                                    }
                                }
                            }
                        }
                        items(configs, key = { "point-${it.id}" }) { cfg ->
                            val isSelected = selectedId == cfg.id
                            OutlinedCard(
                                onClick = { select(cfg.id) },
                                modifier = Modifier.fillMaxWidth().semantics { selected = isSelected },
                                enabled = !importing,
                                border = BorderStroke(
                                    1.dp,
                                    if (isSelected) MaterialTheme.colorScheme.primary else MaterialTheme.colorScheme.outlineVariant,
                                ),
                            ) {
                                Column(Modifier.fillMaxWidth().padding(12.dp)) {
                                    Text(cfg.name, style = MaterialTheme.typography.titleMedium)
                                    val host = if (':' in cfg.server && !cfg.server.startsWith("[")) "[${cfg.server}]" else cfg.server
                                    Text("${cfg.protocol} · $host:${cfg.port}", color = MaterialTheme.colorScheme.onSurfaceVariant)
                                }
                            }
                        }
                    }

                    if (statusMessage != null || configError != null) {
                        Column(Modifier.heightIn(max = 100.dp).verticalScroll(rememberScrollState())) {
                            statusMessage?.let { Text(it, style = MaterialTheme.typography.bodySmall) }
                            configError?.let { Text(it, color = MaterialTheme.colorScheme.error, style = MaterialTheme.typography.bodySmall) }
                        }
                    }
                    OutlinedButton(
                        onClick = {
                            importError = null
                            showImport = true
                        },
                        enabled = !loading,
                        modifier = Modifier.fillMaxWidth(),
                    ) { Text("Добавить точку или подписку") }
                }
            }
        }

        if (showImport) {
            AlertDialog(
                onDismissRequest = { if (!importing) showImport = false },
                title = { Text("Импорт") },
                text = {
                    Column(verticalArrangement = Arrangement.spacedBy(8.dp)) {
                        OutlinedTextField(
                            importText, { importText = it },
                            modifier = Modifier.fillMaxWidth(),
                            label = { Text("Ссылка на точку или подписку") },
                            minLines = 3,
                            maxLines = 6,
                            enabled = !importing,
                        )
                        importError?.let { Text(it, color = MaterialTheme.colorScheme.error) }
                        if (importing) LinearProgressIndicator(Modifier.fillMaxWidth())
                    }
                },
                confirmButton = {
                    TextButton(
                        enabled = importText.isNotBlank() && !importing,
                        onClick = ::submitImport,
                    ) { Text("Импортировать") }
                },
                dismissButton = { TextButton(onClick = { showImport = false }, enabled = !importing) { Text("Отмена") } },
            )
        }
    }
}

private const val androidVpnStatus = "VPN недоступен в этой сборке"

@Composable
private fun AndroidConnectionPanel(compact: Boolean) {
    OutlinedCard(Modifier.fillMaxWidth()) {
        Column(
            Modifier.fillMaxWidth().padding(16.dp),
            horizontalAlignment = Alignment.CenterHorizontally,
            verticalArrangement = Arrangement.spacedBy(10.dp),
        ) {
            Box(Modifier.size(88.dp), contentAlignment = Alignment.Center) {
                AnimatedVisibility(!compact) {
                    FilledTonalButton(
                        onClick = {},
                        enabled = false,
                        modifier = Modifier.size(88.dp).semantics { contentDescription = "Подключить VPN" },
                        shape = CircleShape,
                        contentPadding = PaddingValues(0.dp),
                    ) {
                        PowerIcon(Modifier.size(32.dp))
                    }
                }
            }
            Text(androidVpnStatus, style = MaterialTheme.typography.bodySmall, textAlign = TextAlign.Center)
        }
    }
}

@Composable
private fun PowerIcon(modifier: Modifier) {
    val color = MaterialTheme.colorScheme.onSurfaceVariant
    Canvas(modifier) {
        val stroke = size.width * 0.078f
        drawArc(
            color, -50f, 280f, useCenter = false,
            topLeft = Offset(size.width * 0.13f, size.height * 0.17f),
            size = Size(size.width * 0.74f, size.height * 0.74f),
            style = Stroke(stroke, cap = StrokeCap.Round),
        )
        drawLine(
            color,
            Offset(size.width / 2, size.height * 0.09f),
            Offset(size.width / 2, size.height * 0.51f),
            stroke,
            StrokeCap.Round,
        )
    }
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

private fun importConfigs(source: String): SubscriptionImport {
    val value = source.trim()
    if (value.startsWith("https://", ignoreCase = true)) {
        val connection = java.net.URL(value).openConnection() as java.net.HttpURLConnection
        return try {
            connection.connectTimeout = 15_000
            connection.readTimeout = 20_000
            connection.setRequestProperty("Accept", "text/plain, */*;q=0.8")
            connection.setRequestProperty("User-Agent", "Wisp Android")
            if (connection.responseCode !in 200..299) error("Сервер подписки вернул HTTP ${connection.responseCode}")
            parseSubscriptionReport(connection.inputStream.bufferedReader().use { it.readText() })
        } finally {
            connection.disconnect()
        }
    }
    return if (value.contains("\n") || !value.contains("://")) parseSubscriptionReport(source)
    else SubscriptionImport(listOf(parseConfig(value)), SkippedProfiles(0u, emptyList(), 0u, emptyList(), 0u, emptyList()))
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
