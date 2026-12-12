package net.stealthsurf.wisp

import android.app.job.JobInfo
import android.app.job.JobParameters
import android.app.job.JobScheduler
import android.app.job.JobService
import android.content.ComponentName
import android.content.Context
import androidx.core.content.edit
import kotlinx.coroutines.*
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.sync.Mutex
import kotlinx.coroutines.sync.withLock

internal object SubscriptionUpdates {
    private const val JOB = 107
    private val lock = Mutex()
    val current = MutableStateFlow<Profiles?>(null)
    const val MISSING = "Выбранная точка удалена. Выбери другую."

    // The scheduled job is just a wake-up. Re-read deadlines before fetching, including after reboot.
    fun schedule(app: Context, profiles: Profiles) {
        val scheduler = app.getSystemService(JobScheduler::class.java)
        val due = profiles.subscriptions.minOfOrNull { it.nextRefreshAt }
        if (due == null) {
            scheduler.cancel(JOB)
            return
        }
        scheduler.schedule(JobInfo.Builder(JOB, ComponentName(app, SubscriptionJob::class.java))
            .setRequiredNetworkType(JobInfo.NETWORK_TYPE_ANY)
            .setMinimumLatency((due - System.currentTimeMillis()).coerceAtLeast(0))
            .setPersisted(true).build())
    }

    suspend fun load(app: Context): Profiles = lock.withLock {
        current.value ?: withContext(Dispatchers.IO) { ProfileStore.load(app) }.also { current.value = it }
    }

    private fun validate(updated: Profiles) {
        require(updated.points.size <= 512) { "В Wisp помещается до 512 точек" }
        require(updated.points.sumOf { it.rawUri.toByteArray().size } <= 4 * 1024 * 1024) { "Список точек больше 4 МБ" }
    }

    suspend fun save(app: Context, before: Profiles, updated: Profiles, scheduleNext: Boolean = true) {
        validate(updated)
        lock.withLock {
            check(current.value == before) { "Список уже изменился. Повтори действие" }
            withContext(NonCancellable + Dispatchers.IO) {
                ProfileStore.save(app, updated)
                val prefs = app.uiPreferences()
                val manual = prefs.getString("mode", "auto") == "manual"
                val selected = prefs.getString("selected-point", null)
                val missing = updated.points.none { it.id == selected }
                if (missing) {
                    prefs.edit { putString("selected-point", if (manual) null else updated.points.firstOrNull()?.id) }
                }
                current.value = updated
                if (before.points.map { it.rawUri }.toSet() != updated.points.map { it.rawUri }.toSet()) {
                    val status = WispVpnService.state.value.status
                    if (status.running && status != VpnStatus.STOPPING) {
                        if (updated.points.isEmpty() || manual && missing) {
                            WispVpnService.stop(app)
                            if (manual && missing) WispNotifications.event(app, "VPN отключён", MISSING)
                        } else WispVpnService.reload(app)
                    }
                }
                if (scheduleNext) schedule(app, updated)
            }
        }
    }

    suspend fun refresh(app: Context, targets: List<Subscription>, background: Boolean = false): Int {
        var success = 0
        for (source in targets) {
            val result = try {
                withContext(Dispatchers.IO) { importProfiles(source.url, source.url) }
            } catch (cancelled: CancellationException) {
                throw cancelled
            } catch (error: Exception) {
                val reason = when (error) {
                    is java.net.SocketTimeoutException -> "Истекло время ожидания"
                    is java.net.UnknownHostException -> "Сервер подписки не найден"
                    is java.io.IOException -> "Ошибка соединения с провайдером"
                    else -> error.message?.takeIf { it.startsWith("Сервер подписки вернул HTTP ") || it == "Подписка больше 4 МБ" }
                        ?: "Не удалось прочитать подписку"
                }
                fail(app, source, reason, background)
                continue
            }
            if (result.report.configs.isEmpty()) {
                fail(app, source, "Нет поддерживаемых точек", background)
                continue
            }
            val before = load(app)
            if (source !in before.subscriptions) continue
            val updated = before.withSubscription(source.url, result)
            try {
                validate(updated)
            } catch (error: IllegalArgumentException) {
                fail(app, source, error.message.orEmpty(), background)
                continue
            }
            save(app, before, updated, !background)
            success++
        }
        return success
    }

    private suspend fun fail(app: Context, source: Subscription, reason: String, background: Boolean) {
        val before = load(app)
        if (source !in before.subscriptions) return
        val updated = before.copy(subscriptions = before.subscriptions.map {
            if (it == source) it.copy(lastFailure = reason, retryAt = System.currentTimeMillis() + 600_000) else it
        })
        save(app, before, updated, !background)
    }
}

class SubscriptionJob : JobService() {
    private var task: Job? = null

    override fun onStartJob(params: JobParameters): Boolean {
        task = CoroutineScope(Dispatchers.Main).launch {
            try {
                val profiles = SubscriptionUpdates.load(applicationContext)
                val due = profiles.subscriptions.filter { it.nextRefreshAt <= System.currentTimeMillis() }
                SubscriptionUpdates.refresh(applicationContext, due, background = true)
                ensureActive()
                jobFinished(params, false)
                SubscriptionUpdates.current.value?.let { SubscriptionUpdates.schedule(applicationContext, it) }
            } catch (cancelled: CancellationException) {
                throw cancelled
            } catch (_: Exception) {
                jobFinished(params, true)
            }
        }
        return true
    }

    override fun onStopJob(params: JobParameters): Boolean {
        task?.cancel()
        return true
    }
}
