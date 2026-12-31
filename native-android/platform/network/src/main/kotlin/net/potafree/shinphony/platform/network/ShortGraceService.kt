package net.potafree.shinphony.platform.network

import android.app.ForegroundServiceStartNotAllowedException
import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.Service
import android.content.Context
import android.content.Intent
import android.content.pm.ServiceInfo
import android.os.Build
import android.os.IBinder
import kotlinx.coroutines.CoroutineDispatcher
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.Job
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.cancel
import kotlinx.coroutines.delay
import kotlinx.coroutines.launch
import net.potafree.shinphony.core.connect.BackgroundGraceCoordinator
import java.util.concurrent.atomic.AtomicBoolean

class ShortGraceService : Service() {
    private val serviceScope: CoroutineScope by lazy {
        CoroutineScope(SupervisorJob() + (dispatcherOverride ?: Dispatchers.Main.immediate))
    }
    private var capJob: Job? = null
    private val finished = AtomicBoolean(false)

    override fun onBind(intent: Intent?): IBinder? = null

    override fun onStartCommand(intent: Intent?, flags: Int, startId: Int): Int {
        finished.set(false)

        val title = intent?.getStringExtra(EXTRA_TITLE).orEmpty()
        val body = intent?.getStringExtra(EXTRA_BODY).orEmpty()
        val notification = buildGraceNotification(this, title, body)

        val startedForeground = try {
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.UPSIDE_DOWN_CAKE) {
                startForeground(NOTIFICATION_ID, notification, ServiceInfo.FOREGROUND_SERVICE_TYPE_SHORT_SERVICE)
            } else {
                startForeground(NOTIFICATION_ID, notification)
            }
            true
        } catch (_: SecurityException) {
            false
        } catch (ex: IllegalStateException) {
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S &&
                ex is ForegroundServiceStartNotAllowedException
            ) {
                false
            } else {
                false
            }
        }
        if (!startedForeground) {
            runCatching { stopSelf(startId) }
            return START_NOT_STICKY
        }

        val capMs = (intent?.getLongExtra(EXTRA_GRACE_CAP_MS, DEFAULT_GRACE_CAP_MS) ?: DEFAULT_GRACE_CAP_MS)
            .coerceIn(1L, MAX_GRACE_CAP_MS)

        capJob?.cancel()
        capJob = serviceScope.launch {
            delay(capMs)
            if (finished.compareAndSet(false, true)) {
                runCatching { stopSelf(startId) }
                onGraceExpired?.invoke()
            }
        }
        return START_NOT_STICKY
    }

    @Deprecated("Android 14 (API 34) shortService timeout callback")
    override fun onTimeout(startId: Int) {
        handleOsTimeout(startId)
    }

    override fun onTimeout(startId: Int, fgsType: Int) {
        handleOsTimeout(startId)
    }

    private fun handleOsTimeout(startId: Int) {
        capJob?.cancel()
        capJob = null
        runCatching { stopSelf(startId) }
        runCatching { stopSelf() }
        if (finished.compareAndSet(false, true)) {
            onOsTimeout?.invoke()
        }
    }

    override fun onDestroy() {
        capJob?.cancel()
        capJob = null
        serviceScope.cancel()
        super.onDestroy()
    }

    companion object {
        const val CHANNEL_ID: String = "shinphony_short_grace"
        private const val CHANNEL_NAME: String = "Shinphony SSH Grace"
        const val NOTIFICATION_ID: Int = 4102
        const val DEFAULT_GRACE_CAP_MS: Long = BackgroundGraceCoordinator.DEFAULT_GRACE_CAP_MS
        const val MAX_GRACE_CAP_MS: Long = 120_000L
        const val EXTRA_TITLE: String = "net.potafree.shinphony.extra.GRACE_TITLE"
        const val EXTRA_BODY: String = "net.potafree.shinphony.extra.GRACE_BODY"
        const val EXTRA_GRACE_CAP_MS: String = "net.potafree.shinphony.extra.GRACE_CAP_MS"

        @Volatile
        internal var dispatcherOverride: CoroutineDispatcher? = null

        @Volatile
        var onGraceExpired: (() -> Unit)? = null

        @Volatile
        var onOsTimeout: (() -> Unit)? = null

        fun bindCoordinator(coordinator: BackgroundGraceCoordinator) {
            onGraceExpired = { coordinator.onGraceTimeout() }
            onOsTimeout = { coordinator.onServiceTimeout() }
        }

        fun clearCallbacks() {
            onGraceExpired = null
            onOsTimeout = null
            dispatcherOverride = null
        }

        // Retained for compatibility with old callers; backgrounding now suspends immediately.
        @Suppress("UNUSED_PARAMETER")
        fun startFromOnStop(
            context: Context,
            title: String,
            body: String,
            graceCapMs: Long = DEFAULT_GRACE_CAP_MS,
        ): Boolean = false

        fun buildGraceNotification(context: Context, title: String, body: String): Notification {
            val manager = context.getSystemService(NotificationManager::class.java)
            if (manager != null && manager.getNotificationChannel(CHANNEL_ID) == null) {
                val channel = NotificationChannel(
                    CHANNEL_ID,
                    CHANNEL_NAME,
                    NotificationManager.IMPORTANCE_LOW,
                ).apply {
                    setShowBadge(false)
                    enableLights(false)
                    enableVibration(false)
                }
                manager.createNotificationChannel(channel)
            }
            val iconRes = context.applicationInfo?.icon?.takeIf { it != 0 } ?: android.R.drawable.ic_dialog_info
            return Notification.Builder(context, CHANNEL_ID)
                .setSmallIcon(iconRes)
                .setContentTitle(title)
                .setContentText(body)
                .setOngoing(true)
                .setOnlyAlertOnce(true)
                .build()
        }

        fun stop(context: Context) {
            runCatching {
                context.stopService(Intent(context, ShortGraceService::class.java))
            }
        }
    }
}
