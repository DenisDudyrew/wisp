package net.stealthsurf.wisp

import android.app.NotificationManager
import android.content.Context
import android.content.Intent
import android.content.pm.ServiceInfo
import android.net.VpnService
import androidx.core.content.edit
import android.os.Build
import android.os.SystemClock
import android.util.Log
import io.nekohasekai.libbox.CommandServer
import io.nekohasekai.libbox.CommandServerHandler
import io.nekohasekai.libbox.Libbox
import io.nekohasekai.libbox.OverrideOptions
import io.nekohasekai.libbox.SetupOptions
import io.nekohasekai.libbox.SystemProxyStatus
import kotlinx.coroutines.*
import kotlinx.coroutines.flow.MutableSharedFlow
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.asStateFlow
import kotlinx.coroutines.flow.update
import kotlinx.coroutines.flow.collectLatest
import kotlinx.coroutines.flow.firstOrNull
import org.json.JSONObject
import uniffi.wisp_core.ConfigInfo
import uniffi.wisp_core.RoutingPolicy
import uniffi.wisp_core.routedConfig
import java.io.File
import java.net.InetAddress
import java.net.ServerSocket
import java.util.UUID

internal enum class VpnStatus(val title: String, val running: Boolean = true) {
    OFF("VPN отключён", false),
    STARTING("Подключаем VPN"),
    SEARCHING("Ищем рабочую точку"),
    CONNECTED("VPN подключён"),
    RECOVERING("Восстанавливаем соединение"),
    STOPPING("Отключаем VPN"),
    ERROR("Ошибка подключения", false),
}

internal data class VpnState(
    val status: VpnStatus = VpnStatus.OFF,
    val point: ConfigInfo? = null,
    val progress: String? = null,
    val choiceReason: String? = null,
    val measuredAt: Map<String, Long> = emptyMap(),
    val pings: Map<String, Int?> = emptyMap(),
    val probeProgress: ProbeProgress? = null,
    val upload: Long = 0,
    val download: Long = 0,
    val connectedSince: Long? = null,
)

class WispVpnService : VpnService() {
    companion object {
        const val STOP = "wisp.vpn.STOP"
        internal const val NOTIFY_POINT_SWITCH = "notify-point-switch"
        private const val START = "wisp.vpn.START"
        private const val RELOAD = "wisp.vpn.RELOAD"
        private const val REQUESTED = "vpn-requested"
        private const val TAG = "WispVpn"
        private const val POINT_SCAN_INTERVAL_MS = 6 * 60 * 60 * 1000L
        private val mutableState = MutableStateFlow(VpnState())
        internal val state = mutableState.asStateFlow()
        private val checkRequests = MutableSharedFlow<Unit>(extraBufferCapacity = 1)
        private var boxDirectory: File? = null

        internal fun start(context: Context) = context.startForegroundService(
            Intent(context, WispVpnService::class.java).setAction(START),
        )

        internal fun stop(context: Context) = context.startService(
            Intent(context, WispVpnService::class.java).setAction(STOP),
        )

        internal fun reload(context: Context) {
            if (!state.value.status.running || state.value.status == VpnStatus.STOPPING) return
            context.startService(Intent(context, WispVpnService::class.java).setAction(RELOAD))
        }

        internal fun checkPoints() {
            checkRequests.tryEmit(Unit)
        }
    }

    private val lifecycleScope = CoroutineScope(SupervisorJob() + Dispatchers.Main.immediate)
    private var operation: Job? = null
    private var epoch = 0
    private val notifications get() = getSystemService(NotificationManager::class.java)

    override fun onStartCommand(intent: Intent?, flags: Int, startId: Int): Int {
        val settings = uiPreferences()
        val action = intent?.action
        if (action == STOP) {
            disconnect()
            return START_NOT_STICKY
        }
        if (action == RELOAD && (!mutableState.value.status.running || mutableState.value.status == VpnStatus.STOPPING)) {
            stopSelf(startId)
            return START_NOT_STICKY
        }
        val initiated = action == START || action == RELOAD
        val restore = settings.getBoolean(REQUESTED, false) || Build.VERSION.SDK_INT >= 29 && isAlwaysOn
        if (!initiated && !restore) {
            stopSelf(startId)
            return START_NOT_STICKY
        }
        if (prepare(this) != null) {
            stopWithError("Android больше не разрешает запуск VPN")
            return START_NOT_STICKY
        }

        val initial = VpnState(VpnStatus.STARTING)
        try {
            val notice = WispNotifications.ongoing(this, initial.status, null)
            if (Build.VERSION.SDK_INT >= 34) {
                startForeground(WispNotifications.VPN_ID, notice, ServiceInfo.FOREGROUND_SERVICE_TYPE_SYSTEM_EXEMPTED)
            } else {
                startForeground(WispNotifications.VPN_ID, notice)
            }
        } catch (_: RuntimeException) {
            stopWithError("Android отклонил запуск VPN в фоне")
            return START_NOT_STICKY
        }
        settings.edit().putBoolean(REQUESTED, true).apply()
        val previousPoint = mutableState.value.point?.id.takeIf { action == RELOAD }
        val ticket = ++epoch
        mutableState.value = initial
        replaceOperation {
            try {
                runTunnel(ticket, previousPoint)
            } catch (cancelled: CancellationException) {
                throw cancelled
            } catch (failure: Exception) {
                Log.w(TAG, "VPN startup or runtime failure: ${failure.javaClass.simpleName}")
                if (ticket == epoch) {
                    val message = if (failure is TunnelSettingsException) failure.message.orEmpty()
                        else "Проверь точки и попробуй подключиться снова"
                    stopWithError(message)
                }
            }
        }
        return START_STICKY
    }

    private fun replaceOperation(block: suspend () -> Unit) {
        val previous = operation
        previous?.cancel()
        operation = lifecycleScope.launch {
            withContext(NonCancellable) { previous?.join() }
            ensureActive()
            block()
        }
    }

    private fun disconnect() {
        uiPreferences().edit().putBoolean(REQUESTED, false).apply()
        ++epoch
        if (mutableState.value.status.running) mutableState.value = VpnState(VpnStatus.STOPPING)
        replaceOperation {
            mutableState.value = VpnState()
            stopForeground(STOP_FOREGROUND_REMOVE)
            stopSelf()
        }
    }

    private fun stopWithError(message: String) {
        uiPreferences().edit().putBoolean(REQUESTED, false).apply()
        ++epoch
        operation?.cancel()
        mutableState.value = VpnState(VpnStatus.ERROR, progress = message)
        WispNotifications.event(this, VpnStatus.ERROR.title, message)
        stopForeground(STOP_FOREGROUND_REMOVE)
        stopSelf()
    }

    override fun onRevoke() {
        lifecycleScope.launch { disconnect() }
    }

    override fun onDestroy() {
        ++epoch
        lifecycleScope.cancel()
        if (mutableState.value.status.running) mutableState.value = VpnState()
        super.onDestroy()
    }

    private fun publish(ticket: Int, status: VpnStatus, point: ConfigInfo?, message: String? = null) {
        if (epoch != ticket) return
        val old = mutableState.value
        if (old.status == status && old.point?.id == point?.id && old.progress == message) return
        mutableState.update {
            val connectedSince = it.connectedSince ?: SystemClock.elapsedRealtime().takeIf { status == VpnStatus.CONNECTED }
            it.copy(status = status, point = point, progress = message, connectedSince = connectedSince)
        }
        if (status == VpnStatus.CONNECTED && point != null && (old.status != status || old.point?.id != point.id)) {
            val prefs = uiPreferences()
            val recent = prefs.getString("recent", "").orEmpty().split(',').filter { it.isNotBlank() && it != point.id }
            prefs.edit { putString("recent", (listOf(point.id) + recent).take(10).joinToString(",")) }
        }
        if (old.status != status || old.point?.id != point?.id) {
            notifications.notify(WispNotifications.VPN_ID, WispNotifications.ongoing(this, status, point?.name))
        }
    }

    private fun noEligiblePoints(): Nothing =
        throw TunnelSettingsException("Нет подходящих точек. Россия доступна вручную, LTE — в мобильной сети или вручную.")

    private suspend fun runTunnel(ticket: Int, previousPoint: String?) {
        val settings = uiPreferences()
        val profiles = withContext(Dispatchers.IO) { ProfileStore.load(this@WispVpnService).points }
        if (profiles.isEmpty()) throw TunnelSettingsException("Добавь точку или подписку")
        val mode = settings.getString("mode", "auto") ?: "auto"
        // Exclude Russian exits from the native selector even after a network change.
        val nodes = profiles.filter { CheckPolicy.eligible(it.name, mode, cellular = true) }
        val ranked = mode != "manual" && nodes.size > 1
        val saved = settings.getString("selected-point", null)
        val cellular = cellularDefault()
        val initial = nodes.filter { CheckPolicy.eligible(it.name, mode, cellular) }
        if (initial.isEmpty()) noEligiblePoints()
        val selected = initial.firstOrNull { ranked && it.id == previousPoint }
            ?: initial.firstOrNull { it.id == saved }
            ?: if (mode == "manual") throw TunnelSettingsException(SubscriptionUpdates.MISSING) else initial.first()
        val excluded = settings.getStringSet("excluded-packages", emptySet()).orEmpty().toSet() - packageName
        val platform = AndroidTunnel(this, excluded)
        val secret = UUID.randomUUID().toString()
        val port = withContext(Dispatchers.IO) {
            ServerSocket(0, 1, InetAddress.getByName("127.0.0.1")).use { it.localPort }
        }
        val clash = ClashClient(port, secret)
        var server: CommandServer? = null
        try {
            withContext(Dispatchers.IO) {
                val direct = domainList(settings.getString("direct-domains", "").orEmpty())
                val proxy = domainList(settings.getString("proxy-domains", "").orEmpty())
                val routingMode = settings.getString("routing-mode", "custom") ?: "custom"
                val region = if (routingMode == "russia") RussianLists.load(this@WispVpnService) else ""
                val policy = RoutingPolicy(routingMode, settings.getBoolean("allow-lan", false), direct, proxy, region)
                val generated = try {
                    routedConfig(nodes.map { it.rawUri }, selected.rawUri, if (ranked) "ranked" else "manual", policy, "")
                } catch (_: Exception) {
                    throw TunnelSettingsException("Проверь адреса в правилах маршрутизации и формат точек")
                }
                val config = JSONObject(generated)
                config.getJSONArray("inbounds").getJSONObject(0).apply {
                    remove("interface_name")
                    put("mtu", 1500)
                }
                config.getJSONObject("experimental").getJSONObject("clash_api").apply {
                    put("external_controller", "127.0.0.1:$port")
                    put("secret", secret)
                }

                val directory = setupBox()
                val native = Libbox.newCommandServer(commandHandler(), platform)
                server = native
                try {
                    native.startOrReloadService(config.toString(), OverrideOptions())
                } finally {
                    // libbox briefly writes its config snapshot into the private cache directory.
                    File(directory, "configuration.json").delete()
                }
            }
            coroutineScope {
                launch {
                    while (isActive) {
                        try {
                            withContext(Dispatchers.IO) {
                                clash.readTraffic { up, down ->
                                    mutableState.update { it.copy(upload = up, download = down) }
                                }
                            }
                        } catch (cancelled: CancellationException) {
                            throw cancelled
                        } catch (_: Exception) {
                            mutableState.update { it.copy(upload = 0, download = 0) }
                        }
                        delay(1_000)
                    }
                }
                monitor(ticket, nodes, selected, ranked, mode, previousPoint, platform, clash)
            }
        } finally {
            withContext(NonCancellable + Dispatchers.IO) {
                server?.let {
                    runCatching { it.closeService() }
                    runCatching { it.close() }
                }
                runCatching { platform.close() }
            }
        }
    }

    private fun setupBox(): File {
        boxDirectory?.let { return it }
        val directory = File(cacheDir, "sing-box").apply { mkdirs() }
        Libbox.setup(SetupOptions().apply {
            basePath = directory.path
            workingPath = directory.path
            tempPath = directory.path
            logMaxLines = 30
            fixAndroidStack = true
            oomKillerDisabled = true
            crashReportSource = "wisp"
        })
        boxDirectory = directory
        return directory
    }

    private fun commandHandler() = object : CommandServerHandler {
        override fun serviceStop() = Unit
        override fun serviceReload() = Unit
        override fun getSystemProxyStatus() = SystemProxyStatus()
        override fun setSystemProxyEnabled(enabled: Boolean) = Unit
        override fun triggerNativeCrash() = Unit
        override fun writeDebugMessage(message: String) = Unit
        override fun connectSSHAgent(): Int = error("SSH agent is unavailable")
    }

    private suspend fun monitor(
        ticket: Int,
        nodes: List<ConfigInfo>,
        selected: ConfigInfo,
        ranked: Boolean,
        mode: String,
        previousPoint: String?,
        platform: AndroidTunnel,
        clash: ClashClient,
    ): Unit = coroutineScope {
        val power = getSystemService(android.os.PowerManager::class.java)
        fun canScan() = CheckPolicy.allowScan(power.isInteractive, power.isPowerSaveMode, platform.isMetered())
        val ratings = PointRatings(this@WispVpnService)
        val byId = nodes.associateBy { it.id }
        val nonCellular = nodes.filter { CheckPolicy.eligible(it.name, mode, false) }
        fun candidatesForLink() = if (platform.isCellular()) nodes else nonCellular
        var active: ConfigInfo? = null
        var routeTag: String? = selected.id
        var preferred = previousPoint
        var network = platform.networkKey()
        var workingSince = 0L
        var lostNotified = false
        var lastGood: ConfigInfo? = null
        var nextScan = SystemClock.elapsedRealtime() + POINT_SCAN_INTERVAL_MS
        var scan: Job? = null

        suspend fun verify(point: ConfigInfo, retry: Boolean): Int? {
            repeat(if (retry) 2 else 1) { attempt ->
                val result = withContext(Dispatchers.IO) {
                    platform.vpnNetwork()?.let { clash.verifiedDelay(it) }
                }
                if (result != null || platform.networkKey() != network) return result
                if (retry && attempt == 0) {
                    publish(ticket, if (lastGood == null) VpnStatus.SEARCHING else VpnStatus.RECOVERING, point, "Повторяем проверку")
                    workingSince = SystemClock.elapsedRealtime()
                    delay(300)
                }
            }
            return null
        }

        fun scanPoints(scheduled: Boolean = false) {
            val scanNetwork = network ?: return
            if (active == null || scan?.isActive == true) return
            val targets = candidatesForLink()
            scan = launch {
                val passing = mutableMapOf<String, Int>()
                val failing = mutableSetOf<String>()
                var completed = 0
                mutableState.update { it.copy(probeProgress = ProbeProgress(0, targets.size)) }
                try {
                    probePoints(targets, parallelism = 10) { point ->
                        point.id to clash.probePoint(point.id)
                    }.collect { (tag, result) ->
                        if (epoch != ticket || platform.networkKey() != scanNetwork || active == null || (scheduled && !canScan())) {
                            currentCoroutineContext().cancel()
                            return@collect
                        }
                        when (result) {
                            is ClashClient.PointProbe.Reachable -> passing[tag] = result.milliseconds
                            ClashClient.PointProbe.Failed -> failing += tag
                            ClashClient.PointProbe.Unavailable -> Unit
                        }
                        completed++
                        mutableState.update {
                            val pings = if (result == ClashClient.PointProbe.Unavailable || tag == active?.id) it.pings
                                else it.pings + (tag to (result as? ClashClient.PointProbe.Reachable)?.milliseconds)
                            it.copy(pings = pings,
                                measuredAt = if (pings === it.pings) it.measuredAt else it.measuredAt + (tag to System.currentTimeMillis()),
                                probeProgress = ProbeProgress(completed, targets.size))
                        }
                    }
                    if (platform.networkKey() == scanNetwork && active != null) {
                        ratings.recordPass(scanNetwork, passing, failing)
                    }
                } finally {
                    if (epoch == ticket) mutableState.update { it.copy(probeProgress = null) }
                }
            }
        }

        launch { checkRequests.collect { scanPoints() } }

        suspend fun runChecks() {
            while (currentCoroutineContext().isActive) {
                val observedNetwork = platform.networkKey()
                if (network != observedNetwork) {
                    scan?.cancel()
                    network = observedNetwork
                    preferred = active?.id ?: lastGood?.id ?: preferred
                    active = null
                    workingSince = 0
                    mutableState.update { it.copy(pings = emptyMap(), measuredAt = emptyMap()) }
                }
                if (observedNetwork == null) {
                    publish(ticket, VpnStatus.RECOVERING, lastGood, "Ждём Wi-Fi или мобильную сеть")
                    delay(1_000)
                    continue
                }

                val eligible = candidatesForLink()
                if (eligible.isEmpty()) noEligiblePoints()
                if (active != null && active !in eligible) {
                    scan?.cancel()
                    active = null
                    workingSince = 0
                }
                val previouslyActive = active
                if (previouslyActive != null) {
                    val elapsed = verify(previouslyActive, retry = true)
                    if (platform.networkKey() != network) continue
                    if (elapsed != null) {
                        val now = SystemClock.elapsedRealtime()
                        ratings.recordPass(network, mapOf(previouslyActive.id to elapsed), emptySet(), (now - workingSince) / 1000)
                        mutableState.update { it.copy(pings = it.pings + (previouslyActive.id to elapsed),
                            measuredAt = it.measuredAt + (previouslyActive.id to System.currentTimeMillis())) }
                        publish(ticket, VpnStatus.CONNECTED, previouslyActive)
                        if (now >= nextScan) {
                            if (canScan()) {
                                scanPoints(scheduled = true)
                                nextScan = now + POINT_SCAN_INTERVAL_MS
                            } else {
                                nextScan = now + 15 * 60_000L
                            }
                        }
                        delay(CheckPolicy.interval(mode, now - workingSince, power.isInteractive,
                            power.isPowerSaveMode, platform.isMetered()))
                        continue
                    }
                    scan?.cancel()
                    active = null
                    workingSince = 0
                }

                val ordered = if (ranked) {
                    val key = network
                    val preference = uiPreferences().getString("autoPreferred", null)
                    withContext(Dispatchers.Default) { ratings.order(eligible.map { it.id }, key, mode, preference) }
                } else listOf(selected.id)
                val first = preferred?.takeIf { it in ordered }
                preferred = null
                val candidates = when {
                    first != null -> listOf(first) + (ordered - first)
                    previouslyActive != null -> (ordered - previouslyActive.id) + previouslyActive.id
                    else -> ordered
                }
                val failed = linkedSetOf<String>()
                previouslyActive?.let { failed.add(it.id) }
                // Give the top choice one direct attempt. Race backups without touching
                // the selector, then verify the winner over Android's VPN network.
                val pending = candidates.toMutableList()
                var index = -1
                while (pending.isNotEmpty()) {
                    index++
                    if (platform.networkKey() != network) break
                    val tag = if (pending.size == 1 || (index == 0 && previouslyActive == null)) {
                        pending.removeAt(0)
                    } else {
                        val rejected = mutableSetOf<String>()
                        val winner = probePoints(pending.toList(), parallelism = 6) { id ->
                            id to clash.probePoint(id)
                        }.firstOrNull { (id, result) ->
                            if (result == ClashClient.PointProbe.Failed) rejected.add(id)
                            result is ClashClient.PointProbe.Reachable
                        }
                        pending.removeAll(rejected)
                        failed.addAll(rejected)
                        // If the local API was unavailable, fall back to a real tunnel check.
                        val next = winner?.first ?: pending.firstOrNull() ?: break
                        pending.remove(next)
                        next
                    }
                    if (platform.networkKey() != network) break
                    val point = byId.getValue(tag)
                    val progress = if (ranked) "Точка ${index + 1} из ${candidates.size}" else "Проверяем трафик"
                    publish(ticket, if (lastGood == null) VpnStatus.SEARCHING else VpnStatus.RECOVERING, point, progress)
                    if (point !in candidatesForLink()) break
                    if (routeTag != tag) {
                        if (!withContext(Dispatchers.IO) { clash.select(tag) }) continue
                        routeTag = tag
                    }
                    val elapsed = verify(point, retry = !ranked)
                    if (platform.networkKey() != network) break
                    mutableState.update { it.copy(pings = it.pings + (tag to elapsed),
                            measuredAt = it.measuredAt + (tag to System.currentTimeMillis())) }
                    if (elapsed == null) {
                        failed.add(tag)
                        continue
                    }
                    val old = lastGood
                    active = point
                    lastGood = point
                    workingSince = SystemClock.elapsedRealtime()
                    ratings.recordPass(network, mapOf(tag to elapsed), failed - tag)
                    val reason = when {
                        !ranked -> if (mode == "manual") "Выбрана вручную" else "Единственная точка"
                        tag == first -> "Восстановлен предыдущий маршрут"
                        index > 0 -> "Первая рабочая из ${index + 1} проверенных"
                        mode == "auto" && tag == uiPreferences().getString("autoPreferred", null) -> "Авто · предпочтительная точка"
                        else -> modeHint(mode)
                    }
                    mutableState.update { it.copy(choiceReason = "$reason · при выборе $elapsed мс") }
                    publish(ticket, VpnStatus.CONNECTED, point)
                    when {
                        old != null && old.id != tag -> {
                            ratings.switched(old.name, point.name)
                            if (uiPreferences().getBoolean(NOTIFY_POINT_SWITCH, true)) {
                                WispNotifications.event(this@WispVpnService, "VPN сменил точку", point.name)
                            }
                        }
                        lostNotified -> WispNotifications.event(this@WispVpnService, "VPN снова подключён", point.name)
                    }
                    lostNotified = false
                    break
                }

                if (platform.networkKey() != network) continue
                if (active == null) {
                    publish(ticket, VpnStatus.RECOVERING, lastGood, "Ждём рабочее соединение")
                    if (!lostNotified) {
                        WispNotifications.event(this@WispVpnService, "VPN ищет соединение", "Wisp продолжит попытки автоматически")
                        lostNotified = true
                    }
                    delay(1_500)
                } else {
                    delay(CheckPolicy.interval(mode, 0, power.isInteractive, power.isPowerSaveMode, platform.isMetered()))
                }
            }
        }

        var initial = true
        try {
            platform.linkChanges.collectLatest {
                if (!initial) {
                    scan?.cancel()
                    preferred = active?.id ?: lastGood?.id ?: preferred
                    active = null
                    workingSince = 0
                    // A cancelled selector request may have already changed the native route.
                    if (ranked) routeTag = null
                    publish(ticket, VpnStatus.RECOVERING, lastGood, "Проверяем сеть")
                }
                initial = false
                runChecks()
            }
        } finally {
            scan?.cancel()
        }
    }

    private class TunnelSettingsException(message: String) : Exception(message)
}

internal fun domainList(value: String) = value.split(Regex("[,;\\s]+")).map(String::trim).filter(String::isNotEmpty)
