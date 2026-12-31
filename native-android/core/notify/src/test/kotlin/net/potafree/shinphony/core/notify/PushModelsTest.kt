package net.potafree.shinphony.core.notify

import org.junit.jupiter.api.Assertions.assertEquals
import org.junit.jupiter.api.Assertions.assertFalse
import org.junit.jupiter.api.Assertions.assertThrows
import org.junit.jupiter.api.Assertions.assertTrue
import org.junit.jupiter.api.Test

class PushModelsTest {
    private val validFcmToken = "dK7_aB9c:APA91b" + "X".repeat(120) + "-0123456789"

    @Test
    fun pushRegistrationUsesFcmAndValidatesTokenWithoutAppleJws() {
        val spec = PushRegistrationSpec(
            token = validFcmToken,
            serverIds = listOf("srv-1", "srv-2"),
        )
        assertEquals("fcm", spec.transport)
        assertTrue(spec.isValid())
        assertFalse(spec.toString().contains(validFcmToken))
        spec.requireValid()

        // Too short
        assertFalse(PushRegistrationSpec(token = "short_token_123").isValid())
        // Too long (4097 chars)
        assertFalse(PushRegistrationSpec(token = "a".repeat(4097)).isValid())
        // Illegal whitespace / punctuation
        assertFalse(PushRegistrationSpec(token = "a".repeat(40) + " bad").isValid())
        // Wrong transport
        assertFalse(PushRegistrationSpec(token = validFcmToken, transport = "apns").isValid())
        // Invalid server ID
        assertFalse(PushRegistrationSpec(token = validFcmToken, serverIds = listOf("bad server")).isValid())

        val ex = assertThrows(IllegalArgumentException::class.java) {
            PushRegistrationSpec(token = "bad token with spaces").requireValid()
        }
        assertFalse(ex.message.orEmpty().contains("bad token"))
    }

    @Test
    fun pushLaneMapsCategoriesAndPriorities() {
        assertEquals(PushLane.NEEDS_YOU, PushLane.fromCategoryOrStatus("question", "completed"))
        assertEquals(PushLane.NEEDS_YOU, PushLane.fromCategoryOrStatus("approval_required", "working"))
        assertEquals(PushLane.NEEDS_YOU, PushLane.fromCategoryOrStatus(null, "attention"))
        assertEquals(PushLane.ERROR, PushLane.fromCategoryOrStatus("error", "failed"))
        assertEquals(PushLane.ERROR, PushLane.fromCategoryOrStatus(null, "failed"))
        assertEquals(PushLane.WORKING, PushLane.fromCategoryOrStatus("task_started", "working"))
        assertEquals(PushLane.DONE, PushLane.fromCategoryOrStatus("task_complete", "completed"))
        assertTrue(PushLane.NEEDS_YOU.priorityRank < PushLane.ERROR.priorityRank)
        assertTrue(PushLane.ERROR.priorityRank < PushLane.WORKING.priorityRank)
        assertTrue(PushLane.WORKING.priorityRank < PushLane.DONE.priorityRank)
    }

    @Test
    fun deliveredPushValidatesAndBuildsSafeRouteUri() {
        val routeUri = DeliveredPush.buildRouteUri(
            serverId = "srv-1",
            targetIdentity = "hc:[\"default\",\"/tmp/s\",\"c1\",\"t1\",100]",
            provider = "hc",
        )
        assertTrue(routeUri.startsWith("shinphony://session?"))
        assertTrue(routeUri.contains("serverId=srv-1"))

        val push = DeliveredPush(
            id = "ev-1",
            serverId = "srv-1",
            targetIdentity = "tmux:main",
            provider = "tmux",
            lane = PushLane.NEEDS_YOU,
            title = "Approve migration",
            body = "Run migration 0042?",
            windowName = "deploy",
            createdAtMs = 1_700_000_000_000L,
            routeUri = routeUri,
            session = "main",
        )
        assertTrue(push.isValid())
        assertFalse(push.copy(id = "bad id").isValid())
        assertFalse(push.copy(routeUri = "javascript:alert(1)").isValid())

        val serialized = push.toString()
        assertFalse(serialized.contains("Approve migration"), "DeliveredPush.toString() must redact title")
        assertFalse(serialized.contains("Run migration 0042?"), "DeliveredPush.toString() must redact body")
        assertTrue(serialized.contains("[REDACTED]"))
    }
}
