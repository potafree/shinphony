package net.potafree.shinphony.platform.push

import android.app.Notification
import android.app.NotificationManager
import android.content.Context
import androidx.test.core.app.ApplicationProvider
import net.potafree.shinphony.core.models.notification.NotificationPreviewMode
import net.potafree.shinphony.core.notify.DeliveredNotificationLedger
import net.potafree.shinphony.core.notify.NotificationPresenceTracker
import net.potafree.shinphony.core.notify.PushCipherSuite
import net.potafree.shinphony.core.notify.PushLane
import net.potafree.shinphony.core.notify.PushPayloadCrypto
import net.potafree.shinphony.core.notify.PushRelayProtocol
import net.potafree.shinphony.core.notify.SensitiveKeyMaterial
import net.potafree.shinphony.core.notify.WidgetPulseItem
import net.potafree.shinphony.core.notify.WidgetPulseSnapshot
import net.potafree.shinphony.core.notify.X25519
import org.json.JSONObject
import org.junit.After
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertTrue
import org.junit.Before
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.Robolectric
import org.robolectric.RobolectricTestRunner
import org.robolectric.Shadows.shadowOf
import org.robolectric.annotation.Config

@RunWith(RobolectricTestRunner::class)
@Config(sdk = [35])
class PushMessageProcessorTest {

    private lateinit var context: Context
    private lateinit var notificationManager: NotificationManager
    private lateinit var ledger: DeliveredNotificationLedger
    private lateinit var presence: NotificationPresenceTracker
    private val rawKey = ByteArray(PushPayloadCrypto.KEY_SIZE_BYTES) { (it + 7).toByte() }
    private val nowMs = 1_700_000_000_000L

    @Before
    fun setUp() {
        context = ApplicationProvider.getApplicationContext()
        notificationManager = context.getSystemService(Context.NOTIFICATION_SERVICE) as NotificationManager
        ledger = DeliveredNotificationLedger()
        presence = NotificationPresenceTracker()
        PushServiceHooks.clear()
        ShinphonyPulseWidgetUpdater.resetForTesting()
    }

    @After
    fun tearDown() {
        PushServiceHooks.clear()
        ShinphonyPulseWidgetUpdater.resetForTesting()
    }

    private fun buildEncryptedData(
        id: String = "evt-101",
        serverId: String = "srv-mac-1",
        targetIdentity: String = "hc:alpha",
        provider: String = "hc",
        category: String = "approval_required",
        title: String = "Deploy approval needed",
        body: String = "Confirm release command",
        session: String? = "alpha",
        cipher: PushCipherSuite = PushCipherSuite.CHACHA20_POLY1305,
        keyBytes: ByteArray = rawKey,
    ): Map<String, String> {
        val json = JSONObject().apply {
            put("id", id)
            put("serverId", serverId)
            put("targetIdentity", targetIdentity)
            put("provider", provider)
            put("category", category)
            put("title", title)
            put("body", body)
            put("createdAtMs", nowMs)
            if (session != null) put("session", session)
        }
        val envelope = SensitiveKeyMaterial(keyBytes).use { key ->
            PushPayloadCrypto.encrypt(
                plaintext = json.toString().toByteArray(Charsets.UTF_8),
                key = key,
                aad = PushPayloadCrypto.AAD_PREFIX_V1,
                cipher = cipher,
            )
        }
        val cipherLabel = when (cipher) {
            PushCipherSuite.CHACHA20_POLY1305 -> "chacha20-poly1305"
            PushCipherSuite.AES_256_GCM -> "aes-256-gcm"
        }
        return mapOf(
            "v" to "1",
            "cipher" to cipherLabel,
            "server_id" to serverId,
            "n" to PushPayloadCrypto.encodeBase64Url(envelope.nonce),
            "ct" to PushPayloadCrypto.encodeBase64Url(envelope.ciphertextAndTag),
        )
    }

    @Test
    fun decryptsChaChaAndAesPayloadsPostsDeepLinkNotificationAndUpdatesWidget() {
        var widgetUpdates = 0
        val processor = PushMessageProcessor(
            ledger = ledger,
            presenceTracker = presence,
            keyLookup = { serverId ->
                if (serverId == "srv-mac-1") SensitiveKeyMaterial(rawKey) else null
            },
            pulseSnapshotProvider = { push ->
                widgetUpdates++
                WidgetPulseSnapshot(
                    updatedAtMs = nowMs,
                    privateMode = false,
                    needsYouCount = 1,
                    workingCount = 0,
                    failedCount = 0,
                    completedCount = 0,
                    hosts = emptyList(),
                    items = listOf(
                        WidgetPulseItem(
                            id = push.id,
                            hostId = push.serverId,
                            lane = push.lane,
                            agent = "claude",
                            title = push.title,
                            project = "shinphony",
                            updatedAtMs = nowMs,
                        ),
                    ),
                )
            },
        )

        val result1 = processor.process(
            context = context,
            data = buildEncryptedData(id = "evt-chacha", cipher = PushCipherSuite.CHACHA20_POLY1305),
            nowMs = nowMs,
        )
        assertTrue(result1 is PushProcessResult.Delivered)
        val delivered1 = result1 as PushProcessResult.Delivered
        assertFalse(delivered1.suppressedByPresence)
        assertFalse(delivered1.duplicate)
        assertEquals(PushLane.NEEDS_YOU, delivered1.push.lane)
        assertTrue(delivered1.push.routeUri.startsWith("shinphony://session?"))

        val result2 = processor.process(
            context = context,
            data = buildEncryptedData(
                id = "evt-aes",
                category = "task_complete",
                cipher = PushCipherSuite.AES_256_GCM,
            ),
            nowMs = nowMs + 100L,
        )
        assertTrue(result2 is PushProcessResult.Delivered)
        assertEquals(PushLane.DONE, (result2 as PushProcessResult.Delivered).push.lane)

        assertEquals(2, ledger.active().size)
        assertEquals(2, widgetUpdates)
        assertEquals(2, shadowOf(notificationManager).allNotifications.size)
        val posted = shadowOf(notificationManager).allNotifications.first()
        assertNotNull(posted.contentIntent)
        val pendingIntentShadow = shadowOf(posted.contentIntent)
        assertEquals(delivered1.push.routeUri, pendingIntentShadow.savedIntent.dataString)
        assertEquals(delivered1.push.title, ShinphonyPulseWidgetUpdater.lastSnapshot?.items?.firstOrNull()?.title)
    }

    @Test
    fun suppressesOsNotificationWhenForegroundPresenceMatchesActiveSession() {
        presence.onFocus(
            serverId = "srv-mac-1",
            targetIdentity = "hc:alpha",
            session = "alpha",
            nowMs = nowMs,
        )
        val processor = PushMessageProcessor(
            ledger = ledger,
            presenceTracker = presence,
            keyLookup = { SensitiveKeyMaterial(rawKey) },
        )

        val result = processor.process(
            context = context,
            data = buildEncryptedData(id = "evt-suppressed", targetIdentity = "hc:alpha", session = "alpha"),
            nowMs = nowMs + 1_000L,
        )
        assertTrue(result is PushProcessResult.Delivered)
        val delivered = result as PushProcessResult.Delivered
        assertTrue(delivered.suppressedByPresence)
        assertEquals(1, ledger.active().size)
        assertEquals(0, shadowOf(notificationManager).allNotifications.size)
    }

    @Test
    fun deduplicatesRepeatedPushIdWithoutReposting() {
        val processor = PushMessageProcessor(
            ledger = ledger,
            presenceTracker = presence,
            keyLookup = { SensitiveKeyMaterial(rawKey) },
        )
        val payload = buildEncryptedData(id = "evt-dup")

        val first = processor.process(context, payload, nowMs = nowMs) as PushProcessResult.Delivered
        val second = processor.process(context, payload, nowMs = nowMs + 500L) as PushProcessResult.Delivered

        assertFalse(first.duplicate)
        assertTrue(second.duplicate)
        assertEquals(1, ledger.active().size)
        assertEquals(1, shadowOf(notificationManager).allNotifications.size)
    }

    @Test
    fun rejectsMalformedOversizedTamperedAndUnknownKeyPayloadsCleanly() {
        val processor = PushMessageProcessor(
            ledger = ledger,
            presenceTracker = presence,
            keyLookup = { serverId ->
                if (serverId == "srv-mac-1") SensitiveKeyMaterial(rawKey) else null
            },
        )

        assertEquals(
            PushProcessResult.Rejected(RejectionReason.EMPTY_PAYLOAD),
            processor.process(context, emptyMap(), nowMs),
        )
        assertEquals(
            PushProcessResult.Rejected(RejectionReason.OVERSIZED_PAYLOAD),
            processor.process(
                context,
                mapOf("v" to "1", "n" to "AAAA", "ct" to "A".repeat(PushPayloadCrypto.MAX_BASE64URL_LENGTH + 1)),
                nowMs,
            ),
        )
        assertEquals(
            PushProcessResult.Rejected(RejectionReason.UNSUPPORTED_VERSION),
            processor.process(
                context,
                buildEncryptedData() + ("v" to "99"),
                nowMs,
            ),
        )
        assertEquals(
            PushProcessResult.Rejected(RejectionReason.UNSUPPORTED_CIPHER),
            processor.process(
                context,
                buildEncryptedData() + ("cipher" to "rc4"),
                nowMs,
            ),
        )
        assertEquals(
            PushProcessResult.Rejected(RejectionReason.MALFORMED_ENVELOPE),
            processor.process(
                context,
                mapOf("v" to "1", "server_id" to "srv-mac-1", "n" to "!!!bad!!!", "ct" to "AAAA"),
                nowMs,
            ),
        )
        assertEquals(
            PushProcessResult.Rejected(RejectionReason.KEY_NOT_FOUND),
            processor.process(
                context,
                buildEncryptedData(serverId = "srv-unknown"),
                nowMs,
            ),
        )

        val wrongKey = ByteArray(PushPayloadCrypto.KEY_SIZE_BYTES) { (it + 99).toByte() }
        assertEquals(
            PushProcessResult.Rejected(RejectionReason.DECRYPTION_FAILED),
            processor.process(
                context,
                buildEncryptedData(keyBytes = wrongKey),
                nowMs,
            ),
        )
        assertEquals(0, shadowOf(notificationManager).allNotifications.size)
        assertEquals(0, ledger.active().size)
    }

    @Test
    fun rejectsCrossServerSpoofingAndMismatchedRouteUriAndSetsVisibilityPrivatePublicVersionAndPrivateMode() {
        val copy = PushDisplayCopy(
            channelNeedsYouName = "Needs you",
            liveUpdateTitle = "Live agent status",
            liveUpdatePrivateText = "Activity hidden",
        )
        var isPrivateMode = false
        val processor = PushMessageProcessor(
            ledger = ledger,
            presenceTracker = presence,
            keyLookup = { serverId ->
                if (serverId == "srv-a" || serverId == "srv-mac-1") SensitiveKeyMaterial(rawKey) else null
            },
            copyProvider = { copy },
            privateModeProvider = { isPrivateMode },
        )

        // 1. Cross-server spoofing: outer server_id="srv-a", inner serverId="srv-b" -> REJECTED!
        val spoofed = buildEncryptedData(id = "evt-spoof", serverId = "srv-b") + ("server_id" to "srv-a")
        assertEquals(
            PushProcessResult.Rejected(RejectionReason.INVALID_PAYLOAD),
            processor.process(context, spoofed, nowMs = nowMs),
        )

        // 2. Mismatched routeUri serverId -> REJECTED!
        val badRouteJson = JSONObject().apply {
            put("id", "evt-bad-route")
            put("serverId", "srv-a")
            put("targetIdentity", "hc:alpha")
            put("provider", "hc")
            put("category", "question")
            put("title", "Title")
            put("body", "Body")
            put("createdAtMs", nowMs)
            put("routeUri", "shinphony://session?serverId=srv-evil&target=hc%3Aalpha&provider=hc")
        }
        val badRouteEnv = SensitiveKeyMaterial(rawKey).use { key ->
            PushPayloadCrypto.encrypt(
                plaintext = badRouteJson.toString().toByteArray(Charsets.UTF_8),
                key = key,
                aad = PushPayloadCrypto.AAD_PREFIX_V1,
                cipher = PushCipherSuite.AES_256_GCM,
            )
        }
        val badRouteData = mapOf(
            "v" to "1",
            "cipher" to "aes-256-gcm",
            "server_id" to "srv-a",
            "n" to PushPayloadCrypto.encodeBase64Url(badRouteEnv.nonce),
            "ct" to PushPayloadCrypto.encodeBase64Url(badRouteEnv.ciphertextAndTag),
        )
        assertEquals(
            PushProcessResult.Rejected(RejectionReason.INVALID_PAYLOAD),
            processor.process(context, badRouteData, nowMs = nowMs),
        )

        // 3. Normal mode: VISIBILITY_PRIVATE + redacted publicVersion without sensitive title/body.
        val normalRes = processor.process(
            context,
            buildEncryptedData(id = "evt-normal", serverId = "srv-mac-1", title = "Secret Deploy", body = "Run rm -rf"),
            nowMs = nowMs,
        )
        assertTrue(normalRes is PushProcessResult.Delivered)
        val postedNormal = shadowOf(notificationManager).allNotifications.last()
        assertEquals(Notification.VISIBILITY_PRIVATE, postedNormal.visibility)
        assertNotNull("Expected redacted publicVersion for lock screen", postedNormal.publicVersion)
        val pubTitle = postedNormal.publicVersion.extras.getString(Notification.EXTRA_TITLE).orEmpty()
        val pubText = postedNormal.publicVersion.extras.getString(Notification.EXTRA_TEXT).orEmpty()
        assertFalse(pubTitle.contains("Secret Deploy"))
        assertFalse(pubText.contains("Run rm -rf"))
        assertEquals("Activity hidden", pubText)

        // 4. privateMode == true: alert notification ITSELF is redacted & routes to shinphony://home!
        isPrivateMode = true
        val privateRes = processor.process(
            context,
            buildEncryptedData(id = "evt-private", serverId = "srv-mac-1", title = "Top Secret", body = "Sensitive body"),
            nowMs = nowMs + 1_000L,
        )
        assertTrue(privateRes is PushProcessResult.Delivered)
        val postedPrivate = shadowOf(notificationManager).allNotifications.last()
        assertEquals("Activity hidden", postedPrivate.extras.getString(Notification.EXTRA_TEXT))
        assertFalse(postedPrivate.extras.getString(Notification.EXTRA_TITLE).orEmpty().contains("Top Secret"))
        assertEquals("shinphony://home", shadowOf(postedPrivate.contentIntent).savedIntent.dataString)
    }

    @Test
    fun enforcesNotificationPreviewModesFullGenericAndPrivate() {
        val copy = PushDisplayCopy(
            previewGenericNeedsYouTitle = "Session needs attention",
            previewPrivateTitle = "Shinphony",
            previewPrivateBody = "Activity hidden",
        )
        var mode = NotificationPreviewMode.FULL
        val processor = PushMessageProcessor(
            ledger = ledger,
            presenceTracker = presence,
            keyLookup = { SensitiveKeyMaterial(rawKey) },
            copyProvider = { copy },
            previewModeProvider = { mode },
        )

        // FULL: shows title, body, subText, and deep link
        val fullResult = processor.process(
            context,
            buildEncryptedData(id = "evt-m-full", title = "Deploy prod", body = "Confirm rollout"),
            nowMs = nowMs,
        ) as PushProcessResult.Delivered
        val fullNotif = shadowOf(notificationManager).getNotification(fullResult.notificationId)!!
        assertEquals("Deploy prod", fullNotif.extras.getString(Notification.EXTRA_TITLE))
        assertEquals("Confirm rollout", fullNotif.extras.getString(Notification.EXTRA_TEXT))
        assertTrue(shadowOf(fullNotif.contentIntent).savedIntent.dataString.orEmpty().startsWith("shinphony://session?"))

        // GENERIC: shows sanitized lane title + host label, omits body
        mode = NotificationPreviewMode.GENERIC
        val genericResult = processor.process(
            context,
            buildEncryptedData(id = "evt-m-generic", title = "Secret prompt", body = "API_KEY_12345"),
            nowMs = nowMs + 100L,
        ) as PushProcessResult.Delivered
        val genericNotif = shadowOf(notificationManager).getNotification(genericResult.notificationId)!!
        assertEquals("Session needs attention", genericNotif.extras.getString(Notification.EXTRA_TITLE))
        assertEquals("srv-mac-1", genericNotif.extras.getString(Notification.EXTRA_TEXT))
        assertFalse(genericNotif.extras.getString(Notification.EXTRA_TEXT).orEmpty().contains("API_KEY_12345"))
        assertFalse(genericNotif.extras.getString(Notification.EXTRA_TITLE).orEmpty().contains("Secret prompt"))

        // PRIVATE: zero host name, zero session title, zero body, routes home
        mode = NotificationPreviewMode.PRIVATE
        val privateResult = processor.process(
            context,
            buildEncryptedData(id = "evt-m-private", title = "Secret prompt", body = "Top secret body"),
            nowMs = nowMs + 200L,
        ) as PushProcessResult.Delivered
        val privateNotif = shadowOf(notificationManager).getNotification(privateResult.notificationId)!!
        assertEquals("Shinphony", privateNotif.extras.getString(Notification.EXTRA_TITLE))
        assertEquals("Activity hidden", privateNotif.extras.getString(Notification.EXTRA_TEXT))
        assertFalse(privateNotif.extras.getString(Notification.EXTRA_TEXT).orEmpty().contains("srv-mac-1"))
        assertEquals("shinphony://home", shadowOf(privateNotif.contentIntent).savedIntent.dataString)
        assertEquals("Shinphony", privateNotif.publicVersion.extras.getString(Notification.EXTRA_TITLE))
        assertEquals("Activity hidden", privateNotif.publicVersion.extras.getString(Notification.EXTRA_TEXT))
    }

    @Test
    fun decryptsHookX25519E2eGoldenPayloadAndHonorsHostRefAadAndSilentFlag() {
        val phonePrivSeed = ByteArray(X25519.KEY_SIZE_BYTES) { (it + 31).toByte() }
        val phonePub = X25519.publicKeyFromPrivate(phonePrivSeed)
        val ephPriv = ByteArray(X25519.KEY_SIZE_BYTES) { (it + 73).toByte() }
        val nonce = ByteArray(PushPayloadCrypto.NONCE_SIZE_BYTES) { (it + 5).toByte() }
        val hostRef = "AbCdEfGhIjKlMnOpQrStUv"

        // Exact Hook e2e.go `e2ePlaintext` JSON schema (with nested `route` taskContext)
        val hookPlaintextJson = JSONObject().apply {
            put("category", "question")
            put("agent", "codex")
            put("session", "codex:sess-42")
            put("title", "Approve database migration?")
            put("body", "1. Apply now\n2. Cancel")
            put("project", "shinphony")
            put("visibility", "normal")
            put(
                "route",
                JSONObject().apply {
                    put("version", 1)
                    put("agent", "codex")
                    put("thread", "sess-42")
                    put("title", "Migration")
                    put("multiplexer", "hc")
                    put("session", "alpha")
                    put("window", "t3g1")
                    put("route", "evt-hook-42")
                    put("binary", "codex")
                },
            )
        }.toString().toByteArray(Charsets.UTF_8)

        val sealed = PushRelayProtocol.sealInventoryEnvelope(
            plaintext = hookPlaintextJson,
            recipientPublicKey = phonePub,
            hostRef = hostRef,
            ephemeralPrivateKey = ephPriv,
            nonce = nonce,
        )

        var widgetUpdates = 0
        val processor = PushMessageProcessor(
            ledger = ledger,
            presenceTracker = presence,
            keyLookup = { serverId ->
                if (serverId == "srv-hook-1" || serverId == hostRef) {
                    SensitiveKeyMaterial(phonePrivSeed)
                } else {
                    null
                }
            },
            pulseSnapshotProvider = { push ->
                widgetUpdates++
                WidgetPulseSnapshot(
                    updatedAtMs = nowMs,
                    privateMode = false,
                    needsYouCount = 1,
                    workingCount = 0,
                    failedCount = 0,
                    completedCount = 0,
                    hosts = emptyList(),
                    items = listOf(
                        WidgetPulseItem(
                            id = push.id,
                            hostId = push.serverId,
                            lane = push.lane,
                            agent = "codex",
                            title = push.title,
                            project = "shinphony",
                            updatedAtMs = nowMs,
                        ),
                    ),
                )
            },
        )

        // 1. Wire-compatible with fcm-core.mjs (explicit aad = base64url("shinphony-notify-v1" + hostRef), silent = "0")
        val fcmData = mapOf(
            "v" to "1",
            "event_id" to "evt-hook-42",
            "host_id" to "srv-hook-1",
            "server_id" to "srv-hook-1",
            "status" to "attention",
            "category" to "question",
            "epk" to sealed.epk,
            "n" to sealed.n,
            "ct" to sealed.ct,
            "host_ref" to hostRef,
            "aad" to PushPayloadCrypto.encodeBase64Url(("shinphony-notify-v1" + hostRef).toByteArray(Charsets.UTF_8)),
            "silent" to "0",
        )
        val res1 = processor.process(context, fcmData, nowMs = nowMs)
        assertTrue("Expected Hook X25519 payload to decrypt cleanly, got $res1", res1 is PushProcessResult.Delivered)
        val delivered1 = res1 as PushProcessResult.Delivered
        assertEquals("evt-hook-42", delivered1.push.id)
        assertEquals("srv-hook-1", delivered1.push.serverId)
        assertEquals("hc", delivered1.push.provider)
        assertEquals(PushLane.NEEDS_YOU, delivered1.push.lane)
        assertEquals("Approve database migration?", delivered1.push.title)
        assertEquals("1. Apply now\n2. Cancel", delivered1.push.body)
        assertEquals(1, shadowOf(notificationManager).allNotifications.size)
        assertEquals(1, widgetUpdates)

        // 2. Omitted `aad` falls back to "shinphony-notify-v1" + host_ref AND `silent="1"` suppresses visible notification
        val silentJson = JSONObject().apply {
            put("category", "task_complete")
            put("agent", "claude")
            put("session", "claude:sess-99")
            put("title", "Background sync done")
            put("body", "Synced 4 files")
            put("visibility", "silent")
        }.toString().toByteArray(Charsets.UTF_8)
        val sealedSilent = PushRelayProtocol.sealInventoryEnvelope(
            plaintext = silentJson,
            recipientPublicKey = phonePub,
            hostRef = hostRef,
            ephemeralPrivateKey = ByteArray(X25519.KEY_SIZE_BYTES) { (it + 89).toByte() },
            nonce = ByteArray(PushPayloadCrypto.NONCE_SIZE_BYTES) { (it + 19).toByte() },
        )
        val silentFcmData = mapOf(
            "v" to "1",
            "event_id" to "evt-hook-silent-99",
            "host_id" to "srv-hook-1",
            "server_id" to "srv-hook-1",
            "status" to "completed",
            "epk" to sealedSilent.epk,
            "n" to sealedSilent.n,
            "ct" to sealedSilent.ct,
            "host_ref" to hostRef,
            "silent" to "1",
        )
        val res2 = processor.process(context, silentFcmData, nowMs = nowMs + 500L)
        assertTrue("Expected silent X25519 payload without explicit aad to decrypt cleanly, got $res2", res2 is PushProcessResult.Delivered)
        assertEquals(2, ledger.active().size)
        assertEquals(2, widgetUpdates)
        assertEquals(
            "silent=\"1\" must suppress visible OS notification while still recording ledger & widget",
            1,
            shadowOf(notificationManager).allNotifications.size,
        )
    }

    @Test
    fun round2_p0b_rejectsX25519PushWithMissingHostRefOrMismatchedOuterAad() {
        val phonePrivSeed = ByteArray(X25519.KEY_SIZE_BYTES) { (it + 37).toByte() }
        val phonePub = X25519.publicKeyFromPrivate(phonePrivSeed)
        val hostRef = "AbCdEfGhIjKlMnOpQrStUv"
        val processor = PushMessageProcessor(
            ledger = ledger,
            presenceTracker = presence,
            keyLookup = { SensitiveKeyMaterial(phonePrivSeed) },
        )

        val hookPlain = JSONObject().apply {
            put("category", "question")
            put("agent", "codex")
            put("session", "pane-1")
            put("title", "Confirm?")
            put("body", "1. Yes\n2. No")
        }.toString().toByteArray(Charsets.UTF_8)

        val evilAad = "attacker-aad".toByteArray(Charsets.UTF_8)
        val evilEnv = PushPayloadCrypto.sealX25519(
            plaintext = hookPlain,
            recipientPublicKey = phonePub,
            aad = evilAad,
        )
        val resBadAad = processor.process(
            context = context,
            data = mapOf(
                "v" to "1",
                "host_ref" to hostRef,
                "epk" to PushPayloadCrypto.encodeBase64Url(evilEnv.epk!!),
                "n" to PushPayloadCrypto.encodeBase64Url(evilEnv.nonce),
                "ct" to PushPayloadCrypto.encodeBase64Url(evilEnv.ciphertextAndTag),
                "aad" to PushPayloadCrypto.encodeBase64Url(evilAad),
            ),
            nowMs = nowMs,
        )
        assertTrue("Expected X25519 push with spoofed outer AAD to be rejected, got $resBadAad", resBadAad is PushProcessResult.Rejected)

        val noHostEnv = PushPayloadCrypto.sealX25519(
            plaintext = hookPlain,
            recipientPublicKey = phonePub,
            aad = PushPayloadCrypto.AAD_PREFIX_V1,
        )
        val resNoHostRef = processor.process(
            context = context,
            data = mapOf(
                "v" to "1",
                "server_id" to "srv-1",
                "epk" to PushPayloadCrypto.encodeBase64Url(noHostEnv.epk!!),
                "n" to PushPayloadCrypto.encodeBase64Url(noHostEnv.nonce),
                "ct" to PushPayloadCrypto.encodeBase64Url(noHostEnv.ciphertextAndTag),
            ),
            nowMs = nowMs,
        )
        assertTrue("Expected X25519 push without host_ref to be rejected, got $resNoHostRef", resNoHostRef is PushProcessResult.Rejected)
    }
}
