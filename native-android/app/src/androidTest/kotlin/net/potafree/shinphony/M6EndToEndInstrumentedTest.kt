package net.potafree.shinphony

import android.content.Context
import android.os.Build
import android.system.Os
import android.system.OsConstants
import androidx.core.view.ViewCompat
import androidx.test.core.app.ActivityScenario
import androidx.test.core.app.ApplicationProvider
import androidx.test.ext.junit.runners.AndroidJUnit4
import java.util.concurrent.atomic.AtomicBoolean
import java.util.concurrent.atomic.AtomicInteger
import kotlinx.coroutines.runBlocking
import net.potafree.shinphony.core.markdown.MarkdownBlock
import net.potafree.shinphony.core.markdown.MarkdownParser
import net.potafree.shinphony.core.markdown.MermaidLayout
import net.potafree.shinphony.core.markdown.MermaidResult
import net.potafree.shinphony.core.models.notification.NotificationPreviewMode
import net.potafree.shinphony.core.models.server.KnownHostEntry
import net.potafree.shinphony.core.models.voice.VoiceProviderMode
import net.potafree.shinphony.core.notify.DeliveredNotificationLedger
import net.potafree.shinphony.core.notify.NotificationPresenceTracker
import net.potafree.shinphony.core.notify.PushLane
import net.potafree.shinphony.core.notify.PushPayloadCrypto
import net.potafree.shinphony.core.notify.PushRelayProtocol
import net.potafree.shinphony.core.notify.SensitiveKeyMaterial
import net.potafree.shinphony.core.notify.X25519
import net.potafree.shinphony.core.store.KnownHostStore
import net.potafree.shinphony.feature.settings.AppSettingsStore
import net.potafree.shinphony.feature.settings.SettingsController
import net.potafree.shinphony.feature.settings.SupportDiagnosticsBuilder
import net.potafree.shinphony.feature.settings.SupportDiagnosticsInput
import net.potafree.shinphony.platform.push.PushMessageProcessor
import net.potafree.shinphony.platform.push.PushProcessResult
import org.json.JSONObject
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertTrue
import org.junit.Test
import org.junit.runner.RunWith

@RunWith(AndroidJUnit4::class)
class M6EndToEndInstrumentedTest {

    @Test
    fun mainActivityLaunch_wiresAccessibilityAndZeroIdleAllocations() {
        val delegateAttached = AtomicBoolean(false)
        val buildCount = AtomicInteger(-1)
        ActivityScenario.launch(MainActivity::class.java).use { scenario ->
            scenario.onActivity { activity ->
                val view = activity.terminalInputView
                delegateAttached.set(ViewCompat.getAccessibilityDelegate(view) === view.rowAccessibilityDelegate)
                buildCount.set(view.rowAccessibilityDelegate.virtualNodeBuildCount)
                // Verify 0 idle wakeups: no live host monitor poller active on home screen.
                assertEquals(null, activity.appCoordinator.activeHostMonitorController.value)
            }
        }
        assertTrue("Expected TerminalRowAccessibilityDelegate attached to TerminalInputView", delegateAttached.get())
        assertEquals("Expected 0 virtual node allocations when TalkBack is off", 0, buildCount.get())
    }

    @Test
    fun nativeMarkdownAndMermaidLayout_renderWithoutWebView() {
        val doc = MarkdownParser.parse(
            """
            # Release Architecture
            ```mermaid
            flowchart LR
                Phone --> Relay --> Host
            ```
            """.trimIndent(),
        )
        val mermaidBlock = doc.blocks.filterIsInstance<MarkdownBlock.CodeBlock>().firstOrNull { it.isMermaid }
        assertNotNull("Expected parsed Mermaid code block", mermaidBlock)
        val result = MermaidLayout.layout(mermaidBlock!!.code)
        assertTrue("Expected MermaidResult.Success, got $result", result is MermaidResult.Success)
        val drawList = (result as MermaidResult.Success).drawList
        assertTrue("Expected non-empty Mermaid draw commands", drawList.commands.isNotEmpty())
        assertEquals(3, drawList.nodeCount)
        assertEquals(2, drawList.edgeCount)
        assertTrue("Expected positive Mermaid layout bounds", drawList.width > 0f && drawList.height > 0f)
    }

    @Test
    fun x25519E2ePushDecryption_andSilentFlagMatchHookWireContract() {
        val context = ApplicationProvider.getApplicationContext<Context>()
        val ledger = DeliveredNotificationLedger()
        val presence = NotificationPresenceTracker()
        val phonePriv = ByteArray(X25519.KEY_SIZE_BYTES) { (it + 41).toByte() }
        val phonePub = X25519.publicKeyFromPrivate(phonePriv)
        val hostRef = "AbCdEfGhIjKlMnOpQrStUv"

        val hookPayload = JSONObject().apply {
            put("category", "question")
            put("agent", "codex")
            put("session", "codex:e2e-1")
            put("title", "Confirm device deploy?")
            put("body", "1. Confirm\n2. Abort")
        }.toString().toByteArray(Charsets.UTF_8)

        val sealed = PushRelayProtocol.sealInventoryEnvelope(
            plaintext = hookPayload,
            recipientPublicKey = phonePub,
            hostRef = hostRef,
        )

        val processor = PushMessageProcessor(
            ledger = ledger,
            presenceTracker = presence,
            keyLookup = { id -> if (id == "srv-device-1" || id == hostRef) SensitiveKeyMaterial(phonePriv) else null },
        )

        val result = processor.process(
            context = context,
            data = mapOf(
                "v" to "1",
                "event_id" to "evt-device-1",
                "server_id" to "srv-device-1",
                "epk" to sealed.epk,
                "n" to sealed.n,
                "ct" to sealed.ct,
                "host_ref" to hostRef,
                "aad" to PushPayloadCrypto.encodeBase64Url(PushPayloadCrypto.aadForHostRef(hostRef)),
                "silent" to "1",
            ),
            nowMs = 1_735_200_000_000L,
        )

        assertTrue("Expected Delivered result, got $result", result is PushProcessResult.Delivered)
        val delivered = result as PushProcessResult.Delivered
        assertTrue("Expected silent suppression flag", delivered.suppressedBySilent)
        assertEquals(PushLane.NEEDS_YOU, delivered.push.lane)
        assertEquals("Confirm device deploy?", delivered.push.title)
        assertEquals(1, ledger.active().size)
    }

    @Test
    fun knownHostsDiagnosticsAndVoiceSettings_persistOnSingletonStores() = runBlocking {
        val app = ApplicationProvider.getApplicationContext<Context>().applicationContext as ShinphonyApplication
        val settingsStore = AppSettingsStore(app.keyValueStore)
        val knownHostStore = KnownHostStore(app.keyValueStore)
        val originalSettings = settingsStore.load()
        val testHost = "m6-test.example.com"
        try {
            knownHostStore.trust(
                KnownHostEntry(
                    host = testHost,
                    port = 22,
                    keyType = "ssh-ed25519",
                    fingerprintSha256 = "SHA256:m6devicefingerprint",
                    trustedAtIso = "2026-12-29T00:00:00Z",
                ),
            )
            val controller = SettingsController(
                store = settingsStore,
                appVersion = "1.4.0",
                secretVault = app.secretVault,
                knownHostStore = knownHostStore,
                relayBindingRepo = app.pushRelayBindingRepository,
            )
            controller.load()
            assertTrue(controller.state.value.knownHosts.any { it.host == testHost })
            controller.selectNotificationPreviewMode(NotificationPreviewMode.GENERIC)
            controller.setVoiceProviderMode(VoiceProviderMode.ON_DEVICE)
            assertEquals(NotificationPreviewMode.GENERIC, controller.state.value.settings.notificationPreviewMode)

            val pageSizeKb = (Os.sysconf(OsConstants._SC_PAGESIZE) / 1024L).toInt().coerceAtLeast(4)
            val report = SupportDiagnosticsBuilder.build(
                SupportDiagnosticsInput(
                    appVersion = "1.4.0",
                    androidSdkInt = Build.VERSION.SDK_INT,
                    abi = Build.SUPPORTED_ABIS.firstOrNull().orEmpty(),
                    pageSizeKb = pageSizeKb,
                    hardwareBacking = "TEE",
                    fcmAvailable = app.appPushBridge.isFcmConfigured,
                    networkTransport = "wifi",
                    moduleCount = 35,
                    previewMode = controller.state.value.settings.notificationPreviewMode,
                ),
            )
            assertTrue(report.contains("modules=35"))
            assertFalse(report.contains("m6-test.example.com"))

            assertTrue(controller.removeKnownHost("$testHost:22"))
            assertFalse(controller.state.value.knownHosts.any { it.host == testHost })
        } finally {
            knownHostStore.removeByKey("$testHost:22")
            settingsStore.save(originalSettings)
        }
    }
}
