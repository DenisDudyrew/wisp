package net.stealthsurf.wisp

import android.Manifest
import android.app.Activity
import android.content.ClipboardManager
import android.content.ActivityNotFoundException
import android.content.Intent
import androidx.core.net.toUri
import android.net.VpnService
import androidx.core.content.edit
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
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.lazy.rememberLazyListState
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.verticalScroll
import androidx.compose.material3.*
import androidx.compose.material3.pulltorefresh.PullToRefreshBox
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

@OptIn(ExperimentalMaterial3Api::class)
@Composable
private fun WispScreen() {
    val context = LocalContext.current
    val app = context.applicationContext
    val preferences = remember(app) { app.uiPreferences() }
    val updates = remember { UpdateState() }
    val scope = rememberCoroutineScope()
    val vpn by WispVpnService.state.collectAsStateWithLifecycle()
    var profiles by remember { mutableStateOf(Profiles()) }
    var selectedId by remember { mutableStateOf(preferences.getString("selected-point", null)) }
    var mode by remember { mutableStateOf(preferences.getString("mode", "auto")?.takeIf { it in modes } ?: "auto") }
    var notifyPointSwitch by remember { mutableStateOf(preferences.getBoolean(WispVpnService.NOTIFY_POINT_SWITCH, true)) }
    var sort by remember { mutableStateOf(preferences.getString("point-sort", "name").orEmpty()) }
    var offlinePings by remember { mutableStateOf<Map<String, Int?>>(emptyMap()) }
    var offlineTimes by remember { mutableStateOf(emptyMap<String, Long>()) }
    var offlineProgress by remember { mutableStateOf<ProbeProgress?>(null) }
    var offlineScan by remember { mutableStateOf<Job?>(null) }
    var collapsedGroups by rememberSaveable { mutableStateOf<List<String>>(emptyList()) }
    var loading by remember { mutableStateOf(true) }
    var busy by remember { mutableStateOf(false) }
    var showImport by remember { mutableStateOf(false) }
    var showSettings by rememberSaveable { mutableStateOf(false) }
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

    val (camera, gallery) = qrActions { link, error ->
        if (link != null) importText = link
        importError = error
        showImport = true
    }
    fun paste() {
        val clip = context.getSystemService(ClipboardManager::class.java).primaryClip
        val value = clip?.takeIf { it.itemCount > 0 }?.getItemAt(0)?.text?.toString()
        importError = if (value.isNullOrBlank()) "Скопируй ссылку у VPN-провайдера и повтори вставку." else null
        importText = value.orEmpty()
        showImport = true
    }

    fun setPointNotifications(enabled: Boolean) {
        notifyPointSwitch = enabled
        preferences.edit { putBoolean(WispVpnService.NOTIFY_POINT_SWITCH, enabled) }
    }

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
                preferences.edit { putBoolean("asked-notifications", true) }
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
        preferences.edit { putString("selected-point", id) }
    }

    suspend fun persist(updated: Profiles) {
        SubscriptionUpdates.save(app, profiles, updated)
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
                    importError = (reportWarning ?: "Нет поддерживаемых точек.") + " Проверь формат подписки у провайдера."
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
            val success = SubscriptionUpdates.refresh(app, targets)
            val issues = SubscriptionUpdates.load(app).subscriptions.filter { source -> targets.any { it.id == source.id } }
                .mapNotNull { it.lastFailure ?: it.importWarning }.joinToString("\n")
            if (announce) message = issues.takeIf { it.isNotBlank() } ?: when (success) {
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
        val cellular = context.cellularDefault()
        val points = profiles.points.filter { CheckPolicy.eligible(it.name, mode, cellular) }
        offlineScan = scope.launch {
            val groups = points.groupBy(TcpEndpoint::forPoint).filterKeys { it != null }
            val total = groups.values.sumOf { it.size }
            var completed = 0
            offlineProgress = ProbeProgress(completed, total)
            try {
                probePoints(groups.entries.toList(), parallelism = 12) { (endpoint, shared) ->
                    val time = endpoint?.measure()
                    if (endpoint == null) emptyMap() else shared.associate { it.id to time }
                }.collect { measured ->
                    if (WispVpnService.state.value.status.running) return@collect
                    completed += measured.size
                    offlinePings = offlinePings + measured
                    offlineTimes = offlineTimes + measured.keys.associateWith { System.currentTimeMillis() }
                    offlineProgress = ProbeProgress(completed, total)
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
            val initial = SubscriptionUpdates.load(app)
            SubscriptionUpdates.schedule(app, initial)
            SubscriptionUpdates.current.collect { latest ->
                if (latest != null) {
                    if (mode == "manual" && selectedId != null && latest.points.none { it.id == selectedId }) {
                        message = SubscriptionUpdates.MISSING
                    }
                    profiles = latest
                    selectedId = preferences.getString("selected-point", null)
                    if (mode != "manual" && latest.points.none { it.id == selectedId }) select(latest.points.firstOrNull()?.id)
                    loading = false
                }
            }
        } catch (cancelled: CancellationException) {
            throw cancelled
        } catch (_: Exception) {
            storeError = "Не удалось открыть хранилище точек"
            loading = false
        }
    }

    LaunchedEffect(message) {
        val text = message ?: return@LaunchedEffect
        snackbars.showSnackbar(text)
        if (message == text) message = null
    }

    val canToggle = (!loading && profiles.points.isNotEmpty() && (mode != "manual" || selectedId != null) || vpn.status.running) && vpn.status != VpnStatus.STOPPING
    val canChange = !loading && !busy && vpn.status != VpnStatus.STARTING && vpn.status != VpnStatus.STOPPING
    val buttonLabel = if (vpn.status.running) "Отключить VPN" else "Подключить VPN"
    // Keep the most recent result, including a failed probe, across tunnel restarts.
    LaunchedEffect(vpn.measuredAt) {
        val newer = vpn.measuredAt.filter { (id, time) -> time > (offlineTimes[id] ?: 0L) }
        if (newer.isNotEmpty()) {
            offlinePings = offlinePings + newer.keys.associateWith { vpn.pings[it] }
            offlineTimes = offlineTimes + newer
        }
    }
    val pings = offlinePings
    val probeProgress = if (vpn.status.running) vpn.probeProgress else offlineProgress
    val query = searchText.trim()
    var filters by rememberSaveable(stateSaver = PointFilters.saver) { mutableStateOf(PointFilters()) }
    var filterDialog by remember { mutableStateOf(false) }
    var preferred by remember { mutableStateOf(preferences.getString("autoPreferred", null)) }
    val ratings = remember { PointRatings(app) }
    var favorites by remember { mutableStateOf(preferences.getStringSet("favorites", emptySet()).orEmpty().toSet()) }
    var pinned by remember { mutableStateOf(preferences.getStringSet("pinned", emptySet()).orEmpty().toSet()) }
    // Keep names saved in earlier builds.
    val aliases = remember(profiles.subscriptions) {
        profiles.subscriptions.associate { it.id to preferences.getString("alias-" + it.id, null) }
    }
    val recent = remember(vpn.status, vpn.point?.id) { preferences.getString("recent", "").orEmpty().split(',') }
    val times = offlineTimes
    val searching = query.isNotEmpty() || filters.active
    val groups = remember(profiles, sort, pings, query, filters, favorites, pinned, recent, times, aliases) {
        val byName = compareBy<ConfigInfo> { it.name.lowercase(Locale.getDefault()) }.thenBy { it.id }
        val base = if (sort == "latency") compareBy<ConfigInfo> { pings[it.id] ?: Int.MAX_VALUE }.then(byName) else byName
        val order = if (filters.collection == "Недавние") compareBy<ConfigInfo> { recent.indexOf(it.id) }
            else compareByDescending<ConfigInfo> { it.id in pinned }.then(base)
        fun matching(source: Subscription?, points: List<ConfigInfo>) = points
            .distinctBy { it.id }
            .filter { point ->
                filters.accepts(point, favorites, recent, pings[point.id], point.id in times) &&
                    (query.isEmpty() || (aliases[source?.id] ?: source?.name)?.contains(query, ignoreCase = true) == true ||
                    point.name.contains(query, ignoreCase = true) || point.protocol.contains(query, ignoreCase = true) ||
                    point.server.contains(query, ignoreCase = true))
            }.sortedWith(order)

        buildList {
            profiles.subscriptions.forEach { subscription ->
                val points = matching(subscription, subscription.configs)
                if (points.isNotEmpty() || !searching) add(PointGroup(subscription.id, subscription, points))
            }
            val standalone = matching(null, profiles.standalone)
            if (standalone.isNotEmpty()) add(PointGroup("manual", null, standalone))
        }
    }

    val listState = rememberLazyListState()
    MaterialTheme(colorScheme = Lime.scheme) {
        UpdateDialogs(updates)
        Surface(Modifier.fillMaxSize(), color = MaterialTheme.colorScheme.background) {
            if (showSettings) {
                Box(Modifier.fillMaxSize().safeDrawingPadding().imePadding(), contentAlignment = Alignment.TopCenter) {
                    SettingsScreen(
                        updates,
                        vpn.status.running,
                        WispPush.configured(app), pushEnabled, pushBusy,
                        notifyPointSwitch = notifyPointSwitch,
                        onNotifyPointSwitch = ::setPointNotifications,
                        togglePush = { enabled ->
                            if (enabled && Build.VERSION.SDK_INT >= 33 && !WispNotifications.permitted(context)) {
                                enablePushAfterPermission = true
                                notificationPermission.launch(Manifest.permission.POST_NOTIFICATIONS)
                            } else setPush(enabled)
                        },
                        notificationSettings = {
                            context.startActivity(Intent(Settings.ACTION_APP_NOTIFICATION_SETTINGS).putExtra(Settings.EXTRA_APP_PACKAGE, context.packageName))
                        },
                        pinWidget = { kind ->
                            WispControls.requestWidget(context, kind) {
                                message = "Зажми пустое место на главном экране и выбери виджет Wisp"
                            }
                        },
                        addTile = {
                            WispControls.requestTile(context) { message = it }
                        },
                        dismiss = { showSettings = false },
                        support = {
                            runCatching { context.startActivity(Intent(Intent.ACTION_VIEW, "https://github.com/DenisDudyrew/wisp/issues/new".toUri())) }
                                .onFailure { message = "Не удалось открыть страницу поддержки" }
                        },
                    )
                    SnackbarHost(snackbars, Modifier.align(Alignment.BottomCenter))
                }
            } else if (!loading && storeError == null && profiles.points.isEmpty() && profiles.subscriptions.isEmpty()) {
                WelcomeScreen(::paste, {
                    importError = null
                    importText = ""
                    showImport = true
                }, camera, gallery) { showSettings = true }
            } else BoxWithConstraints(Modifier.fillMaxSize().safeDrawingPadding()) {
                val narrow = maxWidth < 370.dp
                val compactThreshold = with(LocalDensity.current) { 72.dp.roundToPx() }
                val compact by remember(listState, compactThreshold) {
                    derivedStateOf { listState.firstVisibleItemIndex > 0 || listState.firstVisibleItemScrollOffset >= compactThreshold }
                }
                val targetAlpha = if (compact) 1f else 0f
                val compactAlpha = if (android.animation.ValueAnimator.areAnimatorsEnabled()) {
                    animateFloatAsState(targetAlpha, label = "VPN header").value
                } else targetAlpha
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
                        IconButton(onClick = { showSettings = true }) {
                            Icon(androidx.compose.ui.res.painterResource(R.drawable.ic_settings), "Настройки", tint = Lime.acid)
                        }
                    }
                    HorizontalDivider(color = Lime.line)

                    Box(Modifier.weight(1f)) {
                        PullToRefreshBox(
                            isRefreshing = refreshingSubscriptions.isNotEmpty(),
                            onRefresh = { scope.launch { refreshSubscriptions(profiles.subscriptions, true) } },
                            modifier = Modifier.fillMaxSize(),
                        ) {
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
                                        mode, canChange,
                                        changeMode = { value ->
                                            if (mode != value) {
                                                mode = value
                                                preferences.edit { putString("mode", value) }
                                                WispVpnService.reload(context)
                                            }
                                        },
                                    )
                                }
                                if (mode == "manual" && selectedId == null && !loading && profiles.points.isNotEmpty()) {
                                    item { Text(SubscriptionUpdates.MISSING, color = Lime.amber) }
                                }
                                item(key = "points") {
                                    PointsHeading(
                                        sort = sort,
                                        filters = { filterDialog = true },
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
                                            preferences.edit { putString("point-sort", order) }
                                        },
                                    )
                                }
                                if (filters.active) item {
                                    InputChip(selected = true, onClick = { filters = PointFilters() },
                                        label = { Text(filters.label + "  ×") })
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
                                            alias = aliases[group.id],
                                            availability = source?.configs?.distinctBy { it.id }?.filter { it.id in times }
                                                ?.takeIf { it.isNotEmpty() }?.let { checked ->
                                                    "Доступно ${checked.count { pings[it.id] != null }} из ${checked.size} проверенных"
                                                },
                                            expanded = expanded,
                                            searching = searching,
                                            enabled = canChange,
                                            refreshing = group.id in refreshingSubscriptions,
                                            toggle = { toggleGroup(group.id) },
                                            openSupport = { url ->
                                                try {
                                                    context.startActivity(Intent(Intent.ACTION_VIEW, url.toUri()))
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
                                                measuredAt = times[point.id],
                                                preferred = preferred == point.id,
                                                summary = { ratings.summary(point.id) },
                                                reason = vpn.choiceReason ?: modeHint(mode),
                                                prefer = {
                                                    preferred = point.id.takeUnless { preferred == it }
                                                    preferences.edit { putString("autoPreferred", preferred) }
                                                    if (preferred != null) message = "Авто начнёт с этой точки. При сбое выберет другую."
                                                },
                                                automatic = mode != "manual",
                                                favorite = point.id in favorites,
                                                pinned = point.id in pinned,
                                                toggleFavorite = {
                                                    favorites = favorites.toggle(point.id)
                                                    preferences.edit { putStringSet("favorites", favorites) }
                                                },
                                                togglePin = {
                                                    pinned = pinned.toggle(point.id)
                                                    preferences.edit { putStringSet("pinned", pinned) }
                                                },
                                                manual = {
                                                    select(point.id)
                                                    mode = "manual"
                                                    preferences.edit { putString("mode", mode) }
                                                    if (vpn.status.running) WispVpnService.reload(context) else toggleVpn()
                                                },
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
                    Column {
                        Button(
                            onClick = {
                                importError = null
                                showImport = true
                            },
                            enabled = canChange && storeError == null,
                            modifier = Modifier.fillMaxWidth(),
                        ) { Text("Добавить точку или подписку") }
                        WispSignature()
                    }
                }
            }
        }

        if (filterDialog) FilterDialog(profiles.points, filters, { filterDialog = false }) {
            filters = it
            filterDialog = false
        }
        if (showImport) {
            AlertDialog(
                onDismissRequest = { if (!busy) showImport = false },
                title = { Text("Добавить точки") },
                text = {
                    Column(Modifier.verticalScroll(rememberScrollState()), verticalArrangement = Arrangement.spacedBy(4.dp)) {
                        OutlinedTextField(
                            importText, { importText = it; importError = null },
                            modifier = Modifier.fillMaxWidth(),
                            label = { Text("Ссылка или список ссылок") },
                            minLines = 3,
                            maxLines = 6,
                            enabled = !busy,
                        )
                        TextButton(onClick = ::paste, enabled = !busy) { Text("Вставить из буфера") }
                        TextButton(onClick = camera, enabled = !busy) { Text("Снять QR-код") }
                        TextButton(onClick = gallery, enabled = !busy) { Text("QR-код из галереи") }
                        importError?.let { error ->
                            Snackbar(containerColor = Lime.toast, contentColor = Lime.text) { Text(error) }
                            LaunchedEffect(error) {
                                kotlinx.coroutines.delay(6000)
                                importError = null
                            }
                        }
                        if (busy) LinearProgressIndicator(Modifier.fillMaxWidth())
                    }
                },
                confirmButton = {
                    TextButton(onClick = ::submitImport, enabled = importText.isNotBlank() && !busy) { Text("Добавить") }
                },
                dismissButton = { TextButton(onClick = { showImport = false }, enabled = !busy) { Text("Отмена") } },
            )
        }

        val lastWarning = if (vpn.status.running) "Точек больше не останется. VPN отключится."
            else "Точек больше не останется. Для подключения придётся добавить новую."
        deletePoint?.let { point ->
            val last = profiles.standalone.none { it.id != point.id } && profiles.subscriptions.none { it.configs.isNotEmpty() }
            DeleteDialog(point.name, if (last) lastWarning else "Точка исчезнет из списка.", { deletePoint = null }) {
                deletePoint = null
                delete(profiles.copy(standalone = profiles.standalone.filterNot { it.id == point.id }))
            }
        }
        deleteSubscription?.let { source ->
            val last = profiles.standalone.isEmpty() && profiles.subscriptions.none { it.url != source.url && it.configs.isNotEmpty() }
            DeleteDialog(aliases[source.id] ?: source.name, if (last) lastWarning else "Точки из других источников останутся в списке.", { deleteSubscription = null }) {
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
    val indicator = if (state.status == VpnStatus.RECOVERING) Lime.amber else Lime.acid
    val motion = Settings.Global.getFloat(LocalContext.current.contentResolver, Settings.Global.ANIMATOR_DURATION_SCALE, 1f) > 0f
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
                    if (inProgress && motion) {
                        CircularProgressIndicator(Modifier.fillMaxSize(), strokeWidth = 3.dp, color = indicator)
                    } else if (inProgress) {
                        Box(Modifier.fillMaxSize().border(3.dp, indicator, CircleShape))
                    }
                    PowerIcon(Modifier.size(32.dp), if (connected) Lime.acidDeep else Lime.acid)
                }
            }
            Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(7.dp)) {
                Box(Modifier.size(7.dp).background(statusColor(state.status), CircleShape))
                Text(state.status.title, color = statusColor(state.status), fontWeight = FontWeight.SemiBold,
                    style = MaterialTheme.typography.titleMedium, textAlign = TextAlign.Center)
            }
            val pointName = state.point?.name ?: selectedName.takeIf { state.status == VpnStatus.OFF }
            if (pointName != null) {
                val latency = state.pings[state.point?.id]?.let { " · $it мс" }.orEmpty()
                val exit = remember(pointName) { exitName(pointName) }
                Text(if (connected) "$exit$latency" else pointName, color = Lime.textMuted,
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

@OptIn(ExperimentalMaterial3Api::class)
@Composable
private fun ModePicker(
    mode: String,
    enabled: Boolean,
    changeMode: (String) -> Unit,
) {
    val colors = MaterialTheme.colorScheme
    var expanded by remember { mutableStateOf(false) }
    Box {
        OutlinedCard(
            onClick = { expanded = true }, enabled = enabled,
            modifier = Modifier.fillMaxWidth(), shape = RoundedCornerShape(14.dp),
            colors = CardDefaults.outlinedCardColors(containerColor = Lime.segment),
            border = BorderStroke(1.dp, Lime.line),
        ) {
            Row(Modifier.fillMaxWidth().padding(14.dp), verticalAlignment = Alignment.CenterVertically) {
                Text("Режим подключения", Modifier.weight(1f), color = colors.onSurface)
                Text(modes.getValue(mode), color = Lime.acid)
                WispIcon(Glyph.DOWN, Lime.acid, Modifier.padding(start = 8.dp).size(14.dp))
            }
        }
        if (expanded) ModalBottomSheet(onDismissRequest = { expanded = false }) {
            modes.forEach { (value, label) ->
                DropdownMenuItem(text = {
                    Column {
                        Text(if (mode == value) "✓ $label" else label)
                        Text(modeHint(value), style = MaterialTheme.typography.bodySmall)
                    }
                }, onClick = { expanded = false; changeMode(value) })
            }
        }
    }
}

@Composable
private fun PointsHeading(
    sort: String,
    filters: () -> Unit,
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
                modifier = Modifier.semantics { contentDescription = "Фильтры и сортировка" },
            ) {
                Canvas(Modifier.size(18.dp)) {
                    for (line in 0..2) {
                        val height = size.height * (0.25f + line * 0.25f)
                        drawLine(Lime.acid, Offset(0f, height), Offset(size.width * (1f - line * 0.25f), height), 2.dp.toPx(), StrokeCap.Round)
                    }
                }
            }
            DropdownMenu(expanded = sortMenu, onDismissRequest = { sortMenu = false }) {
                DropdownMenuItem(text = { Text("Фильтры") }, onClick = { sortMenu = false; filters() })
                HorizontalDivider()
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

internal fun rate(bytes: Long): String = when {
    bytes >= 1024 * 1024 -> String.format(Locale.getDefault(), "%.1f МБ/с", bytes / (1024.0 * 1024))
    bytes >= 1024 -> "${bytes / 1024} КБ/с"
    else -> "$bytes Б/с"
}

@Composable
private fun WelcomeScreen(paste: () -> Unit, manual: () -> Unit, camera: () -> Unit,
                          gallery: () -> Unit, settings: () -> Unit) {
    var help by rememberSaveable { mutableStateOf(false) }
    Column(Modifier.fillMaxSize().safeDrawingPadding().verticalScroll(rememberScrollState()).padding(24.dp),
        horizontalAlignment = Alignment.CenterHorizontally, verticalArrangement = Arrangement.Center) {
        Text("Wisp", style = MaterialTheme.typography.displaySmall, color = Lime.acid, fontWeight = FontWeight.Bold)
        Text("Добавь первую подписку", style = MaterialTheme.typography.titleLarge,
            modifier = Modifier.padding(top = 24.dp), textAlign = TextAlign.Center)
        Text("Скопируй ссылку у VPN-провайдера или выбери QR-код.", Modifier.padding(vertical = 16.dp),
            color = Lime.chipText, textAlign = TextAlign.Center)
        Button(onClick = paste, modifier = Modifier.widthIn(max = 360.dp).fillMaxWidth()) { Text("Вставить из буфера") }
        TextButton(onClick = manual) { Text("Ввести ссылку вручную") }
        TextButton(onClick = camera) { Text("Снять QR-код") }
        TextButton(onClick = gallery) { Text("QR-код из галереи") }
        TextButton(onClick = { help = !help }) { Text("Что такое подписка?") }
        if (help) Text("Это личная ссылка на список VPN-серверов. Её выдаёт провайдер в личном кабинете или боте. Wisp обновляет список автоматически. Не делись ссылкой с другими.",
            textAlign = TextAlign.Center, color = Lime.chipText)
        TextButton(onClick = settings) { Text("Настройки", color = Lime.textMuted) }
    }
}
