package net.stealthsurf.wisp

import android.Manifest
import android.app.Application
import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.content.Context
import android.content.Intent
import android.content.pm.PackageManager
import android.os.Build
import androidx.core.app.NotificationCompat
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import com.google.firebase.FirebaseApp
import com.google.firebase.messaging.FirebaseMessaging
import com.google.firebase.messaging.FirebaseMessagingService
import com.google.firebase.messaging.RemoteMessage

class WispApplication : Application() {
    override fun onCreate() {
        super.onCreate()
        WispNotifications.createChannels(this)
        WispControls.observe(CoroutineScope(Dispatchers.Main.immediate)) { state ->
            WispWidgetProvider.renderAll(this, state)
        }
    }
}

internal object WispNotifications {
    const val VPN_ID = 10
    private const val EVENT_ID = 11
    private const val VPN = "wisp_vpn"
    private const val EVENTS = "wisp_events"
    private const val ANNOUNCEMENTS = "wisp_announcements"

    fun createChannels(context: Context) {
        context.getSystemService(NotificationManager::class.java).createNotificationChannels(listOf(
            NotificationChannel(VPN, "Состояние VPN", NotificationManager.IMPORTANCE_LOW),
            NotificationChannel(EVENTS, "События подключения", NotificationManager.IMPORTANCE_DEFAULT),
            NotificationChannel(ANNOUNCEMENTS, "Новости Wisp", NotificationManager.IMPORTANCE_DEFAULT),
        ))
    }

    private fun openApp(context: Context) = PendingIntent.getActivity(
        context, 0,
        Intent(context, MainActivity::class.java).addFlags(Intent.FLAG_ACTIVITY_CLEAR_TOP or Intent.FLAG_ACTIVITY_SINGLE_TOP),
        PendingIntent.FLAG_IMMUTABLE or PendingIntent.FLAG_UPDATE_CURRENT,
    )

    fun ongoing(context: Context, status: VpnStatus, point: String?): Notification {
        val disconnect = PendingIntent.getService(
            context, VPN_ID, Intent(context, WispVpnService::class.java).setAction(WispVpnService.STOP),
            PendingIntent.FLAG_IMMUTABLE or PendingIntent.FLAG_UPDATE_CURRENT,
        )
        return NotificationCompat.Builder(context, VPN)
            .setSmallIcon(R.drawable.ic_notification)
            .setContentTitle(status.title)
            .setContentText(point ?: "Wisp")
            .setContentIntent(openApp(context))
            .setColor(0xFFD4F58A.toInt())
            .setCategory(NotificationCompat.CATEGORY_SERVICE)
            .setForegroundServiceBehavior(NotificationCompat.FOREGROUND_SERVICE_IMMEDIATE)
            .setOngoing(true)
            .setOnlyAlertOnce(true)
            .addAction(0, "Отключить", disconnect)
            .build()
    }

    fun event(context: Context, title: String, body: String) {
        post(context, EVENTS, EVENT_ID, title, body)
    }

    fun announcement(context: Context, id: Int, title: String, body: String) {
        post(context, ANNOUNCEMENTS, id or 0x10000, title, body)
    }

    fun permitted(context: Context) = Build.VERSION.SDK_INT < 33 ||
        context.checkSelfPermission(Manifest.permission.POST_NOTIFICATIONS) == PackageManager.PERMISSION_GRANTED

    private fun post(context: Context, channel: String, id: Int, title: String, body: String) {
        if (!permitted(context)) return
        val notice = NotificationCompat.Builder(context, channel)
            .setSmallIcon(R.drawable.ic_notification)
            .setContentTitle(title)
            .setContentText(body)
            .setStyle(NotificationCompat.BigTextStyle().bigText(body))
            .setContentIntent(openApp(context))
            .setAutoCancel(true)
            .build()
        context.getSystemService(NotificationManager::class.java).notify(id, notice)
    }
}

internal object WispPush {
    const val TOPIC = "wisp-announcements"
    private const val OPT_IN = "push-announcements"

    fun configured(context: Context) = FirebaseApp.getApps(context).isNotEmpty()
    fun enabled(context: Context) = context.uiPreferences().getBoolean(OPT_IN, false)

    fun setEnabled(context: Context, enable: Boolean, done: (Boolean) -> Unit) {
        if (!configured(context)) {
            done(false)
            return
        }
        val messaging = FirebaseMessaging.getInstance()
        if (enable) messaging.isAutoInitEnabled = true
        val change = if (enable) messaging.subscribeToTopic(TOPIC) else messaging.unsubscribeFromTopic(TOPIC)
        change.addOnCompleteListener { result ->
            if (result.isSuccessful) {
                context.uiPreferences().edit().putBoolean(OPT_IN, enable).apply()
                if (!enable) {
                    messaging.isAutoInitEnabled = false
                    messaging.deleteToken()
                }
            } else if (enable) {
                messaging.isAutoInitEnabled = false
            }
            done(result.isSuccessful)
        }
    }
}

class WispMessagingService : FirebaseMessagingService() {
    override fun onNewToken(token: String) {
        if (WispPush.enabled(this)) FirebaseMessaging.getInstance().subscribeToTopic(WispPush.TOPIC)
    }

    override fun onMessageReceived(message: RemoteMessage) {
        if (!WispPush.enabled(this)) return
        val title = (message.notification?.title ?: message.data["title"] ?: "Wisp").take(100)
        val body = (message.notification?.body ?: message.data["body"]).orEmpty().take(1000)
        if (body.isBlank()) return
        WispNotifications.announcement(this, (message.messageId ?: body).hashCode(), title, body)
    }
}
