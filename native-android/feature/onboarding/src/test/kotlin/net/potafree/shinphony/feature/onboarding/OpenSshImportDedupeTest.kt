package net.potafree.shinphony.feature.onboarding

import net.potafree.shinphony.core.models.server.OpenSshConfigParser
import net.potafree.shinphony.core.models.server.ServerProfile
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test

class OpenSshImportDedupeTest {
    @Test fun aliasesAreComparedCaseInsensitivelyAgainstSavedProfiles() {
        val hosts = OpenSshConfigParser.parse(
            "Host studio\n  User test\n  ProxyCommand ignored\n  IdentityFile key\nHost other\n  User test",
        )
        val existing = listOf(ServerProfile(id = "saved", name = "STUDIO", host = "studio.example", username = "test"))
        assertEquals(setOf("studio"), OpenSshConfigParser.duplicateAliases(hosts, existing))
        assertTrue(hosts.first().usesIdentityFile)
        assertEquals("ignored", hosts.first().proxyCommand)
    }

    @Test fun sharedBoundCountsUtf8BytesAndRejectsOversizeInput() {
        assertTrue(OpenSshConfigParser.isWithinInputLimit("a".repeat(256 * 1024)))
        assertFalse(OpenSshConfigParser.isWithinInputLimit("a".repeat(256 * 1024 + 1)))
        assertFalse(OpenSshConfigParser.isWithinInputLimit("中".repeat(90_000)))
        assertTrue(OpenSshConfigParser.parse("Host studio\nUser test\n" + "#".repeat(256 * 1024)).isEmpty())
    }
}
