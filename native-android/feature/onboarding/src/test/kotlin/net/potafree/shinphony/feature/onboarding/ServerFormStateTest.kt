package net.potafree.shinphony.feature.onboarding

import net.potafree.shinphony.core.models.server.ServerProfile
import net.potafree.shinphony.core.models.server.SshAuthMethod
import net.potafree.shinphony.core.models.server.SshJumpHost
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

class ServerFormStateTest {
    private val jumpHost = SshJumpHost(id = "jump-1", name = "Bastion", host = "bastion.example", port = 2222, username = "ops")

    @Test
    fun validationRejectsMissingOrInvalidFields() {
        val empty = ServerFormState(
            name = " ",
            host = "bad host/path",
            portText = "70000",
            username = "",
            authMethod = SshAuthMethod.PRIVATE_KEY,
            privateKeyPem = "",
        )
        val errors = empty.validate().map { it.field }.toSet()
        assertEquals(
            setOf(
                ServerFormField.NAME,
                ServerFormField.HOST,
                ServerFormField.PORT,
                ServerFormField.USERNAME,
                ServerFormField.PRIVATE_KEY,
            ),
            errors,
        )
        assertNull(empty.toSavedDraft())

        assertEquals(1, ServerFormState(name = "A", host = "a.example", portText = "0", username = "u").validate().size)
        assertEquals(1, ServerFormState(name = "A", host = "a.example", portText = "abc", username = "u").validate().size)
    }

    @Test
    fun endpointChangeTracksHostAndPortModificationsOnlyWhenEditing() {
        val created = ServerFormState(name = "Box", host = "box.example", portText = "22", username = "dev")
        assertFalse(created.endpointChange().requiresInvalidation)

        val original = ServerProfile(
            id = "srv-1",
            name = "Box",
            host = "box.example",
            port = 22,
            username = "dev",
            authMethod = SshAuthMethod.PASSWORD,
        )
        val loaded = ServerFormState.fromServerProfile(original, availableJumpHosts = listOf(jumpHost))
        assertFalse(loaded.endpointChange().requiresInvalidation)
        assertFalse(loaded.copy(name = "Renamed Box", host = "BOX.EXAMPLE").endpointChange().requiresInvalidation)

        val hostChanged = loaded.copy(host = "new-box.example").endpointChange()
        assertTrue(hostChanged.hostChanged)
        assertFalse(hostChanged.portChanged)
        assertTrue(hostChanged.requiresInvalidation)

        val portChanged = loaded.copy(portText = "2222").endpointChange()
        assertFalse(portChanged.hostChanged)
        assertTrue(portChanged.portChanged)
        assertTrue(portChanged.requiresInvalidation)
    }

    @Test
    fun toSavedDraftNormalizesProfileAndIncludesSelectedJumpHost() {
        val state = ServerFormState(
            name = "  Workstation  ",
            host = "  work.example  ",
            portText = "2200",
            username = "  builder  ",
            authMethod = SshAuthMethod.PASSWORD,
            password = "demo-value",
            selectedJumpHostId = "jump-1",
            availableJumpHosts = listOf(jumpHost),
        )
        val draft = state.toSavedDraft(idGenerator = { "srv-new" })
        assertNotNull(draft)
        assertEquals("srv-new", draft!!.profile.id)
        assertEquals("Workstation", draft.profile.name)
        assertEquals("work.example", draft.profile.host)
        assertEquals(2200, draft.profile.port)
        assertEquals("builder", draft.profile.username)
        assertEquals(listOf(jumpHost), draft.profile.jumpChain)
        assertEquals("demo-value", draft.password)
        assertNull(draft.privateKeyPem)
    }

    @Test
    fun fromServerProfileAndToSavedDraftPreserveMetadataJumpTailAndRedactToString() {
        val jump2 = SshJumpHost(id = "jump-2", name = "Inner Hop", host = "inner.example", port = 2201, username = "ops")
        val original = ServerProfile(
            id = "srv-meta",
            name = "Meta Box",
            host = "meta.example",
            port = 22,
            username = "dev",
            authMethod = SshAuthMethod.PRIVATE_KEY,
            identityKeyId = "key-1",
            hardwareKeyPolicy = net.potafree.shinphony.core.models.server.HardwareKeyPolicy.SESSION_CACHED_TINK,
            workspacePath = "/srv/workspace",
            jumpChain = listOf(jumpHost, jump2),
            tmuxPrefix = "C-a",
            colorTag = "slate",
        )
        val loaded = ServerFormState.fromServerProfile(original, availableJumpHosts = listOf(jumpHost))
            .copy(password = "top-secret-pw", privateKeyPem = "-----BEGIN OPENSSH PRIVATE KEY-----SECRET", passphrase = "pass-phrase-xyz")

        val stateStr = loaded.toString()
        assertFalse("ServerFormState.toString must redact password", stateStr.contains("top-secret-pw"))
        assertFalse("ServerFormState.toString must redact privateKeyPem", stateStr.contains("SECRET"))
        assertFalse("ServerFormState.toString must redact passphrase", stateStr.contains("pass-phrase-xyz"))

        val draft = loaded.toSavedDraft()!!
        val draftStr = draft.toString()
        assertFalse("SavedServerDraft.toString must redact privateKeyPem", draftStr.contains("SECRET"))
        assertFalse("SavedServerDraft.toString must redact passphrase", draftStr.contains("pass-phrase-xyz"))

        assertEquals(original.hardwareKeyPolicy, draft.profile.hardwareKeyPolicy)
        assertEquals(original.workspacePath, draft.profile.workspacePath)
        assertEquals(original.tmuxPrefix, draft.profile.tmuxPrefix)
        assertEquals(original.colorTag, draft.profile.colorTag)
        assertEquals(listOf(jumpHost, jump2), draft.profile.jumpChain)
    }
}
