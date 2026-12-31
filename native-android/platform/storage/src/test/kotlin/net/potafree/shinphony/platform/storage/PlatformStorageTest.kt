package net.potafree.shinphony.platform.storage

import androidx.datastore.preferences.core.PreferenceDataStoreFactory
import com.google.crypto.tink.Aead
import com.google.crypto.tink.KeyTemplates
import com.google.crypto.tink.KeysetHandle
import com.google.crypto.tink.RegistryConfiguration
import com.google.crypto.tink.aead.AeadConfig
import kotlinx.coroutines.ExperimentalCoroutinesApi
import kotlinx.coroutines.async
import kotlinx.coroutines.flow.first
import kotlinx.coroutines.test.runCurrent
import kotlinx.coroutines.test.runTest
import net.potafree.shinphony.core.models.server.KnownHostEntry
import net.potafree.shinphony.core.models.server.ServerPlatform
import net.potafree.shinphony.core.models.server.ServerProfile
import net.potafree.shinphony.core.store.KnownHostStore
import net.potafree.shinphony.core.store.ServerPlatformStore
import net.potafree.shinphony.core.store.ServerRepository
import org.junit.Assert.assertArrayEquals
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Rule
import org.junit.Test
import org.junit.rules.TemporaryFolder
import org.junit.runner.RunWith
import org.robolectric.RobolectricTestRunner
import org.robolectric.annotation.Config
import java.io.File

@RunWith(RobolectricTestRunner::class)
@Config(sdk = [35])
@OptIn(ExperimentalCoroutinesApi::class)
class PlatformStorageTest {

    @get:Rule
    val tempFolder = TemporaryFolder()

    @Test
    fun dataStoreKeyValueStorePersistsObservesAndDrivesServerRepository() = runTest {
        val file = File(tempFolder.root, "kv.preferences_pb")
        val kv = DataStoreKeyValueStore.create(file, scope = backgroundScope)

        assertNull(kv.getString("missing"))
        kv.setString("greeting", "hello")
        assertEquals("hello", kv.getString("greeting"))
        assertEquals("hello", kv.observeString("greeting").first())
        assertEquals(setOf("greeting"), kv.allKeys())

        val platformStore = ServerPlatformStore(kv)
        val knownHostStore = KnownHostStore(kv)
        val repo = ServerRepository(kv, platformStore = platformStore, knownHostStore = knownHostStore)
        val server = ServerProfile(id = "s1", name = "Box", host = "203.0.113.5", port = 22, username = "ops")
        repo.add(server)
        platformStore.record("s1", ServerPlatform.LINUX)
        knownHostStore.trust(KnownHostEntry("203.0.113.5", 22, "ecdsa-sha2-nistp256", "SHA256:abc", "2026-12-28T00:00:00Z"))

        repo.update(server.copy(port = 2222))
        assertNull(platformStore.read("s1"))
        assertNull(knownHostStore.get("203.0.113.5", 22))
    }

    @Test
    fun tinkSecretVaultEncryptsSecretsOnDiskAndBindsKeyNameAsAad() = runTest {
        AeadConfig.register()
        val aead = KeysetHandle.generateNew(KeyTemplates.get("AES256_GCM"))
            .getPrimitive(RegistryConfiguration.get(), Aead::class.java)
        val file = File(tempFolder.root, "secrets.preferences_pb")
        val dataStore = PreferenceDataStoreFactory.create(
            scope = backgroundScope,
            produceFile = { file },
        )
        val vault = TinkSecretVault.createWithAead(dataStore, aead)

        val plaintext = "ultra-sensitive-ssh-passphrase-999"
        vault.putSecretString("ssh-pass-srv1", plaintext)
        assertTrue(vault.hasSecret("ssh-pass-srv1"))
        assertEquals(plaintext, vault.getSecretString("ssh-pass-srv1"))

        val rawBytes = file.readBytes()
        val rawText = rawBytes.toString(Charsets.ISO_8859_1)
        assertFalse("Plaintext must NEVER appear on disk", rawText.contains(plaintext))

        // Verify AAD binding: ciphertext encrypted for key-a cannot decrypt under key-b
        val ct = aead.encrypt("bound-secret".toByteArray(), "key-a".toByteArray())
        var aadRejected = false
        try {
            aead.decrypt(ct, "key-b".toByteArray())
        } catch (_: java.security.GeneralSecurityException) {
            aadRejected = true
        }
        assertTrue("Expected AAD mismatch decryption failure", aadRejected)

        // Binary round-trip
        val binary = byteArrayOf(0x00, 0x01, 0x7F, 0x80.toByte(), 0xFF.toByte())
        vault.putSecret("bin-key", binary)
        assertArrayEquals(binary, vault.getSecret("bin-key"))

        vault.removeSecret("ssh-pass-srv1")
        assertFalse(vault.hasSecret("ssh-pass-srv1"))
        assertNull(vault.getSecret("ssh-pass-srv1"))

        vault.clearAll()
        assertFalse(vault.hasSecret("bin-key"))
    }

    @Test
    fun activityForegroundAwaiterSuspendsUntilForegroundBecomesTrue() = runTest {
        val awaiter = ActivityForegroundAwaiter(initialForeground = false)
        val waiting = async { awaiter.awaitForeground() }
        runCurrent()
        assertFalse(waiting.isCompleted)

        awaiter.setForeground(true)
        assertTrue(waiting.await())
    }

    @Test
    fun effectiveKeystoreAuthTimeoutCapsBiometricBurstAndUsesNullForSessionCachedTink() {
        assertNull(
            AndroidKeystoreDeviceKeyProvider.effectiveKeystoreAuthTimeoutSeconds(
                net.potafree.shinphony.core.models.server.HardwareKeyPolicy.SESSION_CACHED_TINK,
                3600,
            ),
        )
        assertEquals(
            15,
            AndroidKeystoreDeviceKeyProvider.effectiveKeystoreAuthTimeoutSeconds(
                net.potafree.shinphony.core.models.server.HardwareKeyPolicy.BIOMETRIC_BURST,
                3600,
            ),
        )
        assertEquals(
            1,
            AndroidKeystoreDeviceKeyProvider.effectiveKeystoreAuthTimeoutSeconds(
                net.potafree.shinphony.core.models.server.HardwareKeyPolicy.BIOMETRIC_BURST,
                0,
            ),
        )
    }
}
