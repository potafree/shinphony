package net.potafree.shinphony.core.models.server

import org.junit.jupiter.api.Assertions.assertEquals
import org.junit.jupiter.api.Assertions.assertNull
import org.junit.jupiter.api.Assertions.assertTrue
import org.junit.jupiter.api.Test

class ServerModelsTest {

    @Test
    fun platformNormalizerMatchesIosParityAndRejectsInvalidTokens() {
        assertEquals(ServerPlatform.DARWIN, ServerPlatformNormalizer.normalize("Darwin"))
        assertEquals(ServerPlatform.DARWIN, ServerPlatformNormalizer.normalize("darwin"))
        assertEquals(ServerPlatform.DARWIN, ServerPlatformNormalizer.normalize("  macOS \r\nextra line"))
        assertEquals(ServerPlatform.LINUX, ServerPlatformNormalizer.normalize("\n  Linux\n"))
        assertEquals(ServerPlatform.WINDOWS, ServerPlatformNormalizer.normalize("Windows"))
        assertEquals(ServerPlatform.WINDOWS, ServerPlatformNormalizer.normalize("MINGW64_NT-10.0"))
        assertEquals(ServerPlatform.WINDOWS, ServerPlatformNormalizer.normalize("MSYS_NT-10.0"))
        assertEquals(ServerPlatform.WINDOWS, ServerPlatformNormalizer.normalize("CYGWIN_NT-10.0"))
        assertEquals(ServerPlatform.UNKNOWN, ServerPlatformNormalizer.normalize("FreeBSD"))

        // Rejected invalid inputs
        assertNull(ServerPlatformNormalizer.normalize(null))
        assertNull(ServerPlatformNormalizer.normalize(""))
        assertNull(ServerPlatformNormalizer.normalize("   \r\n\t  "))
        assertNull(ServerPlatformNormalizer.normalize("123linux"))
        assertNull(ServerPlatformNormalizer.normalize("Linux with spaces"))
        assertNull(ServerPlatformNormalizer.normalize("Linux;rm -rf /"))
        assertNull(ServerPlatformNormalizer.normalize("A" + "b".repeat(32))) // 33 chars exceeds {0,31} after first char
        assertEquals(ServerPlatform.UNKNOWN, ServerPlatformNormalizer.normalize("A" + "b".repeat(31))) // exact 32 chars
    }

    @Test
    fun authMethodAndHardwarePolicyParseRawValuesWithSafeDefaults() {
        assertEquals(SshAuthMethod.PASSWORD, SshAuthMethod.byName("password"))
        assertEquals(SshAuthMethod.PRIVATE_KEY, SshAuthMethod.byName("privateKey"))
        assertEquals(SshAuthMethod.DEVICE_KEY, SshAuthMethod.byName("deviceKey"))
        assertEquals(SshAuthMethod.PRIVATE_KEY, SshAuthMethod.byName("sshKey"))
        assertEquals(SshAuthMethod.PASSWORD, SshAuthMethod.byName(null))
        assertEquals(SshAuthMethod.PASSWORD, SshAuthMethod.byName("bogus"))

        assertEquals(HardwareKeyPolicy.BIOMETRIC_BURST, HardwareKeyPolicy.byName("biometricBurst"))
        assertEquals(HardwareKeyPolicy.SESSION_CACHED_TINK, HardwareKeyPolicy.byName("sessionCachedTink"))
        assertEquals(HardwareKeyPolicy.BIOMETRIC_BURST, HardwareKeyPolicy.byName(null))
    }

    @Test
    fun serverProfileNormalizesFieldsClampsPortAndFormatsAddress() {
        val raw = ServerProfile(
            id = "srv-1",
            name = "  Build Box  ",
            host = "  203.0.113.10  ",
            port = 70000,
            username = "  builder  ",
            authMethod = SshAuthMethod.DEVICE_KEY,
            identityKeyId = "key-1",
            hardwareKeyPolicy = HardwareKeyPolicy.BIOMETRIC_BURST,
            workspacePath = "   ",
            jumpChain = listOf(
                SshJumpHost(id = "j1", name = "  ", host = "  198.51.100.2  ", port = 0, username = "  "),
                SshJumpHost(id = "j2", host = "   "),
            ),
            tmuxPrefix = "  ",
        )
        val norm = raw.normalized()
        assertEquals("Build Box", norm.name)
        assertEquals("203.0.113.10", norm.host)
        assertEquals(65535, norm.port)
        assertEquals("builder", norm.username)
        assertNull(norm.workspacePath)
        assertNull(norm.tmuxPrefix)
        assertEquals(1, norm.jumpChain.size)
        assertEquals("198.51.100.2", norm.jumpChain[0].host)
        assertEquals(1, norm.jumpChain[0].port)
        assertNull(norm.jumpChain[0].name)
        assertNull(norm.jumpChain[0].username)
        assertEquals("builder@203.0.113.10:65535", norm.address)

        val defaultPort = norm.copy(port = 22)
        assertEquals("builder@203.0.113.10", defaultPort.address)

        val ipv6 = norm.copy(host = "2001:db8::1", port = 2222)
        assertEquals("builder@[2001:db8::1]:2222", ipv6.address)
    }

    @Test
    fun knownHostCanonicalKeyNormalizesHostCaseAndPort() {
        assertEquals("buildbox:22", KnownHostEntry.canonicalKey("  BuildBox  ", 22))
        assertEquals("203.0.113.42:2222", KnownHostEntry.canonicalKey("203.0.113.42", 2222))
        assertEquals("[2001:db8::1]:22", KnownHostEntry.canonicalKey("2001:DB8::1", 22))
        val entry = KnownHostEntry(
            host = "BuildBox",
            port = 22,
            keyType = "ecdsa-sha2-nistp256",
            fingerprintSha256 = "SHA256:abc123",
            trustedAtIso = "2026-12-28T00:00:00Z",
        )
        assertEquals("buildbox:22", entry.canonicalHostKey)
        assertTrue(HostKeyTrustResult.MATCHED is HostKeyTrustResult)
        assertTrue(HostKeyTrustResult.UNKNOWN is HostKeyTrustResult)
    }
}
