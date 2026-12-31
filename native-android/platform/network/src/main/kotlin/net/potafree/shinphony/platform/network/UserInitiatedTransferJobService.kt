package net.potafree.shinphony.platform.network

import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.job.JobParameters
import android.app.job.JobService
import android.content.Context
import android.os.Build
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.CoroutineDispatcher
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.CoroutineStart
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.Job
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.cancel
import kotlinx.coroutines.launch
import java.util.concurrent.ConcurrentHashMap
import java.util.concurrent.atomic.AtomicBoolean
import java.util.concurrent.atomic.AtomicInteger
import java.util.concurrent.atomic.AtomicLong
import java.util.concurrent.atomic.AtomicReference

interface TransferJobRunner {
    suspend fun run(
        request: UserInitiatedTransferRequest,
        onProgress: (completedBytes: Long, totalBytes: Long) -> Unit,
    )
}

sealed class TransferJobState {
    data class Running(
        val transferId: String,
        val completedBytes: Long,
        val totalBytes: Long,
    ) : TransferJobState()

    data class Completed(
        val transferId: String,
        val totalBytes: Long,
    ) : TransferJobState()

    data class Failed(
        val transferId: String,
        val error: Throwable,
    ) : TransferJobState()

    data class Cancelled(
        val transferId: String,
    ) : TransferJobState()
}

/**
 * Executes User-Initiated Data Transfer Jobs scheduled by [UserInitiatedTransferScheduler].
 *
 * Uses event-driven progress updates from [TransferJobRunner] with zero timers or polling.
 */
class UserInitiatedTransferJobService : JobService() {
    private data class ActiveTransfer(
        val transferId: String,
        val job: Job,
        val stoppedByOs: AtomicBoolean,
    )

    private val activeJobs = ConcurrentHashMap<Int, ActiveTransfer>()

    private val serviceScope: CoroutineScope by lazy {
        CoroutineScope(SupervisorJob() + (dispatcherOverride ?: Dispatchers.IO))
    }

    override fun onStartJob(params: JobParameters): Boolean {
        val request = UserInitiatedTransferRequest.fromPersistableBundle(params.extras)
        val activeRunner = runnerRef.get()
        if (request == null || activeRunner == null) {
            jobFinished(params, false)
            return false
        }

        activeJobs.remove(params.jobId)?.let { previous ->
            previous.stoppedByOs.set(true)
            previous.job.cancel()
        }

        val copy = currentNotificationCopy()
        val notificationManager = getSystemService(NotificationManager::class.java)
        ensureChannel(notificationManager, copy.channelName)

        val notificationId = request.jobId
        val initialNotification = buildProgressNotification(
            context = this,
            request = request,
            copy = copy,
            completedBytes = 0L,
            totalBytes = request.totalBytes,
        )
        try {
            attachInitialNotification(params, notificationId, initialNotification, notificationManager)
        } catch (error: RuntimeException) {
            try {
                emitState(TransferJobState.Failed(request.transferId, error))
            } finally {
                jobFinished(params, false)
            }
            return false
        }

        val stoppedByOs = AtomicBoolean(false)
        val lastNotifiedPercent = AtomicInteger(-1)
        val lastNotifiedBytes = AtomicLong(0L)
        lateinit var transfer: ActiveTransfer

        val job = serviceScope.launch(start = CoroutineStart.LAZY) {
            emitState(TransferJobState.Running(request.transferId, 0L, request.totalBytes))
            try {
                activeRunner.run(request) { rawCompleted, rawTotal ->
                    val completed = rawCompleted.coerceAtLeast(0L)
                    val total = rawTotal.coerceAtLeast(0L)
                    emitState(TransferJobState.Running(request.transferId, completed, total))

                    if (shouldUpdateProgressNotification(completed, total, lastNotifiedPercent, lastNotifiedBytes)) {
                        val updated = buildProgressNotification(
                            context = this@UserInitiatedTransferJobService,
                            request = request,
                            copy = currentNotificationCopy(),
                            completedBytes = completed,
                            totalBytes = total,
                        )
                        postNotificationSafely(notificationManager, notificationId, updated)
                    }
                }

                val completedNotification = buildTerminalNotification(
                    context = this@UserInitiatedTransferJobService,
                    request = request,
                    title = currentNotificationCopy().completedTitle,
                )
                postNotificationSafely(notificationManager, notificationId, completedNotification)
                emitState(TransferJobState.Completed(request.transferId, request.totalBytes))
            } catch (ex: CancellationException) {
                emitState(TransferJobState.Cancelled(request.transferId))
                throw ex
            } catch (ex: Throwable) {
                val failedNotification = buildTerminalNotification(
                    context = this@UserInitiatedTransferJobService,
                    request = request,
                    title = currentNotificationCopy().failedTitle,
                )
                postNotificationSafely(notificationManager, notificationId, failedNotification)
                emitState(TransferJobState.Failed(request.transferId, ex))
            } finally {
                activeJobs.remove(params.jobId, transfer)
                if (!stoppedByOs.get()) {
                    jobFinished(params, false)
                }
            }
        }

        transfer = ActiveTransfer(request.transferId, job, stoppedByOs)
        activeJobs[params.jobId] = transfer
        job.start()
        return true
    }

    override fun onStopJob(params: JobParameters): Boolean {
        val active = activeJobs.remove(params.jobId)
        if (active != null) {
            active.stoppedByOs.set(true)
            active.job.cancel()
        }
        return false
    }

    override fun onDestroy() {
        activeJobs.values.forEach { active ->
            active.stoppedByOs.set(true)
            active.job.cancel()
        }
        activeJobs.clear()
        serviceScope.cancel()
        super.onDestroy()
    }

    internal fun activeTransferCount(): Int = activeJobs.size

    private fun attachInitialNotification(
        params: JobParameters,
        notificationId: Int,
        notification: Notification,
        notificationManager: NotificationManager?,
    ) {
        if (sdkIntProvider() >= Build.VERSION_CODES.UPSIDE_DOWN_CAKE) {
            Api34JobServiceHelper.setNotification(this, params, notificationId, notification)
            return
        }
        postNotificationSafely(notificationManager, notificationId, notification)
    }

    private fun shouldUpdateProgressNotification(
        completed: Long,
        total: Long,
        lastPercent: AtomicInteger,
        lastBytes: AtomicLong,
    ): Boolean {
        if (total > 0L) {
            val percent = ((completed * 100L) / total).toInt().coerceIn(0, 100)
            val previous = lastPercent.get()
            if (percent == previous) return false
            return lastPercent.compareAndSet(previous, percent)
        }
        val previousBytes = lastBytes.get()
        if (completed > 0L && completed - previousBytes < PROGRESS_UPDATE_MIN_BYTES) {
            return false
        }
        return lastBytes.compareAndSet(previousBytes, completed)
    }

    private fun postNotificationSafely(
        notificationManager: NotificationManager?,
        notificationId: Int,
        notification: Notification,
    ) {
        if (notificationManager == null) return
        try {
            notificationManager.notify(notificationId, notification)
        } catch (_: SecurityException) {
            // POST_NOTIFICATIONS may be revoked at runtime.
        }
    }

    private fun currentNotificationCopy(): TransferNotificationCopy =
        notificationCopyProvider?.invoke(this) ?: copyRef.get()

    private fun emitState(state: TransferJobState) {
        onStateChangedRef.get()?.invoke(state)
    }

    private object Api34JobServiceHelper {
        fun setNotification(
            service: JobService,
            params: JobParameters,
            notificationId: Int,
            notification: Notification,
        ) {
            service.setNotification(
                params,
                notificationId,
                notification,
                JobService.JOB_END_NOTIFICATION_POLICY_DETACH,
            )
        }
    }

    companion object {
        const val CHANNEL_ID: String = "shinphony_transfers"
        const val MONOCHROME_ACCENT: Int = 0xFF1F1F1F.toInt()
        internal const val PROGRESS_UPDATE_MIN_BYTES: Long = 64L * 1024L

        private val runnerRef = AtomicReference<TransferJobRunner?>(null)
        private val copyRef = AtomicReference(TransferNotificationCopy())
        private val onStateChangedRef = AtomicReference<((TransferJobState) -> Unit)?>(null)

        @Volatile
        internal var dispatcherOverride: CoroutineDispatcher? = null

        @Volatile
        internal var sdkIntProvider: () -> Int = { Build.VERSION.SDK_INT }

        var runner: TransferJobRunner?
            get() = runnerRef.get()
            set(value) {
                runnerRef.set(value)
            }

        @Volatile
        var notificationCopyProvider: ((Context) -> TransferNotificationCopy)? = null

        var notificationCopy: TransferNotificationCopy
            get() = copyRef.get()
            set(value) {
                copyRef.set(value)
            }

        var onStateChanged: ((TransferJobState) -> Unit)?
            get() = onStateChangedRef.get()
            set(value) {
                onStateChangedRef.set(value)
            }

        fun clearHooks() {
            runnerRef.set(null)
            copyRef.set(TransferNotificationCopy())
            notificationCopyProvider = null
            onStateChangedRef.set(null)
            dispatcherOverride = null
            sdkIntProvider = { Build.VERSION.SDK_INT }
        }

        internal fun ensureChannel(manager: NotificationManager?, channelName: String) {
            if (manager == null) return
            val channel = NotificationChannel(
                CHANNEL_ID,
                channelName,
                NotificationManager.IMPORTANCE_LOW,
            ).apply {
                setShowBadge(false)
                enableLights(false)
                enableVibration(false)
            }
            manager.createNotificationChannel(channel)
        }

        internal fun buildProgressNotification(
            context: Context,
            request: UserInitiatedTransferRequest,
            copy: TransferNotificationCopy,
            completedBytes: Long,
            totalBytes: Long,
        ): Notification {
            val iconRes = if (request.isUpload) {
                android.R.drawable.stat_sys_upload
            } else {
                android.R.drawable.stat_sys_download
            }
            val indeterminate = totalBytes <= 0L
            val max = 100
            val progress = if (indeterminate) {
                0
            } else {
                ((completedBytes.coerceAtLeast(0L) * 100L) / totalBytes).toInt().coerceIn(0, 100)
            }
            return Notification.Builder(context, CHANNEL_ID)
                .setSmallIcon(iconRes)
                .setColor(MONOCHROME_ACCENT)
                .setContentTitle(if (request.isUpload) copy.uploadingTitle else copy.downloadingTitle)
                .setContentText(request.displayName)
                .setCategory(Notification.CATEGORY_PROGRESS)
                .setOngoing(true)
                .setOnlyAlertOnce(true)
                .setProgress(max, progress, indeterminate)
                .build()
        }

        internal fun buildTerminalNotification(
            context: Context,
            request: UserInitiatedTransferRequest,
            title: String,
        ): Notification {
            val iconRes = if (request.isUpload) {
                android.R.drawable.stat_sys_upload_done
            } else {
                android.R.drawable.stat_sys_download_done
            }
            return Notification.Builder(context, CHANNEL_ID)
                .setSmallIcon(iconRes)
                .setColor(MONOCHROME_ACCENT)
                .setContentTitle(title)
                .setContentText(request.displayName)
                .setOngoing(false)
                .setOnlyAlertOnce(true)
                .setProgress(0, 0, false)
                .build()
        }
    }
}
