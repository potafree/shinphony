package net.potafree.shinphony.core.models.session

import org.junit.jupiter.api.Assertions.assertEquals
import org.junit.jupiter.api.Assertions.assertFalse
import org.junit.jupiter.api.Assertions.assertNull
import org.junit.jupiter.api.Assertions.assertTrue
import org.junit.jupiter.api.Test

class SessionModelsTest {

    @Test
    fun sanitizerStripsControlAndBidiCharsAndEnforcesMaxLength() {
        assertNull(SessionTitleSanitizer.sanitize(null))
        assertNull(SessionTitleSanitizer.sanitize("   \r\n\t  "))
        assertNull(SessionTitleSanitizer.sanitize("\u0007\u001b\u202e\u2066"))
        assertEquals("Agent Build", SessionTitleSanitizer.sanitize("  Agent\u0007 \u202eBuild\u2069 \n "))

        val overlong = "x".repeat(150)
        assertEquals(120, SessionTitleSanitizer.sanitize(overlong)?.length)
    }

    @Test
    fun hcCanonicalIdentityAndPartialKeyMatchingMatchIosSemantics() {
        val full = SessionTarget(
            provider = SessionProvider.HC,
            identity = "",
            name = "t3g1",
            hcSession = "default",
            hcSocket = "/tmp/hc.sock",
            hcCoreId = "core-abc",
            hcCreatedMs = 1700000000000L,
            hcName = "M2 Worker",
            hcSpace = "android",
            hcTitle = "Gradle Build",
        )
        val expectedFullId = """hc:["default","/tmp/hc.sock","core-abc","t3g1",1700000000000]"""
        assertEquals(expectedFullId, full.canonicalIdentity)
        assertEquals(expectedFullId, SessionTitleSanitizer.targetKey(full))

        // Partial key (missing socket/core/created) matches full target
        val legacyKey = "hc:t3g1"
        val partialKey = """hc:["default",null,"core-abc","t3g1",null]"""
        val conflictingCoreKey = """hc:["default","/tmp/hc.sock","core-OTHER","t3g1",1700000000000]"""
        val differentIncarnationKey = """hc:["default","/tmp/hc.sock","core-abc","t3g1",1700000009999]"""

        assertTrue(SessionTitleSanitizer.matchesPartialKey(legacyKey, full))
        assertTrue(SessionTitleSanitizer.matchesPartialKey(partialKey, full))
        assertFalse(SessionTitleSanitizer.matchesPartialKey(conflictingCoreKey, full))
        assertFalse(SessionTitleSanitizer.matchesPartialKey(differentIncarnationKey, full))

        val map = mapOf(
            partialKey to "Renamed Partial",
            conflictingCoreKey to "Wrong Core",
        )
        assertEquals("Renamed Partial", SessionTitleSanitizer.customTitle(full, map))

        val exactMap = map + (expectedFullId to "Exact Title")
        assertEquals("Exact Title", SessionTitleSanitizer.customTitle(full, exactMap))
    }

    @Test
    fun tmuxCanonicalIdentityAndPartialKeyMatchingWork() {
        val tmux = SessionTarget(
            provider = SessionProvider.TMUX,
            identity = "",
            name = "dev",
            tmuxServerPid = 4242,
            tmuxSessionId = "$1",
            tmuxSessionCreated = 1700000000L,
        )
        val exact = """tmux:[4242,"$1",1700000000]"""
        assertEquals(exact, tmux.canonicalIdentity)
        assertTrue(SessionTitleSanitizer.matchesPartialKey("tmux:dev", tmux))
        assertTrue(SessionTitleSanitizer.matchesPartialKey("""tmux:[4242,"$1",null]""", tmux))
        assertFalse(SessionTitleSanitizer.matchesPartialKey("""tmux:[4242,"$1",1700009999]""", tmux))
        assertFalse(SessionTitleSanitizer.matchesPartialKey("""tmux:[9999,"$1",1700000000]""", tmux))
    }

    @Test
    fun homePinRecordBuildsCanonicalKey() {
        val pin = HomePinRecord(
            serverId = "srv-1",
            targetIdentity = """hc:["default","/tmp/hc.sock","c1","t1",100]""",
            source = HomePinSource.HOST_HC,
            rank = 0,
            shortTitle = "Worker 1",
        )
        assertEquals("""target:srv-1/hc:["default","/tmp/hc.sock","c1","t1",100]""", pin.canonicalKey)
    }
}
