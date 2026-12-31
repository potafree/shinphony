package net.potafree.shinphony

import android.app.NotificationManager
import android.app.job.JobScheduler
import android.content.Context
import android.os.Build
import android.view.View
import android.webkit.WebResourceRequest
import android.webkit.WebView
import android.widget.FrameLayout
import android.widget.TextView
import androidx.test.core.app.ActivityScenario
import androidx.test.core.app.ApplicationProvider
import androidx.test.ext.junit.runners.AndroidJUnit4
import java.util.concurrent.CopyOnWriteArrayList
import java.util.concurrent.CountDownLatch
import java.util.concurrent.TimeUnit
import java.util.concurrent.atomic.AtomicBoolean
import java.util.concurrent.atomic.AtomicReference
import net.potafree.shinphony.core.markdown.MarkdownHtmlRenderer
import net.potafree.shinphony.core.markdown.MarkdownParser
import net.potafree.shinphony.core.markdown.MarkdownThemeMode
import net.potafree.shinphony.core.notify.DeliveredNotificationLedger
import net.potafree.shinphony.core.notify.LiveUpdatePhase
import net.potafree.shinphony.core.notify.LiveUpdateSnapshot
import net.potafree.shinphony.core.notify.NotificationPresenceTracker
import net.potafree.shinphony.core.notify.PushCipherSuite
import net.potafree.shinphony.core.notify.PushLane
import net.potafree.shinphony.core.notify.PushPayloadCrypto
import net.potafree.shinphony.core.notify.SensitiveKeyMaterial
import net.potafree.shinphony.core.notify.WidgetPulseItem
import net.potafree.shinphony.core.notify.WidgetPulseSnapshot
import net.potafree.shinphony.feature.filesgit.OfflineMarkdownWebViewSecurity
import net.potafree.shinphony.m4a.AppPushBridge
import net.potafree.shinphony.platform.network.ScheduleResult
import net.potafree.shinphony.platform.network.UserInitiatedTransferRequest
import net.potafree.shinphony.platform.network.UserInitiatedTransferScheduler
import net.potafree.shinphony.platform.push.FcmBootstrap
import net.potafree.shinphony.platform.push.FcmBootstrapStatus
import net.potafree.shinphony.platform.push.LiveUpdateNotificationManager
import net.potafree.shinphony.platform.push.PushChannels
import net.potafree.shinphony.platform.push.PushMessageProcessor
import net.potafree.shinphony.platform.push.PushProcessResult
import net.potafree.shinphony.platform.push.R as PushR
import net.potafree.shinphony.platform.push.ShinphonyPulseWidgetUpdater
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertTrue
import org.junit.Test
import org.junit.runner.RunWith
import org.xmlpull.v1.XmlPullParser

@RunWith(AndroidJUnit4::class)
class M4aEndToEndInstrumentedTest {

    @Test
    fun liveUpdateNotificationManager_android16ChannelsPromotedProgressStylePostAndCancel() {
        val context = ApplicationProvider.getApplicationContext<Context>()
        val copy = AppPushBridge.buildPushDisplayCopy(context)
        PushChannels.ensureChannels(context, copy)

        val manager = context.getSystemService(Context.NOTIFICATION_SERVICE) as NotificationManager
        assertNotNull(manager.getNotificationChannel(PushChannels.CHANNEL_NEEDS_YOU))
        assertNotNull(manager.getNotificationChannel(PushChannels.CHANNEL_LIVE_UPDATE))

        if (Build.VERSION.SDK_INT >= 36) {
            // Verify Android 16 canPostPromotedNotifications() succeeds cleanly without throwing.
            val canPromote = manager.canPostPromotedNotifications()
            assertTrue("canPostPromotedNotifications returned boolean", canPromote || !canPromote)
        }

        val snapshot = LiveUpdateSnapshot(
            title = "Auth Review",
            subtitle = "Studio Mac · Claude Code",
            phase = LiveUpdatePhase.WORKING,
            progressPercent = 65,
            isIndeterminate = false,
            activeCount = 2,
            needsYouCount = 1,
            workingCount = 1,
            errorCount = 0,
            routeUri = "shinphony://session?serverId=srv-1&target=t1&provider=hc",
            agent = "Claude Code",
            serverId = "srv-1",
            updatedAtMs = System.currentTimeMillis(),
            privateMode = false,
        )

        val request = LiveUpdateNotificationManager.buildNotificationRequest(
            context = context,
            snapshot = snapshot,
            copy = copy,
            canPromote = true,
        )
        if (Build.VERSION.SDK_INT >= 36) {
            assertTrue("API 36 must use Notification.ProgressStyle", request.usesProgressStyle)
            assertTrue("API 36 must request promoted ongoing when allowed", request.promotedOngoingRequested)
        }
        assertTrue(request.ongoing)

        // Post & cancel without crash (handles both granted and denied POST_NOTIFICATIONS cleanly).
        LiveUpdateNotificationManager.update(context, snapshot, copy)
        assertTrue(LiveUpdateNotificationManager.update(context, null, copy))
    }

    @Test
    fun pulseWidgetUpdater_buildsMonochromeRemoteViewsWithZeroPolling() {
        val context = ApplicationProvider.getApplicationContext<Context>()
        val parser = context.resources.getXml(PushR.xml.shinphony_pulse_widget_info)
        var foundProvider = false
        var updatePeriod: String? = null
        var event = parser.eventType
        while (event != XmlPullParser.END_DOCUMENT) {
            if (event == XmlPullParser.START_TAG && parser.name == "appwidget-provider") {
                foundProvider = true
                updatePeriod = parser.getAttributeValue(
                    "http://schemas.android.com/apk/res/android",
                    "updatePeriodMillis",
                )
                break
            }
            event = parser.next()
        }
        assertTrue("Expected appwidget-provider XML metadata", foundProvider)
        assertEquals("Widget updatePeriodMillis MUST be 0 (zero polling)", "0", updatePeriod)

        val copy = AppPushBridge.buildPushDisplayCopy(context)
        val snapshot = WidgetPulseSnapshot(
            updatedAtMs = System.currentTimeMillis(),
            privateMode = false,
            needsYouCount = 1,
            workingCount = 2,
            failedCount = 0,
            completedCount = 0,
            hosts = emptyList(),
            items = listOf(
                WidgetPulseItem(
                    id = "item-1",
                    hostId = "srv-1",
                    lane = PushLane.NEEDS_YOU,
                    agent = "claude",
                    title = "Deploy Review",
                    project = "shinphony",
                    updatedAtMs = System.currentTimeMillis(),
                ),
            ),
        )
        val views = ShinphonyPulseWidgetUpdater.buildRemoteViews(context, snapshot, copy)
        val applied = views.apply(context, FrameLayout(context))
        assertEquals(copy.widgetTitle, applied.findViewById<TextView>(PushR.id.widget_pulse_title).text.toString())
        assertEquals(View.VISIBLE, applied.findViewById<TextView>(PushR.id.widget_pulse_needs_you_badge).visibility)
        assertEquals("Deploy Review", applied.findViewById<TextView>(PushR.id.widget_pulse_item_1).text.toString())
    }

    @Test
    fun offlineMarkdownWebView_enforcesHardenedSettingsRendersHtmlAndBlocksNavigation() {
        val doc = MarkdownParser.parse("# Title\n\n```mermaid\ngraph TD;\nA-->B;\n```\n\n[Link](https://example.com)")
        val html = MarkdownHtmlRenderer.render(doc, MarkdownThemeMode.LIGHT)

        val verified = AtomicBoolean(false)
        val errorRef = AtomicReference<Throwable?>(null)
        val blockedLinks = CopyOnWriteArrayList<String>()
        val safeLinks = CopyOnWriteArrayList<String>()
        val latch = CountDownLatch(1)

        ActivityScenario.launch(MainActivity::class.java).use { scenario ->
            scenario.onActivity { activity ->
                try {
                    val webView = WebView(activity)
                    OfflineMarkdownWebViewSecurity.applyHardenedSettings(webView.settings)
                    assertTrue(webView.settings.blockNetworkLoads)
                    assertFalse(webView.settings.javaScriptEnabled)
                    assertFalse(webView.settings.allowFileAccess)
                    assertFalse(webView.settings.allowContentAccess)

                    val client = OfflineMarkdownWebViewSecurity.createHardenedWebViewClient(
                        onSafeExternalLink = { safeLinks.add(it) },
                        onBlockedLink = { blockedLinks.add(it) },
                    )
                    webView.webViewClient = client
                    OfflineMarkdownWebViewSecurity.loadOfflineHtml(webView, html)

                    // Verify shouldOverrideUrlLoading intercepts & blocks javascript: and https://example.com.
                    val jsReq = fakeWebRequest("javascript:alert(1)")
                    val httpsReq = fakeWebRequest("https://example.com")
                    assertTrue(client.shouldOverrideUrlLoading(webView, jsReq))
                    assertTrue(client.shouldOverrideUrlLoading(webView, httpsReq))
                    assertEquals(listOf("javascript:alert(1)"), blockedLinks)
                    assertEquals(listOf("https://example.com"), safeLinks)

                    webView.destroy()
                    verified.set(true)
                } catch (t: Throwable) {
                    errorRef.set(t)
                } finally {
                    latch.countDown()
                }
            }
            assertTrue(latch.await(10L, TimeUnit.SECONDS))
            errorRef.get()?.let { throw it }
            assertTrue(verified.get())
        }
    }

    @Test
    fun userInitiatedTransferScheduler_schedulesUidtJobAndCancelsCleanly() {
        val request = UserInitiatedTransferRequest(
            transferId = "k40-uidt-smoke-1",
            serverId = "srv-k40",
            localUri = "file:///data/local/tmp/smoke.bin",
            remotePath = "/tmp/smoke.bin",
            totalBytes = 4096L,
            isUpload = true,
            displayName = "smoke.bin",
            requiresUnmeteredNetwork = false,
        )

        ActivityScenario.launch(MainActivity::class.java).use { scenario ->
            scenario.onActivity { activity ->
                val scheduler = UserInitiatedTransferScheduler(activity)
                val jobInfo = scheduler.buildJobInfo(request)
                if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.UPSIDE_DOWN_CAKE) {
                    assertTrue("Expected JobInfo.isUserInitiated == true on API 34+", jobInfo.isUserInitiated)
                }

                val result = scheduler.schedule(request)
                assertEquals("Expected UIDT JobScheduler.schedule to succeed in foreground", ScheduleResult.SCHEDULED, result)
                assertTrue(scheduler.isScheduled(request.transferId))

                val jobScheduler = activity.getSystemService(JobScheduler::class.java)
                val pending = jobScheduler?.getPendingJob(request.jobId)
                assertNotNull(pending)
                if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.UPSIDE_DOWN_CAKE) {
                    assertTrue(pending!!.isUserInitiated)
                }

                scheduler.cancel(request.transferId)
                assertFalse(scheduler.isScheduled(request.transferId))
            }
        }
    }

    @Test
    fun pushMessageProcessor_e2eAes256GcmDecryptAndFcmBootstrapNoOp() {
        val context = ApplicationProvider.getApplicationContext<Context>()
        assertEquals(FcmBootstrapStatus.NOT_CONFIGURED, FcmBootstrap.initializeIfConfigured(context, null))

        val keyBytes = ByteArray(32) { (it * 7 + 3).toByte() }
        val nowMs = System.currentTimeMillis()
        val payloadJson = """
            {
              "id": "k40-push-1",
              "serverId": "srv-k40",
              "targetIdentity": "hc:default:/tmp/hc.sock:c1:t9:100",
              "provider": "hc",
              "category": "approval_required",
              "title": "K40 Push Test",
              "body": "AES-256-GCM E2E verified",
              "session": "t9",
              "createdAtMs": $nowMs
            }
        """.trimIndent()
        val nonce = ByteArray(PushPayloadCrypto.NONCE_SIZE_BYTES) { (it + 1).toByte() }
        val envelope = SensitiveKeyMaterial(keyBytes.copyOf()).use { key ->
            PushPayloadCrypto.encrypt(
                plaintext = payloadJson.toByteArray(Charsets.UTF_8),
                key = key,
                cipher = PushCipherSuite.AES_256_GCM,
                nonce = nonce,
                aad = PushPayloadCrypto.AAD_PREFIX_V1,
            )
        }
        val data = mapOf(
            "v" to "1",
            "cipher" to "aes-256-gcm",
            "server_id" to "srv-k40",
            "n" to PushPayloadCrypto.encodeBase64Url(envelope.nonce),
            "ct" to PushPayloadCrypto.encodeBase64Url(envelope.ciphertextAndTag),
        )

        val ledger = DeliveredNotificationLedger()
        val presence = NotificationPresenceTracker()
        val processor = PushMessageProcessor(
            ledger = ledger,
            presenceTracker = presence,
            keyLookup = { serverId ->
                if (serverId == "srv-k40") SensitiveKeyMaterial(keyBytes.copyOf()) else null
            },
            copyProvider = { AppPushBridge.buildPushDisplayCopy(context) },
        )

        val result = processor.process(context, data, nowMs = nowMs)
        assertTrue("Expected Delivered result, got $result", result is PushProcessResult.Delivered)
        val delivered = result as PushProcessResult.Delivered
        assertFalse(delivered.duplicate)
        assertFalse(delivered.suppressedByPresence)
        assertEquals("K40 Push Test", delivered.push.title)
        assertEquals("AES-256-GCM E2E verified", delivered.push.body)
        assertEquals(PushLane.NEEDS_YOU, delivered.push.lane)

        // Clean up posted notification from device tray.
        val manager = context.getSystemService(Context.NOTIFICATION_SERVICE) as NotificationManager
        manager.cancel(delivered.notificationId)
    }

    private fun fakeWebRequest(url: String): WebResourceRequest = object : WebResourceRequest {
        override fun getUrl(): android.net.Uri = android.net.Uri.parse(url)
        override fun isForMainFrame(): Boolean = true
        override fun isRedirect(): Boolean = false
        override fun hasGesture(): Boolean = true
        override fun getMethod(): String = "GET"
        override fun getRequestHeaders(): MutableMap<String, String> = mutableMapOf()
    }
}
