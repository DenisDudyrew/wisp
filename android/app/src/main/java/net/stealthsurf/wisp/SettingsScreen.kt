package net.stealthsurf.wisp

import android.content.Context
import android.content.Intent
import androidx.activity.compose.BackHandler
import androidx.compose.foundation.BorderStroke
import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.lazy.rememberLazyListState
import androidx.compose.foundation.selection.toggleable
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.text.BasicTextField
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.draw.rotate
import androidx.compose.ui.graphics.SolidColor
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.res.painterResource
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.semantics.stateDescription
import androidx.compose.ui.text.font.FontFamily
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import androidx.core.content.edit
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.delay
import kotlinx.coroutines.withContext
import uniffi.wisp_core.RoutingPolicy
import uniffi.wisp_core.previewDomain
import uniffi.wisp_core.routingConflict

private data class RouteMode(val title: String, val hint: String)

private val routingModes = linkedMapOf(
    "all" to RouteMode("Весь трафик через VPN", "Все сайты открываются через VPN. Списки доменов не применяются."),
    "russia" to RouteMode("Российские ресурсы напрямую", "Российские сайты и IP идут напрямую, остальные — через VPN."),
    "selected" to RouteMode("Только выбранные через VPN", "Через VPN идут сайты из списка. Все остальные публичные сайты открываются напрямую."),
    "custom" to RouteMode("Свои правила", "Укажи сайты для прямого доступа. Остальные идут через VPN."),
)

@Composable
private fun Hint(text: String) {
    Text(text, style = MaterialTheme.typography.bodySmall, color = Lime.chipText)
}

@Composable
private fun RouteSelector(mode: String, select: (String) -> Unit) {
    var open by rememberSaveable { mutableStateOf(false) }
    routingModes.forEach { (key, option) ->
        val selected = key == mode
        if (open || selected) {
            Row(
                Modifier.fillMaxWidth().clip(RoundedCornerShape(10.dp))
                    .background(if (selected) Lime.chip else Lime.segment)
                    .semantics { stateDescription = if (selected) "Выбрано" else "Не выбрано" }
                    .clickable(role = Role.Button, onClickLabel = if (open) "Выбрать" else "Изменить режим") {
                        if (open) select(key)
                        open = !open
                    }.padding(10.dp),
                horizontalArrangement = Arrangement.spacedBy(8.dp),
            ) {
                Column(Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(4.dp)) {
                    Text(option.title, style = MaterialTheme.typography.titleSmall, fontWeight = FontWeight.Bold,
                        color = if (selected) Lime.acid else Lime.text)
                    Hint(option.hint)
                }
                if (!open) WispIcon(Glyph.DOWN, Lime.acid, Modifier.size(16.dp))
                else if (selected) Text("✓", color = Lime.acid)
            }
        }
    }
}

@Composable
internal fun WispSignature() {
    val context = LocalContext.current
    val version = remember(context) {
        @Suppress("DEPRECATION")
        val info = context.packageManager.getPackageInfo(context.packageName, 0)
        "v ${info.versionName}"
    }
    Row(Modifier.fillMaxWidth().padding(bottom = 3.dp), verticalAlignment = Alignment.CenterVertically,
        horizontalArrangement = Arrangement.Center) {
        Text("$version  ·  ", color = Lime.textMuted, fontSize = 10.sp, lineHeight = 14.sp)
        Text("created by denisdudyrew", fontFamily = FontFamily.Cursive, fontSize = 14.sp,
            lineHeight = 16.sp, color = Lime.chipText, maxLines = 1)
    }
}

@Composable
private fun SettingsSection(title: String, icon: Int, content: @Composable ColumnScope.() -> Unit) {
    Column(verticalArrangement = Arrangement.spacedBy(8.dp)) {
        Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(8.dp)) {
            Icon(painterResource(icon), null, Modifier.size(18.dp), tint = Lime.text)
            Text(title, style = MaterialTheme.typography.titleSmall, fontWeight = FontWeight.Bold, color = Lime.text)
        }
        Surface(
            modifier = Modifier.fillMaxWidth(),
            shape = RoundedCornerShape(14.dp),
            color = Lime.panel,
            contentColor = Lime.text,
            border = BorderStroke(1.dp, Lime.line),
        ) {
            Column(Modifier.padding(12.dp), verticalArrangement = Arrangement.spacedBy(10.dp), content = content)
        }
    }
}

@Composable
private fun SettingSwitch(title: String, checked: Boolean, enabled: Boolean = true, change: (Boolean) -> Unit) {
    Row(Modifier.fillMaxWidth().toggleable(checked, enabled = enabled, role = Role.Switch, onValueChange = change)
        .heightIn(min = 48.dp), verticalAlignment = Alignment.CenterVertically) {
        Text(title, Modifier.weight(1f), style = MaterialTheme.typography.bodyMedium)
        Switch(checked, null, enabled = enabled, colors = SwitchDefaults.colors(
            checkedTrackColor = Lime.acid, checkedThumbColor = Lime.acidDeep,
            uncheckedTrackColor = Lime.line, uncheckedThumbColor = Lime.text,
            uncheckedBorderColor = Lime.line,
        ))
    }
}

@Composable
private fun SettingsField(title: String, value: String, change: (String) -> Unit,
                          placeholder: String = "example.org", singleLine: Boolean = false) {
    BasicTextField(
        value = value, onValueChange = change, singleLine = singleLine,
        maxLines = if (singleLine) 1 else 5,
        textStyle = MaterialTheme.typography.bodyMedium.copy(color = Lime.text),
        cursorBrush = SolidColor(Lime.acid),
        modifier = Modifier.fillMaxWidth().semantics { contentDescription = title }
            .background(Lime.ink, RoundedCornerShape(8.dp)).padding(10.dp),
        decorationBox = { input ->
            Box {
                if (value.isEmpty()) Text(placeholder, color = Lime.textMuted, style = MaterialTheme.typography.bodyMedium)
                input()
            }
        },
    )
}

@Composable
private fun DomainEditor(title: String, hint: String, value: String, change: (String) -> Unit) {
    Column(verticalArrangement = Arrangement.spacedBy(4.dp)) {
        Text(title, fontWeight = FontWeight.SemiBold, style = MaterialTheme.typography.bodyMedium)
        SettingsField(title, value, change)
        Hint(hint)
    }
}

@Composable
private fun SettingsDisclosure(title: String, open: Boolean, toggle: () -> Unit) {
    Row(Modifier.fillMaxWidth().semantics { stateDescription = if (open) "Развёрнуто" else "Свёрнуто" }
        .clickable(role = Role.Button, onClick = toggle).heightIn(min = 40.dp),
        horizontalArrangement = Arrangement.spacedBy(6.dp), verticalAlignment = Alignment.CenterVertically) {
        WispIcon(if (open) Glyph.DOWN else Glyph.RIGHT, Lime.text, Modifier.size(14.dp))
        Text(title, style = MaterialTheme.typography.bodyMedium)
    }
}

@Composable
private fun SettingsAction(title: String, action: () -> Unit) {
    Box(Modifier.fillMaxWidth().clickable(role = Role.Button, onClick = action).heightIn(min = 40.dp),
        contentAlignment = Alignment.CenterStart) {
        Text(title, style = MaterialTheme.typography.bodyMedium, color = Lime.acid)
    }
}

private data class InstalledApp(val name: String, val id: String)

@Suppress("DEPRECATION")
private fun apps(context: Context): List<InstalledApp> {
    val pm = context.packageManager
    return pm.queryIntentActivities(Intent(Intent.ACTION_MAIN).addCategory(Intent.CATEGORY_LAUNCHER), 0)
        .map { InstalledApp(it.loadLabel(pm).toString(), it.activityInfo.packageName) }
        .distinctBy { it.id }.filterNot { it.id == context.packageName }.sortedBy { it.name.lowercase() }
}

@Composable
internal fun SettingsScreen(
    updates: UpdateState,
    running: Boolean,
    pushConfigured: Boolean,
    pushEnabled: Boolean,
    pushBusy: Boolean,
    notifyPointSwitch: Boolean,
    onNotifyPointSwitch: (Boolean) -> Unit,
    togglePush: (Boolean) -> Unit,
    notificationSettings: () -> Unit,
    pinWidget: (WidgetKind) -> Unit,
    addTile: () -> Unit,
    support: () -> Unit,
    dismiss: () -> Unit,
) {
    val context = LocalContext.current
    val prefs = remember { context.uiPreferences() }
    val savedDirect = remember { prefs.getString("direct-domains", "").orEmpty() }
    val savedProxy = remember { prefs.getString("proxy-domains", "").orEmpty() }
    val savedMode = remember {
        prefs.getString("routing-mode", null) ?: if (savedDirect.isBlank() && savedProxy.isBlank()) "all" else "custom"
    }
    val savedLan = remember { prefs.getBoolean("allow-lan", false) }
    val savedApps = remember { prefs.getStringSet("excluded-packages", emptySet()).orEmpty().toSet() }
    var direct by rememberSaveable { mutableStateOf(savedDirect) }
    var proxy by rememberSaveable { mutableStateOf(savedProxy) }
    var mode by rememberSaveable { mutableStateOf(savedMode) }
    var lan by rememberSaveable { mutableStateOf(savedLan) }
    var excluded by rememberSaveable { mutableStateOf<List<String>>(savedApps.toList()) }
    var domain by rememberSaveable { mutableStateOf("") }
    var picking by rememberSaveable { mutableStateOf(false) }
    var search by rememberSaveable { mutableStateOf("") }
    var widgets by rememberSaveable { mutableStateOf(false) }
    var checkDomain by rememberSaveable { mutableStateOf(false) }
    var region by remember { mutableStateOf("") }
    var discard by remember { mutableStateOf(false) }
    val changed = direct != savedDirect || proxy != savedProxy || mode != savedMode || lan != savedLan || excluded.toSet() != savedApps
    fun back() {
        if (picking) picking = false else if (changed) discard = true else dismiss()
    }
    BackHandler { back() }
    if (discard) {
        AlertDialog(onDismissRequest = { discard = false }, title = { Text("Закрыть без сохранения?") },
            text = { Text("Изменения маршрутизации будут потеряны.") },
            confirmButton = { TextButton(onClick = dismiss) { Text("Закрыть") } },
            dismissButton = { TextButton(onClick = { discard = false }) { Text("Остаться") } })
    }
    LaunchedEffect(mode) {
        region = if (mode == "russia") withContext(Dispatchers.IO) { RussianLists.cached(context).orEmpty() } else ""
    }
    val policy = remember(mode, lan, direct, proxy, region) {
        RoutingPolicy(mode, lan, domainList(direct), domainList(proxy), region)
    }
    val count = (if (mode == "custom") policy.directDomains.size else 0) +
        (if (mode != "all") policy.proxyDomains.size else 0)
    var validated by remember { mutableStateOf<RoutingPolicy?>(null) }
    var warning by remember { mutableStateOf("") }
    var prediction by remember { mutableStateOf("") }
    LaunchedEffect(policy) {
        validated = null
        warning = ""
        delay(150)
        val result = withContext(Dispatchers.Default) { runCatching { routingConflict(policy) } }
        if (result.isSuccess) {
            validated = policy
            result.getOrNull()?.let { warning = "Правила пересекаются. Для $it приоритет у «Всегда через VPN»." }
        } else {
            warning = if (mode == "selected" && policy.proxyDomains.isEmpty()) "Добавь хотя бы один домен для VPN."
                else "Проверь домены. Введи имена без https:// и путей."
        }
    }
    LaunchedEffect(policy, domain, validated) {
        prediction = ""
        if (domain.isBlank() || validated != policy) return@LaunchedEffect
        delay(200)
        val query = domain
        val route = withContext(Dispatchers.Default) { runCatching { previewDomain(policy, query) }.getOrNull() }
        prediction = if (route == null) "Введи домен без пути и протокола." else
            (if (route.throughVpn) "Через VPN" else "Напрямую") + " · " + route.matched.ifEmpty { "по умолчанию" } +
                (if (route.dependsOnIp) " · маршрут может измениться после проверки IP" else "")
    }
    val settingsScroll = rememberLazyListState()
    Column(Modifier.widthIn(max = 648.dp).fillMaxSize().background(Lime.ink)) {
        Row(Modifier.fillMaxWidth().padding(horizontal = 14.dp).heightIn(min = 52.dp),
            verticalAlignment = Alignment.CenterVertically) {
            Row(Modifier.clickable(role = Role.Button, onClick = ::back).heightIn(min = 48.dp),
                verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(6.dp)) {
                WispIcon(Glyph.RIGHT, Lime.acid, Modifier.size(15.dp).rotate(180f))
                Text(if (picking) "Готово" else "К точкам", style = MaterialTheme.typography.bodyMedium,
                    color = Lime.acid, fontWeight = FontWeight.Medium)
            }
            Spacer(Modifier.weight(1f))
            Text(if (picking) "Исключения" else "Настройки", style = MaterialTheme.typography.titleMedium,
                color = Lime.text, fontWeight = FontWeight.Bold)
        }
        HorizontalDivider(color = Lime.line)
        if (picking) {
            val installed by produceState<List<InstalledApp>?>(null) {
                value = withContext(Dispatchers.IO) { apps(context) }
            }
            Column(Modifier.padding(14.dp), verticalArrangement = Arrangement.spacedBy(10.dp)) {
                Text("Выбранные приложения целиком обходят VPN, включая правила «Всегда через VPN».",
                    color = Lime.amber, style = MaterialTheme.typography.bodySmall)
                Surface(shape = RoundedCornerShape(10.dp), color = Lime.panel, border = BorderStroke(1.dp, Lime.line)) {
                    SettingsField("Поиск приложений", search, { search = it }, "Поиск приложений", singleLine = true)
                }
            }
            if (installed == null) LinearProgressIndicator(Modifier.fillMaxWidth())
            val rows = remember(installed, search, excluded) {
                val known = installed.orEmpty()
                val missing = excluded.filter { id -> known.none { it.id == id } }.map { InstalledApp(it, it) }
                (missing + known).filter { it.name.contains(search, true) || it.id.contains(search, true) }
            }
            LazyColumn(contentPadding = PaddingValues(horizontal = 14.dp)) {
                if (installed != null && rows.isEmpty()) item { Text("Приложения не найдены", Modifier.padding(16.dp)) }
                items(rows, key = { it.id }) { app ->
                    SettingSwitch(if (app.name == app.id) app.name else app.name + "\n" + app.id, app.id in excluded) { checked ->
                        excluded = if (checked) excluded + app.id else excluded - app.id
                    }
                }
            }
        } else {
            LazyColumn(
                state = settingsScroll,
                modifier = Modifier.weight(1f),
                verticalArrangement = Arrangement.spacedBy(16.dp),
                contentPadding = PaddingValues(14.dp),
            ) {
                item {
                    SettingsSection("Подключение", R.drawable.ic_settings_connection) {
                        RouteSelector(mode) { mode = it }
                        if (mode != "all") {
                            Text("Доменных правил: $count", style = MaterialTheme.typography.labelSmall, color = Lime.textMuted)
                            if (mode == "custom") {
                                DomainEditor("Напрямую", "Эти сайты увидят IP твоей сети. Например, bank.ru.", direct) { direct = it }
                            }
                            DomainEditor("Всегда через VPN", if (mode == "selected")
                                "Добавь сайты для VPN, например example.org."
                            else "VPN в приоритете, даже если домен входит в прямые правила.", proxy) { proxy = it }
                            Hint("Вводи домены через запятую или с новой строки. Поддомены тоже учитываются.")
                            if (mode == "russia") {
                                Hint(if (region.isEmpty()) "Списки загрузятся при подключении. Пока прогноз учитывает .ru, .su и .рф."
                                    else "Списки MetaCubeX обновляются при подключении раз в сутки.")
                            }
                        }
                        if (warning.isNotEmpty()) Text(warning, color = Lime.amber, style = MaterialTheme.typography.bodySmall)
                        HorizontalDivider(color = Lime.line)
                        SettingSwitch("Локальная сеть", lan) { lan = it }
                        Hint("Подключайся к принтеру или роутеру напрямую, не отключая VPN.")
                        HorizontalDivider(color = Lime.line)
                        Row(Modifier.fillMaxWidth().clickable(role = Role.Button) { picking = true }.heightIn(min = 40.dp),
                            verticalAlignment = Alignment.CenterVertically) {
                            Text("Приложения вне VPN", Modifier.weight(1f), style = MaterialTheme.typography.bodyMedium)
                            Text(excluded.size.toString(), color = Lime.acid)
                            WispIcon(Glyph.RIGHT, Lime.acid, Modifier.padding(start = 8.dp).size(14.dp))
                        }
                        Hint("Выбранные приложения целиком обходят VPN. Правила сайтов для них не действуют.")
                    }
                }
                item {
                    SettingsSection("Безопасность", R.drawable.ic_settings_security) {
                        if (mode != "all" || excluded.isNotEmpty()) {
                            Text("При прямом подключении сайт видит публичный IP твоей сети.",
                                color = Lime.amber, style = MaterialTheme.typography.bodySmall)
                        }
                        SettingsDisclosure("Проверить маршрут сайта", checkDomain) { checkDomain = !checkDomain }
                        if (checkDomain) {
                            SettingsField("Домен", domain, { domain = it }, singleLine = true)
                            if (prediction.isNotEmpty()) Text(prediction, color = Lime.acid, style = MaterialTheme.typography.bodyMedium)
                        }
                    }
                }
                item {
                    SettingsSection("Приложение", R.drawable.ic_settings_app) {
                        SettingSwitch("Уведомлять о смене точки", notifyPointSwitch, change = onNotifyPointSwitch)
                        if (pushConfigured) SettingSwitch("Пуши Wisp", pushEnabled, !pushBusy, togglePush)
                        val ratings = remember { PointRatings(context) }
                        var history by remember { mutableStateOf(false) }
                        SettingsDisclosure("Smart Engine · последние переключения", history) { history = !history }
                        if (history) {
                            ratings.switches().ifEmpty { listOf("Переключений пока нет") }.forEach { Hint(it) }
                            SettingsAction("Сбросить статистику всех сетей") {
                                ratings.reset()
                                history = false
                            }
                        }
                        SettingsAction("Уведомления Android", notificationSettings)
                        SettingsDisclosure("Виджеты и плитка", widgets) { widgets = !widgets }
                        if (widgets) {
                            WidgetKind.entries.forEach { kind ->
                                SettingsAction("Добавить · ${kind.title}") { pinWidget(kind) }
                            }
                            SettingsAction("Добавить плитку в шторку", addTile)
                        }
                    }
                }
                item {
                    SettingsSection("О приложении", R.drawable.ic_settings_support) {
                        AboutUpdates(updates)
                    }
                }
                item {
                    SettingsSection("Поддержка", R.drawable.ic_settings_support) {
                        SettingsAction("Задать вопрос или оставить отзыв", support)
                    }
                }
            }
            if (changed) {
                HorizontalDivider(color = Lime.line)
                Column(Modifier.fillMaxWidth().padding(horizontal = 10.dp, vertical = 6.dp),
                    horizontalAlignment = Alignment.CenterHorizontally) {
                    Button(onClick = {
                        prefs.edit {
                            putString("routing-mode", mode)
                            putBoolean("allow-lan", lan)
                            putString("direct-domains", direct)
                            putString("proxy-domains", proxy)
                            putStringSet("excluded-packages", excluded.toSet())
                        }
                        WispVpnService.reload(context)
                        dismiss()
                    }, enabled = validated == policy, shape = RoundedCornerShape(12.dp), modifier = Modifier.fillMaxWidth()) {
                        Text(if (running) "Сохранить и переподключить" else "Сохранить", fontWeight = FontWeight.Bold)
                    }
                    TextButton(onClick = {
                        mode = savedMode
                        direct = savedDirect
                        proxy = savedProxy
                        lan = savedLan
                        excluded = savedApps.toList()
                    }) { Text("Отменить изменения", color = Lime.chipText) }
                }
            }
        }
    }
}
