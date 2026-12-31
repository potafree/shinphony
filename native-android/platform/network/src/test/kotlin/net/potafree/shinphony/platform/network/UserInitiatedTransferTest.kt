package net.potafree.shinphony.platform.network

import android.app.Notification
import android.app.NotificationManager
import android.app.job.JobService
import android.app.job.JobInfo
import android.app.job.JobParameters
import android.app.job.JobScheduler
import android.content.ComponentName
import android.content.Context
import android.content.pm.PackageManager
import android.os.PersistableBundle
import androidx.test.core.app.ApplicationProvider
import kotlinx.coroutines.CompletableDeferred
import kotlinx.coroutines.ExperimentalCoroutinesApi
import kotlinx.coroutines.test.StandardTestDispatcher
import kotlinx.coroutines.test.TestScope
import kotlinx.coroutines.test.advanceUntilIdle
import org.junit.After
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNotEquals
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Assert.fail
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.Robolectric
import org.robolectric.RobolectricTestRunner
import org.robolectric.Shadows.shadowOf
import org.robolectric.annotation.Config
import org.robolectric.annotation.Implementation
import org.robolectric.annotation.Implements
import org.robolectric.shadows.ShadowJobService
import org.robolectric.util.ReflectionHelpers

@RunWith(RobolectricTestRunner::class)
@Config(sdk = [35])
@OptIn(ExperimentalCoroutinesApi::class)
class UserInitiatedTransferTest {

    @After
    fun tearDown() {
        UserInitiatedTransferJobService.clearHooks()
    }

    private fun sampleUploadRequest(
        transferId: String = "tx-upload-1",
        totalBytes: Long = 2_048_000L,
        requiresUnmetered: Boolean = true,
    ) = UserInitiatedTransferRequest(
        transferId = transferId,
        serverId = "srv-alpha",
        localUri = "content://com.example.docs/report.pdf",
        remotePath = "/home/dev/report.pdf",
        totalBytes = totalBytes,
        isUpload = true,
        displayName = "report.pdf",
        requiresUnmeteredNetwork = requiresUnmetered,
    )

    private fun sampleDownloadRequest(
        transferId: String = "tx-download-1",
        totalBytes: Long = 512L,
        requiresUnmetered: Boolean = false,
    ) = UserInitiatedTransferRequest(
        transferId = transferId,
        serverId = "srv-beta",
        localUri = "content://com.example.docs/archive.tar.gz",
        remotePath = "/var/tmp/archive.tar.gz",
        totalBytes = totalBytes,
        isUpload = false,
        displayName = "archive.tar.gz",
        requiresUnmeteredNetwork = requiresUnmetered,
    )

    private fun createJobParameters(jobId: Int, extras: PersistableBundle): JobParameters {
        val params = ReflectionHelpers.newInstance(JobParameters::class.java)
        ReflectionHelpers.setField(params, "jobId", jobId)
        ReflectionHelpers.setField(params, "extras", extras)
        return params
    }

    @Test
    fun persistableBundleRoundTripPreservesAllFields() {
        val original = sampleUploadRequest()
        val bundle = original.toPersistableBundle()
        val decoded = UserInitiatedTransferRequest.fromPersistableBundle(bundle)

        assertEquals(original, decoded)

        val download = sampleDownloadRequest(totalBytes = 0L, requiresUnmetered = false)
        assertEquals(download, UserInitiatedTransferRequest.fromPersistableBundle(download.toPersistableBundle()))
    }

    @Test
    fun fromPersistableBundleRejectsNullEmptyMissingAndInvalidBundles() {
        assertNull(UserInitiatedTransferRequest.fromPersistableBundle(null))
        assertNull(UserInitiatedTransferRequest.fromPersistableBundle(PersistableBundle()))

        val missingServer = sampleUploadRequest().toPersistableBundle().apply {
            remove("server_id")
        }
        assertNull(UserInitiatedTransferRequest.fromPersistableBundle(missingServer))

        val negativeBytes = sampleUploadRequest().toPersistableBundle().apply {
            putLong("total_bytes", -1L)
        }
        assertNull(UserInitiatedTransferRequest.fromPersistableBundle(negativeBytes))

        val blankId = sampleUploadRequest().toPersistableBundle().apply {
            putString("transfer_id", "   ")
        }
        assertNull(UserInitiatedTransferRequest.fromPersistableBundle(blankId))

        val missingDirection = sampleUploadRequest().toPersistableBundle().apply {
            remove("is_upload")
        }
        assertNull(UserInitiatedTransferRequest.fromPersistableBundle(missingDirection))
    }

    @Test
    fun requestValidationRejectsBlankFieldsAndNegativeBytes() {
        assertThrowsIllegalArgument {
            sampleUploadRequest(transferId = " ")
        }
        assertThrowsIllegalArgument {
            sampleUploadRequest(totalBytes = -10L)
        }
        assertThrowsIllegalArgument {
            UserInitiatedTransferRequest(
                transferId = "id",
                serverId = "",
                localUri = "content://a/b",
                remotePath = "/a",
                totalBytes = 10L,
                isUpload = true,
                displayName = "a",
                requiresUnmeteredNetwork = false,
            )
        }
        assertThrowsIllegalArgument {
            UserInitiatedTransferRequest(
                transferId = "id",
                serverId = "srv",
                localUri = "",
                remotePath = "/a",
                totalBytes = 10L,
                isUpload = true,
                displayName = "a",
                requiresUnmeteredNetwork = false,
            )
        }
        assertThrowsIllegalArgument {
            UserInitiatedTransferRequest(
                transferId = "id",
                serverId = "srv",
                localUri = "content://a/b",
                remotePath = " ",
                totalBytes = 10L,
                isUpload = true,
                displayName = "a",
                requiresUnmeteredNetwork = false,
            )
        }
        assertThrowsIllegalArgument {
            UserInitiatedTransferRequest(
                transferId = "id",
                serverId = "srv",
                localUri = "content://a/b",
                remotePath = "/a",
                totalBytes = 10L,
                isUpload = true,
                displayName = "",
                requiresUnmeteredNetwork = false,
            )
        }
    }

    @Test
    fun jobIdForIsDeterministicPositiveAndInDedicatedNamespace() {
        val idA1 = UserInitiatedTransferRequest.jobIdFor("tx-alpha")
        val idA2 = UserInitiatedTransferRequest.jobIdFor("tx-alpha")
        val idB = UserInitiatedTransferRequest.jobIdFor("tx-beta")

        assertEquals(idA1, idA2)
        assertTrue("jobId must be positive: $idA1", idA1 > 0)
        assertEquals(0x53480000, idA1 and 0xFFFF0000.toInt())
        assertEquals(0x53480000, idB and 0xFFFF0000.toInt())
        assertNotEquals(ShortGraceService.NOTIFICATION_ID, idA1)
        assertNotEquals(idA1, idB)
    }

    @Test
    fun schedulerApi34BuildsUserInitiatedUploadJobWithUnmeteredNetworkAndMinBytes() {
        val context = ApplicationProvider.getApplicationContext<Context>()
        val jobScheduler = context.getSystemService(JobScheduler::class.java)
        val scheduler = UserInitiatedTransferScheduler(
            context = context,
            jobScheduler = jobScheduler,
            sdkIntProvider = { 34 },
        )

        val smallUpload = sampleUploadRequest(transferId = "tx-small-up", totalBytes = 12L, requiresUnmetered = true)
        assertEquals(ScheduleResult.SCHEDULED, scheduler.schedule(smallUpload))
        assertTrue(scheduler.isScheduled(smallUpload.transferId))

        val scheduledJob = jobScheduler.getPendingJob(smallUpload.jobId)
        assertNotNull(scheduledJob)
        scheduledJob!!
        assertTrue(scheduledJob.isUserInitiated)
        assertEquals(JobInfo.NETWORK_TYPE_UNMETERED, scheduledJob.networkType)
        assertEquals(1024L, scheduledJob.estimatedNetworkUploadBytes)
        assertEquals(0L, scheduledJob.estimatedNetworkDownloadBytes)
        assertEquals(
            ComponentName(context, UserInitiatedTransferJobService::class.java),
            scheduledJob.service,
        )
        assertEquals(smallUpload, UserInitiatedTransferRequest.fromPersistableBundle(scheduledJob.extras))

        val largeUpload = sampleUploadRequest(transferId = "tx-large-up", totalBytes = 5_000_000L, requiresUnmetered = true)
        assertEquals(ScheduleResult.SCHEDULED, scheduler.schedule(largeUpload))
        val largeJob = jobScheduler.getPendingJob(largeUpload.jobId)!!
        assertEquals(5_000_000L, largeJob.estimatedNetworkUploadBytes)
        assertEquals(0L, largeJob.estimatedNetworkDownloadBytes)
    }

    @Test
    fun schedulerApi34BuildsUserInitiatedDownloadJobWithAnyNetworkAndMinBytes() {
        val context = ApplicationProvider.getApplicationContext<Context>()
        val jobScheduler = context.getSystemService(JobScheduler::class.java)
        val scheduler = UserInitiatedTransferScheduler(
            context = context,
            jobScheduler = jobScheduler,
            sdkIntProvider = { 35 },
        )

        val download = sampleDownloadRequest(transferId = "tx-small-dl", totalBytes = 0L, requiresUnmetered = false)
        assertEquals(ScheduleResult.SCHEDULED, scheduler.schedule(download))

        val scheduledJob = jobScheduler.getPendingJob(download.jobId)!!
        assertTrue(scheduledJob.isUserInitiated)
        assertEquals(JobInfo.NETWORK_TYPE_ANY, scheduledJob.networkType)
        assertEquals(1024L, scheduledJob.estimatedNetworkDownloadBytes)
        assertEquals(0L, scheduledJob.estimatedNetworkUploadBytes)
        assertEquals(download, UserInitiatedTransferRequest.fromPersistableBundle(scheduledJob.extras))
    }

    @Test
    fun schedulerCancelRemovesScheduledJob() {
        val context = ApplicationProvider.getApplicationContext<Context>()
        val scheduler = UserInitiatedTransferScheduler(
            context = context,
            sdkIntProvider = { 34 },
        )
        val request = sampleUploadRequest(transferId = "tx-cancel-me")
        assertEquals(ScheduleResult.SCHEDULED, scheduler.schedule(request))
        assertTrue(scheduler.isScheduled(request.transferId))

        scheduler.cancel(request.transferId)
        assertFalse(scheduler.isScheduled(request.transferId))
    }

    @Test
    fun schedulerApi30FallbackBuildsValidJobWithoutUserInitiated() {
        val context = ApplicationProvider.getApplicationContext<Context>()
        val jobScheduler = context.getSystemService(JobScheduler::class.java)
        val scheduler = UserInitiatedTransferScheduler(
            context = context,
            jobScheduler = jobScheduler,
            sdkIntProvider = { 30 },
        )
        val request = sampleUploadRequest(
            transferId = "tx-api30",
            totalBytes = 256L,
            requiresUnmetered = false,
        )
        assertEquals(ScheduleResult.SCHEDULED, scheduler.schedule(request))

        val scheduledJob = jobScheduler.getPendingJob(request.jobId)!!
        assertFalse(scheduledJob.isUserInitiated)
        assertEquals(JobInfo.NETWORK_TYPE_ANY, scheduledJob.networkType)
        assertEquals(1024L, scheduledJob.estimatedNetworkUploadBytes)
        assertEquals(0L, scheduledJob.estimatedNetworkDownloadBytes)
        assertEquals(request, UserInitiatedTransferRequest.fromPersistableBundle(scheduledJob.extras))
    }

    @Test
    fun jobServiceOnStartJobExecutesRunnerReportsProgressAndCallsJobFinishedFalse() {
        val dispatcher = StandardTestDispatcher()
        val testScope = TestScope(dispatcher)
        UserInitiatedTransferJobService.dispatcherOverride = dispatcher
        UserInitiatedTransferJobService.notificationCopy = TransferNotificationCopy(
            channelName = "Transfers",
            uploadingTitle = "Uploading file",
            downloadingTitle = "Downloading file",
            completedTitle = "Done",
            failedTitle = "Failed",
        )

        val request = sampleUploadRequest(transferId = "tx-run-1", totalBytes = 1000L)
        var capturedRequest: UserInitiatedTransferRequest? = null
        val states = mutableListOf<TransferJobState>()
        UserInitiatedTransferJobService.onStateChanged = { states.add(it) }
        UserInitiatedTransferJobService.runner = object : TransferJobRunner {
            override suspend fun run(
                request: UserInitiatedTransferRequest,
                onProgress: (Long, Long) -> Unit,
            ) {
                capturedRequest = request
                onProgress(250L, 1000L)
                onProgress(252L, 1000L) // Same integer percent (25%)
                onProgress(1000L, 1000L)
            }
        }

        val context = ApplicationProvider.getApplicationContext<Context>()
        val notificationManager = context.getSystemService(NotificationManager::class.java)
        val controller = Robolectric.buildService(UserInitiatedTransferJobService::class.java).create()
        val service = controller.get()
        val params = createJobParameters(request.jobId, request.toPersistableBundle())

        val started = service.onStartJob(params)
        assertTrue(started)

        val channel = notificationManager.getNotificationChannel(UserInitiatedTransferJobService.CHANNEL_ID)
        assertNotNull(channel)
        assertEquals(NotificationManager.IMPORTANCE_LOW, channel.importance)

        testScope.advanceUntilIdle()

        assertEquals(request, capturedRequest)
        assertTrue(states.any { it is TransferJobState.Running && it.completedBytes == 250L })
        assertTrue(states.any { it is TransferJobState.Completed && it.transferId == request.transferId })
        assertTrue(shadowOf(service).isJobFinished)
        assertFalse(shadowOf(service).isRescheduleNeeded)
        assertEquals(0, service.activeTransferCount())

        controller.destroy()
    }

    @Test
    @Config(shadows = [ThrowingNotificationShadow::class])
    fun notificationAttachmentFailureFinishesWithoutLaunchingRunner() {
        val request = sampleUploadRequest()
        var ran = false
        val states = mutableListOf<TransferJobState>()
        UserInitiatedTransferJobService.onStateChanged = { states.add(it) }
        UserInitiatedTransferJobService.runner = object : TransferJobRunner {
            override suspend fun run(request: UserInitiatedTransferRequest, onProgress: (Long, Long) -> Unit) {
                ran = true
            }
        }
        val controller = Robolectric.buildService(UserInitiatedTransferJobService::class.java).create()
        val service = controller.get()
        assertFalse(service.onStartJob(createJobParameters(request.jobId, request.toPersistableBundle())))
        assertFalse(ran)
        assertEquals(0, service.activeTransferCount())
        assertTrue(states.single() is TransferJobState.Failed)
        assertTrue(shadowOf(service).isJobFinished)
        controller.destroy()
    }

    @Implements(JobService::class)
    class ThrowingNotificationShadow : ShadowJobService() {
        @Implementation
        override fun setNotification(params: JobParameters, id: Int, notification: Notification, policy: Int) {
            throw SecurityException("test notification failure")
        }
    }

    @Test
    fun jobServiceOnStartJobWithInvalidExtrasOrMissingRunnerFinishesImmediately() {
        val request = sampleUploadRequest(transferId = "tx-no-runner")
        val controller1 = Robolectric.buildService(UserInitiatedTransferJobService::class.java).create()
        val service1 = controller1.get()
        val invalidParams = createJobParameters(request.jobId, PersistableBundle())

        assertFalse(service1.onStartJob(invalidParams))
        assertTrue(shadowOf(service1).isJobFinished)
        assertFalse(shadowOf(service1).isRescheduleNeeded)
        controller1.destroy()

        UserInitiatedTransferJobService.runner = null
        val controller2 = Robolectric.buildService(UserInitiatedTransferJobService::class.java).create()
        val service2 = controller2.get()
        val validParams = createJobParameters(request.jobId, request.toPersistableBundle())

        assertFalse(service2.onStartJob(validParams))
        assertTrue(shadowOf(service2).isJobFinished)
        assertFalse(shadowOf(service2).isRescheduleNeeded)
        controller2.destroy()
    }

    @Test
    fun jobServiceOnStopJobCancelsActiveCoroutineAndReturnsFalse() {
        val dispatcher = StandardTestDispatcher()
        val testScope = TestScope(dispatcher)
        UserInitiatedTransferJobService.dispatcherOverride = dispatcher

        val startedDeferred = CompletableDeferred<Unit>()
        val gate = CompletableDeferred<Unit>()
        var cancelled = false
        val states = mutableListOf<TransferJobState>()
        UserInitiatedTransferJobService.onStateChanged = { states.add(it) }
        UserInitiatedTransferJobService.runner = object : TransferJobRunner {
            override suspend fun run(
                request: UserInitiatedTransferRequest,
                onProgress: (Long, Long) -> Unit,
            ) {
                startedDeferred.complete(Unit)
                try {
                    gate.await()
                } catch (ex: kotlinx.coroutines.CancellationException) {
                    cancelled = true
                    throw ex
                }
            }
        }

        val request = sampleUploadRequest(transferId = "tx-stop-1")
        val controller = Robolectric.buildService(UserInitiatedTransferJobService::class.java).create()
        val service = controller.get()
        val params = createJobParameters(request.jobId, request.toPersistableBundle())

        assertTrue(service.onStartJob(params))
        testScope.advanceUntilIdle()
        assertTrue(startedDeferred.isCompleted)
        assertEquals(1, service.activeTransferCount())

        val shouldReschedule = service.onStopJob(params)
        assertFalse(shouldReschedule)
        assertEquals(0, service.activeTransferCount())

        testScope.advanceUntilIdle()
        assertTrue(cancelled)
        assertTrue(states.any { it is TransferJobState.Cancelled && it.transferId == request.transferId })

        controller.destroy()
    }

    @Test
    fun manifestDeclaresRunUserInitiatedJobsAndJobServiceWithoutDataSyncOrBatteryExemption() {
        val context = ApplicationProvider.getApplicationContext<Context>()
        val pm = context.packageManager
        val pkgInfo = pm.getPackageInfo(
            context.packageName,
            PackageManager.GET_PERMISSIONS or PackageManager.GET_SERVICES,
        )
        val requestedPermissions = pkgInfo.requestedPermissions?.toSet().orEmpty()
        assertTrue(
            "RUN_USER_INITIATED_JOBS must be declared",
            requestedPermissions.contains("android.permission.RUN_USER_INITIATED_JOBS"),
        )
        assertFalse(
            "FOREGROUND_SERVICE_DATA_SYNC must never be declared",
            requestedPermissions.contains("android.permission.FOREGROUND_SERVICE_DATA_SYNC"),
        )
        assertFalse(
            "REQUEST_IGNORE_BATTERY_OPTIMIZATIONS must never be declared",
            requestedPermissions.contains("android.permission.REQUEST_IGNORE_BATTERY_OPTIMIZATIONS"),
        )

        val serviceInfo = pm.getServiceInfo(
            ComponentName(context, UserInitiatedTransferJobService::class.java),
            0,
        )
        assertFalse(serviceInfo.exported)
        assertEquals("android.permission.BIND_JOB_SERVICE", serviceInfo.permission)
    }

    @Test
    fun runtimeLocaleChangeRefreshesUidtNotificationChannelAndActiveJobCopyViaProvider() {
        val context = ApplicationProvider.getApplicationContext<Context>()
        val nm = context.getSystemService(NotificationManager::class.java)!!
        val dispatcher = StandardTestDispatcher()
        val testScope = TestScope(dispatcher)
        UserInitiatedTransferJobService.dispatcherOverride = dispatcher

        var currentLocaleCopy = TransferNotificationCopy(
            channelName = "Files",
            uploadingTitle = "Uploading",
            downloadingTitle = "Downloading",
            completedTitle = "Upload complete",
            failedTitle = "Transfer failed",
        )
        UserInitiatedTransferJobService.notificationCopyProvider = { currentLocaleCopy }
        UserInitiatedTransferJobService.runner = object : TransferJobRunner {
            override suspend fun run(
                request: UserInitiatedTransferRequest,
                onProgress: (Long, Long) -> Unit,
            ) {
                onProgress(request.totalBytes / 2, request.totalBytes)
                onProgress(request.totalBytes, request.totalBytes)
            }
        }

        // First transfer in English creates channel with "Files".
        val req1 = sampleUploadRequest(transferId = "tx-locale-en")
        val ctrl1 = Robolectric.buildService(UserInitiatedTransferJobService::class.java).create()
        val svc1 = ctrl1.get()
        assertTrue(svc1.onStartJob(createJobParameters(req1.jobId, req1.toPersistableBundle())))
        testScope.advanceUntilIdle()
        assertEquals("Files", nm.getNotificationChannel(UserInitiatedTransferJobService.CHANNEL_ID)?.name?.toString())
        ctrl1.destroy()

        // Switch runtime locale to Japanese -> channel name AND notification title must refresh!
        currentLocaleCopy = TransferNotificationCopy(
            channelName = "ファイル",
            uploadingTitle = "アップロード中",
            downloadingTitle = "ダウンロード中",
            completedTitle = "転送完了",
            failedTitle = "転送に失敗しました",
        )
        val req2 = sampleUploadRequest(transferId = "tx-locale-ja")
        val ctrl2 = Robolectric.buildService(UserInitiatedTransferJobService::class.java).create()
        val svc2 = ctrl2.get()
        assertTrue(svc2.onStartJob(createJobParameters(req2.jobId, req2.toPersistableBundle())))
        testScope.advanceUntilIdle()

        assertEquals(
            "Channel name must refresh on runtime locale switch",
            "ファイル",
            nm.getNotificationChannel(UserInitiatedTransferJobService.CHANNEL_ID)?.name?.toString(),
        )
        val posted = shadowOf(nm).getNotification(req2.jobId)
        assertNotNull(posted)
        assertEquals("転送完了", posted.extras.getCharSequence(android.app.Notification.EXTRA_TITLE)?.toString())
        ctrl2.destroy()
    }

    private fun assertThrowsIllegalArgument(block: () -> Unit) {
        try {
            block()
            fail("Expected IllegalArgumentException")
        } catch (_: IllegalArgumentException) {
            // Expected
        }
    }
}
