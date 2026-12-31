package net.potafree.shinphony.core.models.notification

import org.junit.jupiter.api.Assertions.assertEquals
import org.junit.jupiter.api.Assertions.assertFalse
import org.junit.jupiter.api.Assertions.assertTrue
import org.junit.jupiter.api.Test

class NotificationModelsTest {

    @Test
    fun previewModeParsesRawValuesCaseInsensitivelyWithFullDefault() {
        assertEquals(NotificationPreviewMode.FULL, NotificationPreviewMode.byRawValue("full"))
        assertEquals(NotificationPreviewMode.GENERIC, NotificationPreviewMode.byRawValue("generic"))
        assertEquals(NotificationPreviewMode.PRIVATE, NotificationPreviewMode.byRawValue("private"))
        assertEquals(NotificationPreviewMode.GENERIC, NotificationPreviewMode.byRawValue("  GENERIC  "))
        assertEquals(NotificationPreviewMode.PRIVATE, NotificationPreviewMode.byRawValue("Private"))
        assertEquals(NotificationPreviewMode.FULL, NotificationPreviewMode.byRawValue(null))
        assertEquals(NotificationPreviewMode.FULL, NotificationPreviewMode.byRawValue(""))
        assertEquals(NotificationPreviewMode.FULL, NotificationPreviewMode.byRawValue("unknown"))
        assertEquals("full", NotificationPreviewMode.FULL.rawValue)
        assertEquals("generic", NotificationPreviewMode.GENERIC.rawValue)
        assertEquals("private", NotificationPreviewMode.PRIVATE.rawValue)
    }

    @Test
    fun pushRelayBindingNormalizesAndValidatesUrlsAndFields() {
        val raw = PushRelayBinding(
            relayUrl = "  https://relay.example.com/v1///  ",
            deviceId = "  dev-123  ",
            fcmTokenHash = "  sha256:abc123  ",
            registeredAtEpochMs = -10L,
            transport = "   ",
        )
        val norm = raw.normalized()
        assertEquals("https://relay.example.com/v1", norm.relayUrl)
        assertEquals("dev-123", norm.deviceId)
        assertEquals("sha256:abc123", norm.fcmTokenHash)
        assertEquals(0L, norm.registeredAtEpochMs)
        assertEquals("fcm", norm.transport)
        assertTrue(norm.isValid)

        // Valid HTTPS and loopback HTTP URLs
        assertTrue(PushRelayBinding.isValidRelayUrl("https://relay.example.com"))
        assertTrue(PushRelayBinding.isValidRelayUrl("https://relay.example.com:8443/push/"))
        assertTrue(PushRelayBinding.isValidRelayUrl("http://localhost:8787"))
        assertTrue(PushRelayBinding.isValidRelayUrl("http://127.0.0.1:8787/relay"))
        assertTrue(PushRelayBinding.isValidRelayUrl("http://[::1]:8787"))

        // Rejected URLs
        assertFalse(PushRelayBinding.isValidRelayUrl(""))
        assertFalse(PushRelayBinding.isValidRelayUrl("   "))
        assertFalse(PushRelayBinding.isValidRelayUrl("http://relay.example.com"))
        assertFalse(PushRelayBinding.isValidRelayUrl("http://198.51.100.10:8080"))
        assertFalse(PushRelayBinding.isValidRelayUrl("ftp://relay.example.com"))
        assertFalse(PushRelayBinding.isValidRelayUrl("relay.example.com"))
        assertFalse(PushRelayBinding.isValidRelayUrl("https://"))
        assertFalse(PushRelayBinding.isValidRelayUrl("https://user:pass@localhost:8443"))
        assertFalse(PushRelayBinding.isValidRelayUrl("https://relay example.com"))
        assertFalse(PushRelayBinding.isValidRelayUrl("https://relay.example.com:99999"))

        // Invalid when required fields are blank
        assertFalse(norm.copy(deviceId = "   ").isValid)
        assertFalse(norm.copy(fcmTokenHash = "").isValid)
        assertFalse(norm.copy(relayUrl = "http://relay.example.com").isValid)
    }

    @Test
    fun relayOfflineInventorySnapshotNormalizesAndDropsBlankSessionKeys() {
        val snapshot = RelayOfflineInventorySnapshot(
            serverId = "  srv-1  ",
            capturedAtEpochMs = -5L,
            items = listOf(
                RelayInventoryItem(
                    sessionKey = "  hc:t1  ",
                    title = "  Build Agent  ",
                    state = "  waiting  ",
                    summary = "  Needs approval  ",
                    updatedAtEpochMs = -1L,
                ),
                RelayInventoryItem(
                    sessionKey = "   ",
                    title = "Should drop",
                    state = "idle",
                ),
            ),
        ).normalized()

        assertEquals("srv-1", snapshot.serverId)
        assertEquals(0L, snapshot.capturedAtEpochMs)
        assertEquals(1, snapshot.items.size)
        assertEquals("hc:t1", snapshot.items[0].sessionKey)
        assertEquals("Build Agent", snapshot.items[0].title)
        assertEquals("waiting", snapshot.items[0].state)
        assertEquals("Needs approval", snapshot.items[0].summary)
        assertEquals(0L, snapshot.items[0].updatedAtEpochMs)
    }
}
