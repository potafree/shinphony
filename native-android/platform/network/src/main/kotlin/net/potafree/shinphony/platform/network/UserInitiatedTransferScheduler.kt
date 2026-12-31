package net.potafree.shinphony.platform.network

import android.app.job.JobInfo
import android.app.job.JobScheduler
import android.content.ComponentName
import android.content.Context
import android.os.Build

enum class ScheduleResult {
    SCHEDULED,
    FAILED,
    UNAVAILABLE,
}

/**
 * Schedules and cancels file transfers through Android's `JobScheduler`.
 *
 * Uses Android 14+ (API 34+) User-Initiated Data Transfer Jobs (`setUserInitiated(true)`)
 * when available and cleanly falls back to standard network-constrained jobs on API 30-33.
 */
class UserInitiatedTransferScheduler(
    private val context: Context,
    private val jobScheduler: JobScheduler? =
        context.applicationContext.getSystemService(JobScheduler::class.java),
    private val sdkIntProvider: () -> Int = { Build.VERSION.SDK_INT },
    private val componentName: ComponentName =
        ComponentName(context.applicationContext, UserInitiatedTransferJobService::class.java),
) {
    fun buildJobInfo(request: UserInitiatedTransferRequest): JobInfo {
        val networkType = if (request.requiresUnmeteredNetwork) {
            JobInfo.NETWORK_TYPE_UNMETERED
        } else {
            JobInfo.NETWORK_TYPE_ANY
        }
        val builder = JobInfo.Builder(request.jobId, componentName)
            .setRequiredNetworkType(networkType)
            .setEstimatedNetworkBytes(
                request.estimatedDownloadBytes,
                request.estimatedUploadBytes,
            )
            .setExtras(request.toPersistableBundle())

        if (sdkIntProvider() >= Build.VERSION_CODES.UPSIDE_DOWN_CAKE) {
            Api34JobInfoHelper.setUserInitiated(builder, true)
        }
        return builder.build()
    }

    fun schedule(request: UserInitiatedTransferRequest): ScheduleResult {
        val scheduler = jobScheduler ?: return ScheduleResult.UNAVAILABLE
        val jobInfo = buildJobInfo(request)
        return try {
            val result = scheduler.schedule(jobInfo)
            if (result == JobScheduler.RESULT_SUCCESS) {
                ScheduleResult.SCHEDULED
            } else {
                ScheduleResult.FAILED
            }
        } catch (_: SecurityException) {
            ScheduleResult.FAILED
        } catch (_: IllegalArgumentException) {
            ScheduleResult.FAILED
        } catch (_: IllegalStateException) {
            ScheduleResult.FAILED
        }
    }

    fun cancel(transferId: String) {
        val jobId = UserInitiatedTransferRequest.jobIdFor(transferId)
        jobScheduler?.cancel(jobId)
    }

    fun isScheduled(transferId: String): Boolean {
        val scheduler = jobScheduler ?: return false
        val jobId = UserInitiatedTransferRequest.jobIdFor(transferId)
        return scheduler.getPendingJob(jobId) != null
    }

    private object Api34JobInfoHelper {
        fun setUserInitiated(builder: JobInfo.Builder, userInitiated: Boolean) {
            builder.setUserInitiated(userInitiated)
        }
    }
}
