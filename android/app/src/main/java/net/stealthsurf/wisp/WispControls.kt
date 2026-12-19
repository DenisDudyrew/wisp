package net.stealthsurf.wisp

import android.annotation.SuppressLint
import android.app.PendingIntent
import android.app.StatusBarManager
import android.appwidget.AppWidgetManager
import android.appwidget.AppWidgetProvider
import android.content.ComponentName
import android.content.Context
import android.content.Intent
import android.graphics.drawable.Icon
import android.net.VpnService
import android.os.Build
import android.os.Bundle
import android.service.quicksettings.Tile
import android.service.quicksettings.TileService
import android.view.View
import android.widget.RemoteViews
import androidx.activity.ComponentActivity
import androidx.activity.result.contract.ActivityResultContracts
import androidx.lifecycle.lifecycleScope
import androidx.lifecycle.withResumed
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.Job
import kotlinx.coroutines.flow.distinctUntilChangedBy
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext

internal enum class WidgetKind(val provider: Class<out WispWidgetProvider>, val layout: Int, val title: String) {
    POWER(WispPowerWidget::class.java, R.layout.wisp_widget_power, "Кнопка VPN · 1×1"),
    COMPACT(WispCompactWidget::class.java, R.layout.wisp_widget_compact, "Компактный · 2×1"),
    LATENCY(WispLatencyWidget::class.java, R.layout.wisp_widget_latency, "Сервер и пинг · 3×1"),
    SPEED(WispSpeedWidget::class.java, R.layout.wisp_widget_speed, "Скорость VPN · 2×2"),
    WIDE(WispWideWidget::class.java, R.layout.wisp_widget_wide, "Состояние VPN · 4×2"),
}

internal object WispControls {
    private const val FLAGS = PendingIntent.FLAG_IMMUTABLE or PendingIntent.FLAG_UPDATE_CURRENT

    fun activityIntent(context: Context) = Intent(context, WispControlActivity::class.java)
        .addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)

    fun activityPendingIntent(context: Context) = PendingIntent.getActivity(context, 0, activityIntent(context), FLAGS)

    fun mainIntent(context: Context) = Intent(context, MainActivity::class.java)
        .addFlags(Intent.FLAG_ACTIVITY_NEW_TASK or Intent.FLAG_ACTIVITY_CLEAR_TOP or Intent.FLAG_ACTIVITY_SINGLE_TOP)

    fun mainPendingIntent(context: Context) = PendingIntent.getActivity(context, 0, mainIntent(context), FLAGS)

    fun toggle(context: Context, openControls: () -> Unit) {
        val status = WispVpnService.state.value.status
        if (status == VpnStatus.STOPPING) return

        val handled = runCatching {
            when {
                status.running -> {
                    WispVpnService.stop(context)
                    true
                }
                VpnService.prepare(context) == null -> {
                    WispVpnService.start(context)
                    true
                }
                else -> false
            }
        }.getOrDefault(false)
        if (!handled) openControls()
    }

    fun requestWidget(context: Context, kind: WidgetKind, manual: () -> Unit) {
        val provider = kind.provider
        val manager = AppWidgetManager.getInstance(context)
        val requested = runCatching {
            manager.isRequestPinAppWidgetSupported &&
                manager.requestPinAppWidget(ComponentName(context, provider), null, null)
        }.getOrDefault(false)
        if (!requested) manual()
    }

    fun requestTile(context: Context, message: (String) -> Unit) {
        val manual = "Открой шторку, нажми «Изменить» и добавь плитку Wisp"
        if (Build.VERSION.SDK_INT < 33) {
            message(manual)
            return
        }
        try {
            context.getSystemService(StatusBarManager::class.java).requestAddTileService(
                ComponentName(context, WispTileService::class.java), "Wisp",
                Icon.createWithResource(context, R.drawable.ic_tile_wisp), context.mainExecutor,
            ) { result ->
                when (result) {
                    StatusBarManager.TILE_ADD_REQUEST_RESULT_TILE_ALREADY_ADDED -> message("Плитка Wisp уже в шторке")
                    StatusBarManager.TILE_ADD_REQUEST_RESULT_TILE_NOT_ADDED,
                    StatusBarManager.TILE_ADD_REQUEST_RESULT_TILE_ADDED -> Unit
                    else -> message(manual)
                }
            }
        } catch (_: RuntimeException) {
            message(manual)
        }
    }

    fun observe(scope: CoroutineScope, render: (VpnState) -> Unit): Job = scope.launch {
        WispVpnService.state.distinctUntilChangedBy { it.status to it.point?.name }.collect(render)
    }
}

// Consent uses ComponentActivity's registry directly and does not create a Fragment.
@SuppressLint("InvalidFragmentVersionForActivityResult")
class WispControlActivity : ComponentActivity() {
    private var waitingForConsent = false

    private val consent = registerForActivityResult(ActivityResultContracts.StartActivityForResult()) { result ->
        waitingForConsent = false
        if (result.resultCode == RESULT_OK) {
            lifecycleScope.launch { lifecycle.withResumed { changeVpn() } }
        } else finish()
    }

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        waitingForConsent = savedInstanceState?.getBoolean("waiting-for-consent") == true
        if (waitingForConsent) return

        lifecycleScope.launch {
            if (WispVpnService.state.value.status.running || VpnService.prepare(this@WispControlActivity) == null) {
                lifecycle.withResumed { changeVpn() }
                return@launch
            }
            val hasPoints = withContext(Dispatchers.IO) {
                runCatching { ProfileStore.load(this@WispControlActivity).points.isNotEmpty() }.getOrDefault(false)
            }
            if (!hasPoints) {
                openWisp()
                return@launch
            }
            val permission = VpnService.prepare(this@WispControlActivity)
            lifecycle.withResumed {
                if (permission == null) changeVpn() else {
                    waitingForConsent = true
                    consent.launch(permission)
                }
            }
        }
    }

    override fun onSaveInstanceState(outState: Bundle) {
        outState.putBoolean("waiting-for-consent", waitingForConsent)
        super.onSaveInstanceState(outState)
    }

    private fun changeVpn() {
        WispControls.toggle(this, ::openWisp)
        finish()
    }

    private fun openWisp() {
        startActivity(WispControls.mainIntent(this))
        finish()
    }
}

class WispTileService : TileService() {
    private val listeningScope = CoroutineScope(Dispatchers.Main.immediate)
    private var observation: Job? = null

    override fun onStartListening() {
        super.onStartListening()
        observation?.cancel()
        observation = WispControls.observe(listeningScope, ::render)
    }

    override fun onStopListening() {
        observation?.cancel()
        observation = null
        super.onStopListening()
    }

    override fun onDestroy() {
        observation?.cancel()
        super.onDestroy()
    }

    override fun onClick() {
        super.onClick()
        if (isLocked) unlockAndRun(::toggle) else toggle()
    }

    private fun toggle() {
        WispControls.toggle(this) {
            if (Build.VERSION.SDK_INT >= 34) {
                startActivityAndCollapse(WispControls.activityPendingIntent(this))
            } else {
                launchControlsBeforeAndroid14()
            }
        }
    }

    // The PendingIntent overload is only available on Android 14 and newer.
    @SuppressLint("StartActivityAndCollapseDeprecated")
    @Suppress("DEPRECATION")
    private fun launchControlsBeforeAndroid14() = startActivityAndCollapse(WispControls.activityIntent(this))

    private fun render(state: VpnState) {
        val tile = qsTile ?: return
        tile.label = "Wisp"
        tile.state = when (state.status) {
            VpnStatus.CONNECTED -> Tile.STATE_ACTIVE
            VpnStatus.STOPPING -> Tile.STATE_UNAVAILABLE
            else -> Tile.STATE_INACTIVE
        }
        if (Build.VERSION.SDK_INT >= 29) tile.subtitle = state.status.title
        tile.contentDescription = "Wisp. ${state.status.title}"
        tile.updateTile()
    }
}

abstract class WispWidgetProvider(private val layout: Int) : AppWidgetProvider() {
    override fun onReceive(context: Context, intent: Intent) {
        if (intent.action == TOGGLE) {
            WispControls.toggle(context) {
                runCatching { context.startActivity(WispControls.activityIntent(context)) }
            }
            return
        }
        super.onReceive(context, intent)
    }

    override fun onUpdate(context: Context, manager: AppWidgetManager, ids: IntArray) {
        if (layout == R.layout.wisp_widget_speed) speedInstalled = ids.isNotEmpty()
        if (ids.isNotEmpty()) manager.updateAppWidget(ids, widget(context, layout, javaClass, WispVpnService.state.value))
    }

    companion object {
        private const val TOGGLE = "com.denisdudyrew.wisp.WIDGET_TOGGLE"

        internal fun observeWidgets(context: Context, scope: CoroutineScope) {
            scope.launch {
                var previous: VpnState? = null
                WispVpnService.state.collect { state ->
                    val old = previous
                    previous = state
                    when {
                        old == null || old.status != state.status || old.point != state.point ->
                            renderAll(context, state)
                        state.status == VpnStatus.CONNECTED -> {
                            if (old.pings[state.point?.id] != state.pings[state.point?.id])
                                renderAll(context, state, WidgetKind.LATENCY)
                            if (speedInstalled && (old.upload != state.upload || old.download != state.download))
                                renderAll(context, state, WidgetKind.SPEED)
                        }
                    }
                }
            }
        }

        private var speedInstalled = false

        private fun renderAll(context: Context, state: VpnState, only: WidgetKind? = null) {
            val manager = AppWidgetManager.getInstance(context)
            for (kind in WidgetKind.entries) {
                if (only != null && kind != only) continue
                val provider = kind.provider
                val layout = kind.layout
                val component = ComponentName(context, provider)
                val installed = manager.getAppWidgetIds(component).isNotEmpty()
                if (kind == WidgetKind.SPEED) speedInstalled = installed
                if (installed) {
                    manager.updateAppWidget(component, widget(context, layout, provider, state))
                }
            }
        }

        private fun widget(context: Context, layout: Int, provider: Class<*>, state: VpnState): RemoteViews {
            val status = state.status
            val connected = status == VpnStatus.CONNECTED
            val wide = layout == R.layout.wisp_widget_wide
            // Preparing a VPN may replace another provider. Only do it in response to a tap.
            val toggle = if (!status.running) WispControls.activityPendingIntent(context) else PendingIntent.getBroadcast(
                context, 0, Intent(context, provider).setAction(TOGGLE),
                PendingIntent.FLAG_IMMUTABLE or PendingIntent.FLAG_UPDATE_CURRENT,
            )
            val action = when {
                status == VpnStatus.STOPPING -> "Отключаем VPN"
                status.running -> "Отключить VPN"
                else -> "Подключить VPN"
            }
            val statusColor = when (status) {
                VpnStatus.OFF -> R.color.wisp_widget_muted
                VpnStatus.CONNECTED -> R.color.wisp_widget_lime
                VpnStatus.ERROR -> R.color.wisp_widget_error
                else -> R.color.wisp_widget_amber
            }
            return RemoteViews(context.packageName, layout).apply {
                val power = layout == R.layout.wisp_widget_power
                val tint = when {
                    connected -> R.color.wisp_widget_ink_text
                    status == VpnStatus.OFF -> R.color.wisp_widget_lime
                    else -> statusColor
                }
                setInt(R.id.widget_toggle, "setBackgroundResource", if (connected) R.drawable.widget_toggle_active else R.drawable.widget_toggle)
                setInt(R.id.widget_toggle, "setColorFilter", context.getColor(tint))
                setContentDescription(R.id.widget_toggle, "${status.title}. $action")
                setOnClickPendingIntent(R.id.widget_toggle, toggle)
                if (power) return@apply
                setTextViewText(R.id.widget_status, if (wide) status.title else when (status) {
                    VpnStatus.CONNECTED -> "Подключён"
                    VpnStatus.OFF -> "Отключён"
                    VpnStatus.ERROR -> "Сбой VPN"
                    VpnStatus.RECOVERING -> "Восстанавливаем"
                    VpnStatus.STOPPING -> "Отключаем"
                    else -> "Подключаем"
                })
                setTextColor(R.id.widget_status, context.getColor(statusColor))
                setInt(R.id.widget_panel, "setBackgroundResource", if (connected) R.drawable.widget_panel_active else R.drawable.widget_panel)
                if (layout == R.layout.wisp_widget_latency) {
                    val point = state.point.takeIf { connected }
                    setTextViewText(R.id.widget_point, point?.let { exitName(it.name) } ?: "Wisp")
                    if (point != null) {
                        val ping = state.pings[point.id]?.let { "$it мс" } ?: "Нет замера"
                        setTextViewText(R.id.widget_status, "$ping · ${point.protocol}")
                    }
                }
                if (layout == R.layout.wisp_widget_speed) {
                    val down = if (connected) rate(state.download) else "—"
                    val up = if (connected) rate(state.upload) else "—"
                    setTextViewText(R.id.widget_download, "↓  $down")
                    setTextViewText(R.id.widget_upload, "↑  $up")
                    setContentDescription(R.id.widget_download, "Приём $down")
                    setContentDescription(R.id.widget_upload, "Отправка $up")
                }
                setOnClickPendingIntent(R.id.widget_details, WispControls.mainPendingIntent(context))
                if (wide) {
                    val point = state.point?.name
                    setTextViewText(R.id.widget_point, point.orEmpty())
                    setViewVisibility(R.id.widget_point, if (point == null) View.GONE else View.VISIBLE)
                }
            }
        }
    }
}

class WispCompactWidget : WispWidgetProvider(R.layout.wisp_widget_compact)
class WispWideWidget : WispWidgetProvider(R.layout.wisp_widget_wide)
class WispPowerWidget : WispWidgetProvider(R.layout.wisp_widget_power)
class WispLatencyWidget : WispWidgetProvider(R.layout.wisp_widget_latency)
class WispSpeedWidget : WispWidgetProvider(R.layout.wisp_widget_speed)
