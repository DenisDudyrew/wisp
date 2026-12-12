package net.stealthsurf.wisp

import android.Manifest
import android.app.Activity
import android.content.ClipboardManager
import android.content.ActivityNotFoundException
import android.content.Intent
import android.net.Uri
import android.net.VpnService
import android.os.Build
import android.os.Bundle
import android.os.SystemClock
import android.provider.Settings
import androidx.activity.ComponentActivity
import androidx.activity.SystemBarStyle
import androidx.activity.compose.rememberLauncherForActivityResult
import androidx.activity.compose.setContent
import androidx.activity.enableEdgeToEdge
import androidx.activity.result.contract.ActivityResultContracts
import androidx.compose.animation.core.animateFloatAsState
import androidx.compose.foundation.BorderStroke
import androidx.compose.foundation.Canvas
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.selection.selectable
import androidx.compose.foundation.selection.selectableGroup
import androidx.compose.foundation.selection.toggleable
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.lazy.rememberLazyListState
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.verticalScroll
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.alpha
import androidx.compose.ui.draw.drawWithCache
import androidx.compose.ui.focus.FocusRequester
import androidx.compose.ui.focus.focusRequester
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.geometry.Size
import androidx.compose.ui.graphics.Brush
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.StrokeCap
import androidx.compose.ui.graphics.drawscope.Stroke
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.clearAndSetSemantics
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.font.FontFamily
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import androidx.lifecycle.compose.collectAsStateWithLifecycle
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.Job
import kotlinx.coroutines.delay
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext
import uniffi.wisp_core.ConfigInfo
import java.util.Locale

private val modes = linkedMapOf(
    "auto" to "Авто",
    "speed" to "Скорость",
    "stability" to "Стабильность",
    "manual" to "Вручную",
)

class MainActivity : ComponentActivity() {
    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        val systemBarStyle = SystemBarStyle.dark(android.graphics.Color.TRANSPARENT)
        enableEdgeToEdge(statusBarStyle = systemBarStyle, navigationBarStyle = systemBarStyle)
        setContent { WispScreen() }
    }
}

@Composable
private fun WispScreen() {
    val context = LocalContext.current
    val app = context.applicationContext
    val preferences = remember(app) { app.uiPreferences() }
    val scope = rememberCoroutineScope()
    val vpn by WispVpnService.state.collectAsStateWithLifecycle()
    var profiles by remember { mutableStateOf(Profiles()) }
    var selectedId by remember { mutableStateOf(preferences.getString("selected-point", null)) }
    var mode by remember { mutableStateOf(preferences.getString("mode", "auto")?.takeIf { it in modes } ?: "auto") }
    var notifyPointSwitch by remember { mutableStateOf(preferences.getBoolean(WispVpnService.NOTIFY_POINT_SWITCH, true)) }
    var sort by remember { mutableStateOf(preferences.getString("point-sort", "name").orEmpty()) }
    var offlinePings by remember { mutableStateOf<Map<String, Int?>>(emptyMap()) }
    var offlineProgress by remember { mutableStateOf<ProbeProgress?>(null) }
    var offlineScan by remember { mutableStateOf<Job?>(null) }
    var collapsedGroups by rememberSaveable { mutableStateOf(arrayListOf<String>()) }
    var loading by remember { mutableStateOf(true) }
    var busy by remember { mutableStateOf(false) }
    var showImport by remember { mutableStateOf(false) }
    var showSettings by remember { mutableStateOf(false) }
    var showSearch by rememberSaveable { mutableStateOf(false) }
    var searchText by rememberSaveable { mutableStateOf("") }
    var refreshingSubscriptions by remember { mutableStateOf(emptySet<String>()) }
    var importText by remember { mutableStateOf("") }
    var importError by remember { mutableStateOf<String?>(null) }
    var storeError by remember { mutableStateOf<String?>(null) }
    var message by remember { mutableStateOf<String?>(null) }
    var deletePoint by remember { mutableStateOf<ConfigInfo?>(null) }
    var deleteSubscription by remember { mutableStateOf<Subscription?>(null) }
    var pushEnabled by remember { mutableStateOf(WispPush.enabled(app)) }
    var pushBusy by remember { mutableStateOf(false) }
    var enablePushAfterPermission by remember { mutableStateOf(false) }
    val snackbars = remember { SnackbarHostState() }

    fun setPush(enabled: Boolean) {
        pushBusy = true
        WispPush.setEnabled(app, enabled) { success ->
            pushEnabled = WispPush.enabled(app)
            pushBusy = false
            message = if (!success) "Не удалось изменить подписку на пуши. Проверь интернет и сервисы Google Play"
                else if (enabled) "Пуши Wisp включены" else "Пуши Wisp отключены"
        }
    }

    val notificationPermission = rememberLauncherForActivityResult(ActivityResultContracts.RequestPermission()) { allowed ->
        if (enablePushAfterPermission) {
            if (allowed) setPush(true) else message = "Разреши уведомления Wisp в настройках Android"
            enablePushAfterPermission = false
        }
    }

    fun connect() {
        try {
            WispVpnService.start(context)
            if (Build.VERSION.SDK_INT >= 33 && !WispNotifications.permitted(context) &&
                !preferences.getBoolean("asked-notifications", false)
            ) {
                preferences.edit().putBoolean("asked-notifications", true).apply()
                notificationPermission.launch(Manifest.permission.POST_NOTIFICATIONS)
            }
        } catch (_: RuntimeException) {
            message = "Не удалось запустить VPN. Открой Wisp и попробуй снова"
        }
    }

    val vpnPermission = rememberLauncherForActivityResult(ActivityResultContracts.StartActivityForResult()) { result ->
        if (result.resultCode == Activity.RESULT_OK) connect()
        else message = "Для подключения нужно разрешить VPN в Android"
    }

    fun toggleVpn() {
        if (vpn.status.running) {
            WispVpnService.stop(context)
        } else {
            val permission = VpnService.prepare(context)
            if (permission == null) connect() else vpnPermission.launch(permission)
        }
    }

    fun select(id: String?) {
        if (selectedId == id) return
        selectedId = id
        preferences.edit().putString("selected-point", id).apply()
    }

    suspend fun persist(updated: Profiles) {
        require(updated.points.size <= 512) { "В Wisp помещается до 512 точек" }
        require(updated.points.sumOf { it.rawUri.toByteArray().size } <= 4 * 1024 * 1024) { "Список точек больше 4 МБ" }
        val oldIds = profiles.points.map { it.id }.toSet()
        withContext(Dispatchers.IO) { ProfileStore.save(app, updated) }
        profiles = updated
        if (updated.points.none { it.id == selectedId }) select(updated.points.firstOrNull()?.id)
        if (updated.points.map { it.id }.toSet() != oldIds) {
            if (updated.points.isEmpty() && WispVpnService.state.value.status.running) WispVpnService.stop(context)
            else WispVpnService.reload(context)
        }
    }

    fun submitImport() {
        if (busy || importText.isBlank()) return
        busy = true
        importError = null
        val source = importText
        scope.launch {
            try {
                val (url, imported) = withContext(Dispatchers.IO) {
                    val url = subscriptionUrl(source)
                    url to importProfiles(source, url)
                }
                val report = imported.report
                val reportWarning = report.skipped.importWarning()
                if (report.configs.isEmpty()) {
                    importError = reportWarning ?: "В источнике не найдено поддерживаемых точек"
                    return@launch
                }
                val updated = if (url == null) profiles.copy(standalone = (profiles.standalone + report.configs).distinctBy { it.id })
                    else profiles.withSubscription(url, imported)
                val added = updated.points.size - profiles.points.size
                persist(updated)
                val result = when {
                    url != null -> "Подписка сохранена · ${report.configs.size} точек"
                    added > 0 -> "Добавлено точек: $added"
                    else -> "Эти точки уже в списке"
                }
                message = listOfNotNull(result, reportWarning).joinToString("\n")
                showImport = false
                importText = ""
            } catch (cancelled: CancellationException) {
                throw cancelled
            } catch (failure: Exception) {
                importError = failure.message?.takeIf {
                    it.startsWith("Сервер подписки") || it.startsWith("Подписка больше") ||
                        it.startsWith("В Wisp помещается") || it.startsWith("Список точек")
                }
                    ?: "Не удалось импортировать. Проверь ссылку и подключение к интернету"
            } finally {
                busy = false
            }
        }
    }

    suspend fun refreshSubscriptions(targets: List<Subscription>, announce: Boolean) {
        if (busy || targets.isEmpty()) return
        busy = true
        refreshingSubscriptions = targets.map { it.id }.toSet()
        try {
            var next = profiles
            var success = 0
            for (subscription in targets) {
                val imported = try {
                    withContext(Dispatchers.IO) { importProfiles(subscription.url, subscription.url) }
                } catch (cancelled: CancellationException) {
                    throw cancelled
                } catch (_: Exception) {
                    null
                }
                if (imported != null && imported.report.configs.isNotEmpty()) {
                    next = next.withSubscription(subscription.url, imported)
                    success++
                }
            }
            if (success > 0) persist(next)
            if (announce) message = when (success) {
                0 -> "Подписки не обновились. Сохранённые точки доступны"
                targets.size -> "Подписки обновлены"
                else -> "Обновлены подписки: $success из ${targets.size}"
            }
        } catch (cancelled: CancellationException) {
            throw cancelled
        } catch (_: Exception) {
            if (announce) message = "Не удалось сохранить обновление"
        } finally {
            refreshingSubscriptions = emptySet()
            busy = false
        }
    }

    fun delete(updated: Profiles) {
        if (busy) return
        busy = true
        scope.launch {
            try {
                persist(updated)
            } catch (cancelled: CancellationException) {
                throw cancelled
            } catch (_: Exception) {
                message = "Не удалось сохранить изменения"
            } finally {
                busy = false
            }
        }
    }

    fun checkPings() {
        if (vpn.status == VpnStatus.CONNECTED) {
            WispVpnService.checkPoints()
            return
        }
        if (offlineScan?.isActive == true || vpn.status.running) return
        val points = profiles.points
        offlineScan = scope.launch {
            val groups = points.groupBy(TcpEndpoint::forPoint)
            var completed = 0
            offlineProgress = ProbeProgress(completed, points.size)
            try {
                probePoints(groups.entries.toList(), parallelism = 12) { (endpoint, shared) ->
                    val time = endpoint?.measure()
                    shared.associate { it.id to time }
                }.collect { measured ->
                    if (WispVpnService.state.value.status.running) return@collect
                    completed += measured.size
                    offlinePings = offlinePings + measured
                    offlineProgress = ProbeProgress(completed, points.size)
                }
            } finally {
                offlineProgress = null
            }
        }
    }

    LaunchedEffect(vpn.status.running) {
        if (vpn.status.running) offlineScan?.cancel()
    }

    fun toggleGroup(id: String) {
        val updated = ArrayList(collapsedGroups)
        if (!updated.remove(id)) updated.add(id)
        collapsedGroups = updated
    }

    LaunchedEffect(Unit) {
        try {
            profiles = withContext(Dispatchers.IO) { ProfileStore.load(app) }
            if (profiles.points.none { it.id == selectedId }) select(profiles.points.firstOrNull()?.id)
        } catch (cancelled: CancellationException) {
            throw cancelled
        } catch (_: Exception) {
            storeError = "Не удалось открыть хранилище точек"
        } finally {
            loading = false
        }
    }

    LaunchedEffect(loading, storeError, profiles.subscriptions) {
        if (loading || storeError != null || profiles.subscriptions.isEmpty()) return@LaunchedEffect
        while (true) {
            val now = System.currentTimeMillis()
            val nextRefresh = profiles.subscriptions.minOf { it.nextRefreshAt }
            if (nextRefresh > now) {
                delay(nextRefresh - now)
            } else if (busy) {
                delay(1_000)
            } else {
                refreshSubscriptions(profiles.subscriptions.filter { it.nextRefreshAt <= now }, false)
                // Successful updates restart this effect with their new deadlines.
                delay(10 * 60 * 1_000L)
            }
        }
    }

    LaunchedEffect(message) {
        val text = message ?: return@LaunchedEffect
        snackbars.showSnackbar(text)
        if (message == text) message = null
    }

    val canToggle = (!loading && profiles.points.isNotEmpty() || vpn.status.running) && vpn.status != VpnStatus.STOPPING
    val canChange = !loading && !busy && vpn.status != VpnStatus.STARTING && vpn.status != VpnStatus.STOPPING
    val buttonLabel = if (vpn.status.running) "Отключить VPN" else "Подключить VPN"
    val pings = if (vpn.status.running) vpn.pings else offlinePings
    val probeProgress = if (vpn.status.running) vpn.probeProgress else offlineProgress
    val query = searchText.trim()
    val searching = query.isNotEmpty()
    val groups = remember(profiles, sort, pings, query) {
        val byName = compareBy<ConfigInfo> { it.name.lowercase(Locale.getDefault()) }.thenBy { it.id }
        val order = if (sort == "latency") compareBy<ConfigInfo> { pings[it.id] ?: Int.MAX_VALUE }.then(byName) else byName
        fun matching(source: Subscription?, points: List<ConfigInfo>) = points
            .distinctBy { it.id }
            .filter { point ->
                query.isEmpty() || source?.name?.contains(query, ignoreCase = true) == true ||
                    point.name.contains(query, ignoreCase = true) || point.protocol.contains(query, ignoreCase = true) ||
                    point.server.contains(query, ignoreCase = true)
            }.sortedWith(order)

        buildList {
            profiles.subscriptions.forEach { subscription ->
                val points = matching(subscription, subscription.configs)
                if (points.isNotEmpty() || query.isEmpty()) add(PointGroup(subscription.id, subscription, points))
            }
            val standalone = matching(null, profiles.standalone)
            if (standalone.isNotEmpty()) add(PointGroup("manual", null, standalone))
        }
    }

    MaterialTheme(colorScheme = Lime.scheme) {
        Surface(Modifier.fillMaxSize(), color = MaterialTheme.colorScheme.background) {
            BoxWithConstraints(Modifier.fillMaxSize().safeDrawingPadding()) {
                val narrow = maxWidth < 370.dp
                val listState = rememberLazyListState()
                val compactThreshold = with(LocalDensity.current) { 72.dp.roundToPx() }
                val compact by remember(listState, compactThreshold) {
                    derivedStateOf { listState.firstVisibleItemIndex > 0 || listState.firstVisibleItemScrollOffset >= compactThreshold }
                }
                val compactAlpha by animateFloatAsState(if (compact) 1f else 0f, label = "VPN header")
                val compactAction = Modifier.alpha(compactAlpha)
                    .then(if (compact) Modifier else Modifier.clearAndSetSemantics {})

                Column(
                    Modifier.widthIn(max = 680.dp).fillMaxSize().align(Alignment.TopCenter).padding(horizontal = 16.dp),
                    verticalArrangement = Arrangement.spacedBy(12.dp),
                ) {
                    Row(
                        Modifier.fillMaxWidth().heightIn(min = 60.dp),
                        verticalAlignment = Alignment.CenterVertically,
                        horizontalArrangement = Arrangement.spacedBy(6.dp),
                    ) {
                        Column(Modifier.weight(1f)) {
                            Text("Wisp", color = Lime.text, fontWeight = FontWeight.Bold, style = MaterialTheme.typography.headlineSmall)
                            if (compact) Text(vpn.status.title, color = statusColor(vpn.status), style = MaterialTheme.typography.labelSmall, maxLines = 1)
                        }
                        FilledTonalButton(
                            onClick = ::toggleVpn,
                            enabled = compact && canToggle,
                            modifier = compactAction.semantics { contentDescription = buttonLabel },
                            colors = vpnButtonColors(vpn.status == VpnStatus.CONNECTED),
                        ) {
                            if (narrow) PowerIcon(Modifier.size(18.dp), LocalContentColor.current)
                            else Text(buttonLabel)
                        }
                        TextButton(onClick = { showSettings = true }) { Text("Настройки") }
                    }
                    HorizontalDivider(color = Lime.line)

                    Box(Modifier.weight(1f)) {
                        LazyColumn(
                            Modifier.fillMaxSize(),
                            state = listState,
                            verticalArrangement = Arrangement.spacedBy(8.dp),
                        ) {
                            item(key = "connect") {
                                ConnectionPanel(vpn, profiles.points.firstOrNull { it.id == selectedId }?.name, canToggle, buttonLabel, ::toggleVpn)
                            }
                            item(key = "mode") {
                                ModePicker(
                                    mode, canChange, notifyPointSwitch,
                                    onNotifyPointSwitch = { enabled ->
                                        notifyPointSwitch = enabled
                                        preferences.edit().putBoolean(WispVpnService.NOTIFY_POINT_SWITCH, enabled).apply()
                                    },
                                    changeMode = { value ->
                                        if (mode != value) {
                                            mode = value
                                            preferences.edit().putString("mode", value).apply()
                                            WispVpnService.reload(context)
                                        }
                                    },
                                )
                            }
                            item(key = "points") {
                                PointsHeading(
                                    sort = sort,
                                    enabled = canChange && profiles.points.isNotEmpty(),
                                    canCheck = profiles.points.isNotEmpty() && (!vpn.status.running || vpn.status == VpnStatus.CONNECTED),
                                    progress = probeProgress,
                                    onCheck = ::checkPings,
                                    showSearch = showSearch,
                                    toggleSearch = {
                                        showSearch = !showSearch
                                        if (!showSearch) searchText = ""
                                    },
                                    refreshAll = if (profiles.subscriptions.isNotEmpty()) {
                                        { scope.launch { refreshSubscriptions(profiles.subscriptions, true) } }
                                    } else null,
                                    changeSort = { order ->
                                        sort = order
                                        preferences.edit().putString("point-sort", order).apply()
                                    },
                                )
                            }
                            if (showSearch) {
                                item(key = "search") {
                                    val focus = remember { FocusRequester() }
                                    OutlinedTextField(
                                        searchText, { searchText = it },
                                        modifier = Modifier.fillMaxWidth().focusRequester(focus),
                                        singleLine = true, label = { Text("Имя, протокол или адрес") },
                                        keyboardOptions = androidx.compose.foundation.text.KeyboardOptions(
                                            imeAction = androidx.compose.ui.text.input.ImeAction.Done,
                                        ),
                                    )
                                    LaunchedEffect(Unit) { focus.requestFocus() }
                                }
                            }
                            if (searching && groups.isEmpty()) {
                                item(key = "no-search-results") {
                                    Text("Точки не найдены", Modifier.fillMaxWidth().padding(24.dp),
                                        color = Lime.textMuted, textAlign = TextAlign.Center)
                                }
                            }
                            if (profiles.points.isEmpty()) {
                                item(key = "empty") {
                                    Box(Modifier.fillMaxWidth().padding(24.dp), contentAlignment = Alignment.Center) {
                                        if (loading) CircularProgressIndicator()
                                        else Text(
                                            storeError ?: "Добавь ссылку на точку или подписку, чтобы подключить VPN.",
                                            textAlign = TextAlign.Center,
                                            color = MaterialTheme.colorScheme.onSurfaceVariant,
                                        )
                                    }
                                }
                            }
                            groups.forEach { group ->
                                val source = group.subscription
                                val expanded = searching || group.id !in collapsedGroups
                                item(key = "group-${group.id}") {
                                    PointGroupHeader(
                                        source = source,
                                        count = group.points.size,
                                        expanded = expanded,
                                        searching = searching,
                                        enabled = canChange,
                                        refreshing = group.id in refreshingSubscriptions,
                                        toggle = { toggleGroup(group.id) },
                                        openSupport = { url ->
                                            try {
                                                context.startActivity(Intent(Intent.ACTION_VIEW, Uri.parse(url)))
                                            } catch (_: ActivityNotFoundException) {
                                                message = "Не удалось открыть ссылку поддержки"
                                            } catch (_: SecurityException) {
                                                message = "Не удалось открыть ссылку поддержки"
                                            }
                                        },
                                        refresh = { if (source != null) scope.launch { refreshSubscriptions(listOf(source), true) } },
                                        delete = { deleteSubscription = source },
                                    )
                                }
                                if (expanded) {
                                    items(group.points, key = { "point-${group.id}-${it.id}" }) { point ->
                                        val active = vpn.status == VpnStatus.CONNECTED && vpn.point?.id == point.id
                                        val selected = selectedId == point.id
                                        val checking = vpn.point?.id == point.id &&
                                            (vpn.status == VpnStatus.SEARCHING || vpn.status == VpnStatus.RECOVERING)
                                        PointRow(
                                            point, active, selected, checking, canChange, pings[point.id],
                                            choose = {
                                                val changed = selectedId != point.id
                                                select(point.id)
                                                if (changed && mode == "manual") WispVpnService.reload(context)
                                            },
                                            delete = if (source == null) { { deletePoint = point } } else null,
                                        )
                                    }
                                }
                            }
                        }
                        SnackbarHost(snackbars, Modifier.align(Alignment.BottomCenter)) { data ->
                            val shape = RoundedCornerShape(12.dp)
                            Snackbar(
                                modifier = Modifier.padding(vertical = 8.dp).border(1.dp, Lime.toastBorder, shape),
                                shape = shape,
                                containerColor = Lime.toast, contentColor = Lime.text,
                            ) { Text(data.visuals.message) }
                        }
                    }
                    Button(
                        onClick = {
                            importError = null
                            showImport = true
                        },
                        enabled = canChange && storeError == null,
                        modifier = Modifier.fillMaxWidth().padding(bottom = 10.dp),
                    ) { Text("Добавить точку или подписку") }
                }
            }
        }

        if (showImport) {
            AlertDialog(
                onDismissRequest = { if (!busy) showImport = false },
                title = { Text("Добавить точки") },
                text = {
                    Column(verticalArrangement = Arrangement.spacedBy(8.dp)) {
                        OutlinedTextField(
                            importText, { importText = it },
                            modifier = Modifier.fillMaxWidth(),
                            label = { Text("Ссылка или список ссылок") },
                            minLines = 3,
                            maxLines = 6,
                            enabled = !busy,
                        )
                        TextButton(onClick = {
                            val clipboard = context.getSystemService(ClipboardManager::class.java)
                            val text = clipboard.primaryClip?.takeIf { it.itemCount > 0 }?.getItemAt(0)?.text
                            if (!text.isNullOrBlank()) importText = text.toString()
                        }, enabled = !busy) { Text("Вставить") }
                        importError?.let { Text(it, color = MaterialTheme.colorScheme.error) }
                        if (busy) LinearProgressIndicator(Modifier.fillMaxWidth())
                    }
                },
                confirmButton = {
                    TextButton(onClick = ::submitImport, enabled = importText.isNotBlank() && !busy) { Text("Добавить") }
                },
                dismissButton = { TextButton(onClick = { showImport = false }, enabled = !busy) { Text("Отмена") } },
            )
        }

        if (showSettings) {
            SettingsDialog(
                preferences.getString("direct-domains", "").orEmpty(),
                preferences.getString("proxy-domains", "").orEmpty(),
                WispPush.configured(app), pushEnabled, pushBusy,
                togglePush = { enabled ->
                    if (enabled && Build.VERSION.SDK_INT >= 33 && !WispNotifications.permitted(context)) {
                        enablePushAfterPermission = true
                        notificationPermission.launch(Manifest.permission.POST_NOTIFICATIONS)
                    } else setPush(enabled)
                },
                notificationSettings = {
                    context.startActivity(Intent(Settings.ACTION_APP_NOTIFICATION_SETTINGS).putExtra(Settings.EXTRA_APP_PACKAGE, context.packageName))
                },
                pinWidget = { compact ->
                    showSettings = false
                    WispControls.requestWidget(context, compact) {
                        message = "Зажми пустое место на главном экране и выбери виджет Wisp"
                    }
                },
                addTile = {
                    showSettings = false
                    WispControls.requestTile(context) { message = it }
                },
                dismiss = { showSettings = false },
                save = { direct, proxy ->
                    if (direct != preferences.getString("direct-domains", "").orEmpty() ||
                        proxy != preferences.getString("proxy-domains", "").orEmpty()
                    ) {
                        preferences.edit().putString("direct-domains", direct).putString("proxy-domains", proxy).apply()
                        WispVpnService.reload(context)
                    }
                    showSettings = false
                },
            )
        }

        deletePoint?.let { point ->
            DeleteDialog(point.name, "Точка исчезнет из списка.", { deletePoint = null }) {
                deletePoint = null
                delete(profiles.copy(standalone = profiles.standalone.filterNot { it.id == point.id }))
            }
        }
        deleteSubscription?.let { source ->
            DeleteDialog(source.name, "Точки из других источников останутся в списке.", { deleteSubscription = null }) {
                deleteSubscription = null
                delete(profiles.copy(subscriptions = profiles.subscriptions.filterNot { it.url == source.url }))
            }
        }
    }
}

private fun statusColor(status: VpnStatus) = when (status) {
    VpnStatus.CONNECTED -> Lime.acid
    VpnStatus.OFF -> Lime.textMuted
    VpnStatus.ERROR -> Lime.error
    else -> Lime.amber
}

@Composable
private fun ConnectionPanel(state: VpnState, selectedName: String?, enabled: Boolean, label: String, onToggle: () -> Unit) {
    val connected = state.status == VpnStatus.CONNECTED
    val inProgress = state.status.running && !connected
    val outline = RoundedCornerShape(18.dp)
    OutlinedCard(
        Modifier.fillMaxWidth(), shape = outline,
        colors = CardDefaults.outlinedCardColors(containerColor = Lime.ink),
        border = BorderStroke(1.dp, Lime.line),
    ) {
        Column(
            Modifier.fillMaxWidth()
                .drawWithCache {
                    val glow = Brush.radialGradient(
                        listOf(Lime.acid.copy(alpha = if (connected) .19f else .09f), Color.Transparent),
                        center = Offset(size.width * .5f, size.height * .37f),
                        radius = 145.dp.toPx(),
                    )
                    onDrawBehind { drawRect(glow) }
                }
                .padding(horizontal = 12.dp, vertical = 16.dp),
            horizontalAlignment = Alignment.CenterHorizontally,
            verticalArrangement = Arrangement.spacedBy(8.dp),
        ) {
            Surface(
                onClick = onToggle, enabled = enabled, shape = CircleShape,
                color = Color.Transparent,
                border = BorderStroke(1.dp, Lime.acid.copy(alpha = if (connected) .4f else .27f)),
                modifier = Modifier.size(92.dp).semantics { contentDescription = label },
            ) {
                val face = if (connected) Modifier.background(Lime.connectGradient, CircleShape)
                    else Modifier.background(Lime.chip, CircleShape)
                Box(face.fillMaxSize(), contentAlignment = Alignment.Center) {
                    if (inProgress) CircularProgressIndicator(Modifier.size(30.dp), strokeWidth = 2.dp, color = Lime.acid)
                    else PowerIcon(Modifier.size(32.dp), if (connected) Lime.acidDeep else Lime.acid)
                }
            }
            Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(7.dp)) {
                Box(Modifier.size(7.dp).background(statusColor(state.status), CircleShape))
                Text(state.status.title, color = statusColor(state.status), fontWeight = FontWeight.SemiBold,
                    style = MaterialTheme.typography.titleMedium, textAlign = TextAlign.Center)
            }
            val pointName = state.point?.name ?: selectedName.takeIf { state.status == VpnStatus.OFF }
            if (pointName != null) {
                Text(if (connected) "Выход VPN: $pointName" else pointName, color = Lime.textMuted,
                    maxLines = 2, overflow = TextOverflow.Ellipsis, textAlign = TextAlign.Center,
                    style = MaterialTheme.typography.bodySmall)
            }
            state.progress?.let { Text(it, color = statusColor(state.status), textAlign = TextAlign.Center) }
            if (connected) {
                val started = state.connectedSince
                var uptime by remember(started) { mutableLongStateOf(0) }
                LaunchedEffect(started) {
                    if (started != null) while (true) {
                        uptime = ((SystemClock.elapsedRealtime() - started) / 1000).coerceAtLeast(0)
                        delay(1_000)
                    }
                }
                Row(Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.SpaceEvenly) {
                    ConnectionStat("↓ Приём", rate(state.download))
                    ConnectionStat("↑ Отправка", rate(state.upload))
                    if (started != null) {
                        ConnectionStat("В сети", String.format(Locale.ROOT, "%02d:%02d:%02d", uptime / 3600, uptime / 60 % 60, uptime % 60))
                    }
                }
            }
        }
    }
}

@Composable
private fun ConnectionStat(label: String, value: String) {
    Column(horizontalAlignment = Alignment.CenterHorizontally) {
        Text(label, color = Lime.textMuted, style = MaterialTheme.typography.labelSmall)
        Text(value, color = Lime.chipText, fontFamily = FontFamily.Monospace, style = MaterialTheme.typography.labelSmall)
    }
}

private data class PointGroup(val id: String, val subscription: Subscription?, val points: List<ConfigInfo>)

@Composable
private fun vpnButtonColors(connected: Boolean): ButtonColors {
    val colors = MaterialTheme.colorScheme
    return ButtonDefaults.filledTonalButtonColors(
        containerColor = if (connected) colors.primary else colors.primaryContainer,
        contentColor = if (connected) colors.onPrimary else colors.onPrimaryContainer,
    )
}

@Composable
private fun ModePicker(
    mode: String,
    enabled: Boolean,
    notifyPointSwitch: Boolean,
    onNotifyPointSwitch: (Boolean) -> Unit,
    changeMode: (String) -> Unit,
) {
    val colors = MaterialTheme.colorScheme
    val fontScale = LocalDensity.current.fontScale
    val hint = when (mode) {
        "speed" -> "Чаще проверяет трафик активной точки."
        "stability" -> "Реже проверяет трафик активной точки."
        "manual" -> "Использует только выбранную точку."
        else -> "Ищет рабочую точку по рейтингу этой сети."
    }
    Column(verticalArrangement = Arrangement.spacedBy(6.dp)) {
        OutlinedCard(
            Modifier.fillMaxWidth(), shape = RoundedCornerShape(14.dp),
            colors = CardDefaults.outlinedCardColors(containerColor = Lime.segment),
            border = BorderStroke(1.dp, Lime.line),
        ) {
            BoxWithConstraints(Modifier.fillMaxWidth().padding(3.dp)) {
                val columns = if (maxWidth < 344.dp || fontScale > 1.10f) 2 else 4
                Column(Modifier.selectableGroup(), verticalArrangement = Arrangement.spacedBy(3.dp)) {
                    modes.entries.chunked(columns).forEach { row ->
                        Row(horizontalArrangement = Arrangement.spacedBy(3.dp)) {
                            row.forEach { (value, label) ->
                                val active = mode == value
                                Surface(
                                    modifier = Modifier.weight(1f)
                                        .selectable(active, enabled = enabled, role = Role.Tab) { changeMode(value) },
                                    shape = RoundedCornerShape(10.dp),
                                    color = if (active) colors.primary else Color.Transparent,
                                ) {
                                    Box(Modifier.heightIn(min = 48.dp).padding(horizontal = 3.dp, vertical = 6.dp),
                                        contentAlignment = Alignment.Center) {
                                        Text(
                                            label, textAlign = TextAlign.Center,
                                            color = if (active) colors.onPrimary else colors.onSurfaceVariant,
                                            style = MaterialTheme.typography.labelLarge,
                                            fontSize = if (columns == 4) 12.sp else 14.sp,
                                            fontWeight = if (active) FontWeight.Bold else FontWeight.SemiBold,
                                            maxLines = 1,
                                            overflow = TextOverflow.Ellipsis,
                                        )
                                    }
                                }
                            }
                        }
                    }
                }
            }
        }
        Text(hint, Modifier.padding(horizontal = 4.dp), color = colors.onSurfaceVariant, style = MaterialTheme.typography.bodySmall)
        if (mode != "manual") {
            Row(
                Modifier.fillMaxWidth().heightIn(min = 40.dp).toggleable(
                    value = notifyPointSwitch, role = Role.Checkbox, onValueChange = onNotifyPointSwitch,
                ).padding(horizontal = 4.dp),
                verticalAlignment = Alignment.CenterVertically,
                horizontalArrangement = Arrangement.spacedBy(8.dp),
            ) {
                Checkbox(notifyPointSwitch, onCheckedChange = null)
                Text("Уведомлять о смене активной точки", color = Lime.chipText, style = MaterialTheme.typography.bodySmall)
            }
        }
    }
}

@Composable
private fun PointsHeading(
    sort: String,
    enabled: Boolean,
    canCheck: Boolean,
    progress: ProbeProgress?,
    onCheck: () -> Unit,
    showSearch: Boolean,
    toggleSearch: () -> Unit,
    refreshAll: (() -> Unit)?,
    changeSort: (String) -> Unit,
) {
    var sortMenu by remember { mutableStateOf(false) }
    Row(Modifier.fillMaxWidth(), verticalAlignment = Alignment.CenterVertically) {
        Text("Точки", style = MaterialTheme.typography.titleMedium, modifier = Modifier.weight(1f))
        if (refreshAll != null) {
            CardAction(Glyph.REFRESH, "Обновить все подписки", Lime.acid, enabled, refreshAll)
        }
        if (canCheck) {
            TextButton(onClick = onCheck, enabled = progress == null, contentPadding = PaddingValues(horizontal = 6.dp)) {
                Text(progress?.let { "${it.completed}/${it.total}" } ?: "Проверить")
            }
        }
        CardAction(if (showSearch) Glyph.CLOSE else Glyph.SEARCH,
            if (showSearch) "Закрыть поиск" else "Найти точку", Lime.acid, enabled || showSearch, toggleSearch)
        Box {
            IconButton(
                onClick = { sortMenu = true }, enabled = enabled,
                modifier = Modifier.semantics { contentDescription = "Сортировка точек" },
            ) {
                Canvas(Modifier.size(18.dp)) {
                    for (line in 0..2) {
                        val height = size.height * (0.25f + line * 0.25f)
                        drawLine(Lime.acid, Offset(0f, height), Offset(size.width * (1f - line * 0.25f), height), 2.dp.toPx(), StrokeCap.Round)
                    }
                }
            }
            DropdownMenu(expanded = sortMenu, onDismissRequest = { sortMenu = false }) {
                mapOf("name" to "По имени", "latency" to "По задержке").forEach { (value, label) ->
                    DropdownMenuItem(
                        text = { Text(label, color = if (sort == value) MaterialTheme.colorScheme.primary else MaterialTheme.colorScheme.onSurface) },
                        onClick = { sortMenu = false; changeSort(value) },
                    )
                }
            }
        }

    }
}

@Composable
private fun DeleteDialog(name: String, detail: String, dismiss: () -> Unit, confirm: () -> Unit) {
    AlertDialog(
        onDismissRequest = dismiss,
        title = { Text("Удалить «$name»?") },
        text = { Text(detail) },
        confirmButton = { TextButton(onClick = confirm) { Text("Удалить") } },
        dismissButton = { TextButton(onClick = dismiss) { Text("Отмена") } },
    )
}

@Composable
private fun SettingsDialog(
    savedDirect: String,
    savedProxy: String,
    pushConfigured: Boolean,
    pushEnabled: Boolean,
    pushBusy: Boolean,
    togglePush: (Boolean) -> Unit,
    notificationSettings: () -> Unit,
    pinWidget: (Boolean) -> Unit,
    addTile: () -> Unit,
    dismiss: () -> Unit,
    save: (String, String) -> Unit,
) {
    var direct by remember { mutableStateOf(savedDirect) }
    var proxy by remember { mutableStateOf(savedProxy) }
    val directValid = validDomains(direct)
    val proxyValid = validDomains(proxy)
    AlertDialog(
        onDismissRequest = dismiss,
        title = { Text("Настройки") },
        text = {
            Column(Modifier.verticalScroll(rememberScrollState()), verticalArrangement = Arrangement.spacedBy(10.dp)) {
                Text("Маршрутизация", style = MaterialTheme.typography.titleSmall)
                OutlinedTextField(
                    direct, { direct = it }, Modifier.fillMaxWidth(), label = { Text("Домены напрямую") }, maxLines = 4, isError = !directValid,
                )
                OutlinedTextField(
                    proxy, { proxy = it }, Modifier.fillMaxWidth(), label = { Text("Домены через VPN") }, maxLines = 4, isError = !proxyValid,
                )
                Text(
                    if (directValid && proxyValid) "Указывай домены через запятую или с новой строки."
                    else "Проверь домены. Например, example.org.",
                    style = MaterialTheme.typography.bodySmall,
                    color = if (directValid && proxyValid) LocalContentColor.current else MaterialTheme.colorScheme.error,
                )
                HorizontalDivider()
                TextButton(onClick = notificationSettings, contentPadding = PaddingValues(0.dp)) {
                    Text("Уведомления Android")
                }
                if (pushConfigured) {
                    Row(verticalAlignment = Alignment.CenterVertically) {
                        Column(Modifier.weight(1f)) {
                            Text("Пуши Wisp")
                            Text("Новости и обновления", style = MaterialTheme.typography.bodySmall)
                        }
                        Switch(
                            checked = pushEnabled, onCheckedChange = togglePush, enabled = !pushBusy,
                            modifier = Modifier.semantics { contentDescription = "Пуши Wisp" },
                        )
                    }
                }
                HorizontalDivider()
                Text("Быстрый доступ", style = MaterialTheme.typography.titleSmall)
                TextButton(onClick = { pinWidget(true) }, contentPadding = PaddingValues(0.dp)) {
                    Text("Добавить компактный виджет")
                }
                TextButton(onClick = { pinWidget(false) }, contentPadding = PaddingValues(0.dp)) {
                    Text("Добавить широкий виджет")
                }
                TextButton(onClick = addTile, contentPadding = PaddingValues(0.dp)) {
                    Text("Добавить плитку в шторку")
                }
            }
        },
        confirmButton = { TextButton(onClick = { save(direct, proxy) }, enabled = directValid && proxyValid) { Text("Готово") } },
        dismissButton = { TextButton(onClick = dismiss) { Text("Отмена") } },
    )
}

private val domainLabel = Regex("[a-zA-Z0-9](?:[a-zA-Z0-9-]{0,61}[a-zA-Z0-9])?")

private fun validDomains(value: String): Boolean {
    val domains = domainList(value)
    return domains.size <= 9_998 && domains.all { domain ->
        val host = domain.trim('.')
        host.length <= 253 && host.split('.').all(domainLabel::matches)
    }
}

@Composable
private fun PowerIcon(modifier: Modifier, color: Color) {
    Canvas(modifier) {
        val thickness = size.width * 0.078f
        drawArc(
            color, -50f, 280f, useCenter = false,
            topLeft = Offset(size.width * 0.13f, size.height * 0.17f),
            size = Size(size.width * 0.74f, size.height * 0.74f),
            style = Stroke(thickness, cap = StrokeCap.Round),
        )
        drawLine(
            color,
            Offset(size.width / 2, size.height * 0.09f),
            Offset(size.width / 2, size.height * 0.51f),
            thickness,
            StrokeCap.Round,
        )
    }
}

private fun rate(bytes: Long): String = when {
    bytes >= 1024 * 1024 -> String.format(Locale.getDefault(), "%.1f МБ/с", bytes / (1024.0 * 1024))
    bytes >= 1024 -> "${bytes / 1024} КБ/с"
    else -> "$bytes Б/с"
}
