package net.stealthsurf.wisp

import android.content.Intent
import android.widget.Toast
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.verticalScroll
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.ui.Modifier
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.unit.dp
import androidx.core.content.edit
import androidx.core.net.toUri
import kotlinx.coroutines.*
import org.json.JSONObject
import java.net.HttpURLConnection
import java.net.URL

private const val repo = "https://github.com/DenisDudyrew/wisp"
private const val latest = "https://api.github.com/repos/DenisDudyrew/wisp/releases/latest"

internal fun newerVersion(candidate: String, current: String): Boolean {
    fun parts(value: String): List<Int> {
        require(value.matches(Regex("""(0|[1-9]\d*)\.(0|[1-9]\d*)\.(0|[1-9]\d*)""")))
        return value.split('.').map(String::toInt)
    }
    return parts(candidate).zip(parts(current)).firstOrNull { it.first != it.second }
        ?.let { it.first > it.second } ?: false
}

internal data class Notice(val title: String, val body: String, val link: String? = null)

private fun checkRelease(): Notice? {
    val connection = URL(latest).openConnection() as HttpURLConnection
    val release = try {
        connection.connectTimeout = 8000
        connection.readTimeout = 12000
        connection.setRequestProperty("User-Agent", "Wisp/${BuildConfig.VERSION_NAME}")
        connection.inputStream.bufferedReader().use { JSONObject(it.readText()) }
    } finally {
        connection.disconnect()
    }
    require(!release.getBoolean("draft") && !release.getBoolean("prerelease"))
    val tag = release.getString("tag_name")
    val version = tag.removePrefix("v")
    if (!newerVersion(version, BuildConfig.VERSION_NAME)) return null
    val assets = release.getJSONArray("assets")
    val pattern = Regex("Wisp-Android-${Regex.escape(version)}-build[0-9]+[.]apk")
    val file = (0 until assets.length()).map { assets.getJSONObject(it).getString("name") }
        .singleOrNull(pattern::matches)
    val notes = release.optString("body").trim().take(900).ifBlank { "Доступна новая версия Wisp." }
    return Notice("Доступна Wisp $version", notes,
        if (file == null) "$repo/releases/tag/$tag" else "$repo/releases/download/$tag/$file")
}

internal class UpdateState {
    var busy by mutableStateOf(false)
    var notice by mutableStateOf<Notice?>(null)
    var requests by mutableIntStateOf(0)
}

@Composable
private fun openLink(): (String) -> Unit {
    val context = LocalContext.current
    return { url ->
        runCatching { context.startActivity(Intent(Intent.ACTION_VIEW, url.toUri())) }
            .onFailure { Toast.makeText(context, "Не удалось открыть ссылку", Toast.LENGTH_SHORT).show() }
    }
}

@Composable
internal fun AboutUpdates(state: UpdateState) {
    val open = openLink()
    Text("Wisp ${BuildConfig.VERSION_NAME} · сборка ${BuildConfig.VERSION_CODE}")
    TextButton(onClick = { open(repo) }) { Text("GitHub") }
    TextButton(enabled = !state.busy, onClick = { state.requests++ }) {
        Text(if (state.busy) "Проверяем…" else "Проверить обновления")
    }
}

@Composable
internal fun UpdateDialogs(state: UpdateState) {
    val app = LocalContext.current.applicationContext
    val prefs = app.uiPreferences()
    var whatsNew by remember {
        val previous = prefs.getString("last-opened-version", null)
        val info = app.packageManager.getPackageInfo(app.packageName, 0)
        val upgraded = previous?.let { it != BuildConfig.VERSION_NAME } ?: (info.lastUpdateTime > info.firstInstallTime)
        mutableStateOf(upgraded && BuildConfig.VERSION_NAME == "1.4.0")
    }
    LaunchedEffect(Unit) { prefs.edit { putString("last-opened-version", BuildConfig.VERSION_NAME) } }
    if (whatsNew) {
        AlertDialog(onDismissRequest = { whatsNew = false },
            title = { Text("Что нового в Wisp 1.4.0") },
            text = { Text("Добавляй подписки по QR-коду с камеры или из галереи. Wisp теперь проверяет обновления автоматически. Для ручной проверки открой «О приложении» в настройках.") },
            confirmButton = { TextButton(onClick = { whatsNew = false }) { Text("Понятно") } })
        return
    }
    val open = openLink()
    LaunchedEffect(state.requests) {
        val manual = state.requests > 0
        val now = System.currentTimeMillis()
        if (!manual && now - prefs.getLong("release-check", 0) in 0L until 86_400_000L) return@LaunchedEffect
        state.busy = true
        try {
            state.notice = withContext(Dispatchers.IO) { checkRelease() }
                ?: if (manual) Notice("Wisp", "Установлена последняя версия.") else null
            prefs.edit { putLong("release-check", now) }
        } catch (e: CancellationException) {
            throw e
        } catch (_: Exception) {
            if (manual) state.notice = Notice("Не удалось проверить обновления", "Проверь подключение и повтори позже.")
        } finally {
            state.busy = false
        }
    }
    state.notice?.let { notice ->
        val dismiss = { state.notice = null }
        AlertDialog(onDismissRequest = dismiss, title = { Text(notice.title) },
            text = { Text(notice.body, Modifier.heightIn(max = 300.dp).verticalScroll(rememberScrollState())) },
            confirmButton = {
                TextButton(onClick = { dismiss(); notice.link?.let(open) }) {
                    Text(when {
                        notice.link == null -> "Закрыть"
                        notice.link.endsWith(".apk") -> "Скачать"
                        else -> "Открыть релиз"
                    })
                }
            },
            dismissButton = { if (notice.link != null) TextButton(onClick = dismiss) { Text("Позже") } })
    }
}
