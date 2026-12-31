package net.potafree.shinphony.core.connect

import kotlinx.coroutines.test.runTest
import net.potafree.shinphony.core.models.server.HostKeyTrustResult
import net.potafree.shinphony.core.models.server.KnownHostEntry
import org.junit.jupiter.api.Assertions.assertEquals
import org.junit.jupiter.api.Assertions.assertFalse
import org.junit.jupiter.api.Assertions.assertThrows
import org.junit.jupiter.api.Assertions.assertTrue
import org.junit.jupiter.api.Test

class TofuHostKeyVerifierTest {
    private val sampleKey = SshHostKey(
        host = "203.0.113.10",
        port = 22,
        keyType = "ssh-ed25519",
        fingerprintSha256 = "SHA256:abc123fingerprint",
        rawKeyBytes = byteArrayOf(1, 2, 3, 4),
    )

    @Test
    fun matchedHostKeyAcceptsWithoutInteractivePrompt() = runTest {
        var unknownCalled = false
        var trustCalled = false
        val verifier = TofuHostKeyVerifier(
            lookup = { _, _, _, _ -> HostKeyTrustResult.MATCHED },
            onTrust = { trustCalled = true },
            onUnknown = {
                unknownCalled = true
                HostKeyDecision.REJECT
            },
        )

        val decision = verifier.verify(sampleKey)
        assertEquals(HostKeyDecision.ACCEPT, decision)
        assertFalse(unknownCalled)
        assertFalse(trustCalled)
    }

    @Test
    fun unknownHostKeyAcceptedPersistsKnownHostEntry() = runTest {
        val trusted = mutableListOf<KnownHostEntry>()
        val verifier = TofuHostKeyVerifier(
            lookup = { _, _, _, _ -> HostKeyTrustResult.UNKNOWN },
            onTrust = { trusted.add(it) },
            onUnknown = { HostKeyDecision.ACCEPT },
            trustedAtIsoProvider = { "2026-12-28T10:00:00Z" },
        )

        val decision = verifier.verify(sampleKey)
        assertEquals(HostKeyDecision.ACCEPT, decision)
        assertEquals(1, trusted.size)
        assertEquals(
            KnownHostEntry(
                host = "203.0.113.10",
                port = 22,
                keyType = "ssh-ed25519",
                fingerprintSha256 = "SHA256:abc123fingerprint",
                trustedAtIso = "2026-12-28T10:00:00Z",
            ),
            trusted.single(),
        )
    }

    @Test
    fun unknownHostKeyRejectedDoesNotPersist() = runTest {
        var trustCalled = false
        val verifier = TofuHostKeyVerifier(
            lookup = { _, _, _, _ -> HostKeyTrustResult.UNKNOWN },
            onTrust = { trustCalled = true },
            onUnknown = { HostKeyDecision.REJECT },
        )

        val decision = verifier.verify(sampleKey)
        assertEquals(HostKeyDecision.REJECT, decision)
        assertFalse(trustCalled)
    }

    @Test
    fun mismatchedHostKeyHardRejectsWithHostKeyMismatchEvenIfInteractiveAccepts() = runTest {
        val expected = KnownHostEntry(
            host = "203.0.113.10",
            port = 22,
            keyType = "ssh-ed25519",
            fingerprintSha256 = "SHA256:originalExpectedKey",
            trustedAtIso = "2026-12-20T00:00:00Z",
        )
        val actual = KnownHostEntry(
            host = "203.0.113.10",
            port = 22,
            keyType = "ssh-ed25519",
            fingerprintSha256 = "SHA256:evilSpoofedKey",
            trustedAtIso = "",
        )
        var unknownCalled = false
        var mismatchNotified = false
        var trustCalled = false
        val verifier = TofuHostKeyVerifier(
            lookup = { _, _, _, _ -> HostKeyTrustResult.MISMATCHED(expected, actual) },
            onTrust = { trustCalled = true },
            onUnknown = {
                unknownCalled = true
                HostKeyDecision.ACCEPT
            },
            onMismatch = { _, exp ->
                mismatchNotified = (exp == expected)
            },
        )

        val spoofed = sampleKey.copy(fingerprintSha256 = "SHA256:evilSpoofedKey")
        var caught: SshException.HostKeyMismatch? = null
        try {
            verifier.verify(spoofed)
        } catch (ex: SshException.HostKeyMismatch) {
            caught = ex
        }
        assertTrue(caught != null, "Expected HostKeyMismatch to be thrown")
        assertEquals(expected, caught?.expected)
        assertEquals(spoofed, caught?.hostKey)
        assertTrue(mismatchNotified)
        assertFalse(unknownCalled)
        assertFalse(trustCalled)
    }
}
