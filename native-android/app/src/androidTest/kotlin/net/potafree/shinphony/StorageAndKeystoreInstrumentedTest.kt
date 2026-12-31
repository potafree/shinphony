package net.potafree.shinphony

import androidx.test.ext.junit.runners.AndroidJUnit4
import androidx.test.platform.app.InstrumentationRegistry
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.cancel
import kotlinx.coroutines.runBlocking
import net.potafree.shinphony.core.auth.DeviceKeyResult
import net.potafree.shinphony.core.auth.SshKeyCodec
import net.potafree.shinphony.core.models.server.HardwareKeyPolicy
import net.potafree.shinphony.core.models.server.HostKeyTrustResult
import net.potafree.shinphony.core.models.server.KnownHostEntry
import net.potafree.shinphony.core.models.server.ServerPlatform
import net.potafree.shinphony.core.models.server.ServerProfile
import net.potafree.shinphony.core.store.KnownHostStore
import net.potafree.shinphony.core.store.ServerPlatformStore
import net.potafree.shinphony.core.store.ServerRepository
import net.potafree.shinphony.platform.storage.AndroidKeystoreDeviceKeyProvider
import net.potafree.shinphony.platform.storage.DataStoreKeyValueStore
import net.potafree.shinphony.platform.storage.TinkSecretVault
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test
import org.junit.runner.RunWith
import java.io.File
import java.security.KeyStore
import java.security.Signature
import java.util.UUID

@RunWith(AndroidJUnit4::class)
class StorageAndKeystoreInstrumentedTest {

    @Test
    fun dataStoreServerRepositoryEnforcesM35InvalidationOnDevice() = runBlocking {
        val context = InstrumentationRegistry.getInstrumentation().targetContext
        val suffix = UUID.randomUUID().toString()
        val file = File(context.filesDir, "datastore/test_kv_$suffix.preferences_pb")
        val scope = CoroutineScope(Dispatchers.IO + SupervisorJob())
        try {
            val kv = DataStoreKeyValueStore.create(file, scope)
            val platformStore = ServerPlatformStore(kv)
            val knownHostStore = KnownHostStore(kv)
            val repo = ServerRepository(kv, platformStore = platformStore, knownHostStore = knownHostStore)

            val profile = ServerProfile(
                id = "dev-srv-1",
                name = "Device Test Server",
                host = "203.0.113.50",
                port = 22,
                username = "tester",
            )
            repo.add(profile)
            platformStore.record("dev-srv-1", "Darwin")
            knownHostStore.trust(
                KnownHostEntry("203.0.113.50", 22, "ecdsa-sha2-nistp256", "SHA256:devicefp", "2026-12-28T00:00:00Z"),
            )
            assertEquals(ServerPlatform.DARWIN, platformStore.read("dev-srv-1"))
            assertEquals(
                HostKeyTrustResult.MATCHED,
                knownHostStore.verify("203.0.113.50", 22, "ecdsa-sha2-nistp256", "SHA256:devicefp"),
            )

            // M35: editing host invalidates cached platform and purges old host key
            repo.update(profile.copy(host = "203.0.113.51"))
            assertNull(platformStore.read("dev-srv-1"))
            assertEquals(
                HostKeyTrustResult.UNKNOWN,
                knownHostStore.verify("203.0.113.50", 22, "ecdsa-sha2-nistp256", "SHA256:devicefp"),
            )
        } finally {
            scope.cancel()
            file.delete()
        }
    }

    @Test
    fun tinkSecretVaultEncryptsDecryptsAndHidesPlaintextOnDisk() = runBlocking {
        val context = InstrumentationRegistry.getInstrumentation().targetContext
        val suffix = UUID.randomUUID().toString().replace("-", "")
        val file = File(context.filesDir, "datastore/test_secrets_$suffix.preferences_pb")
        val prefName = "shinphony_test_keyset_prefs_$suffix"
        val scope = CoroutineScope(Dispatchers.IO + SupervisorJob())
        try {
            val vault = TinkSecretVault.create(
                context = context,
                dataStoreFile = file,
                keysetName = "test_keyset_$suffix",
                keysetPrefName = prefName,
                masterKeyUri = "android-keystore://shinphony_test_master_$suffix",
                scope = scope,
            )
            val secret = "device-plaintext-secret-$suffix"
            vault.putSecretString("ssh-cred", secret)
            assertTrue(vault.hasSecret("ssh-cred"))
            assertEquals(secret, vault.getSecretString("ssh-cred"))

            // Verify raw DataStore file on disk does NOT contain plaintext secret
            assertTrue(file.isFile)
            val diskContent = file.readBytes().toString(Charsets.ISO_8859_1)
            assertFalse("Plaintext secret leaked to disk!", diskContent.contains(secret))

            vault.removeSecret("ssh-cred")
            assertFalse(vault.hasSecret("ssh-cred"))
            assertNull(vault.getSecretString("ssh-cred"))
        } finally {
            scope.cancel()
            file.delete()
            context.deleteSharedPreferences(prefName)
            runCatching {
                val ks = KeyStore.getInstance("AndroidKeyStore").apply { load(null) }
                ks.deleteEntry("shinphony_test_master_$suffix")
            }
        }
    }

    @Test
    fun androidKeystoreDeviceKeyProviderCreatesSignsRfc5656AndVerifies() = runBlocking {
        val context = InstrumentationRegistry.getInstrumentation().targetContext
        val suffix = UUID.randomUUID().toString().replace("-", "")
        val metaFile = File(context.filesDir, "datastore/test_keymeta_$suffix.preferences_pb")
        val scope = CoroutineScope(Dispatchers.IO + SupervisorJob())
        val alias = "shinphony_test_ec256_$suffix"
        val metaStore = DataStoreKeyValueStore.create(metaFile, scope)
        val provider = AndroidKeystoreDeviceKeyProvider(metadataStore = metaStore)

        try {
            val created = provider.ensureKey(
                alias = alias,
                policy = HardwareKeyPolicy.BIOMETRIC_BURST,
                requireBiometricAuth = false,
                comment = "shinphony-android-test",
            )
            assertTrue("Expected key creation success, got $created", created is DeviceKeyResult.Success)
            val info = (created as DeviceKeyResult.Success).value
            assertEquals(SshKeyCodec.ECDSA_P256_KEY_TYPE, info.keyType)
            assertTrue(info.openSshPublicKey.startsWith("ecdsa-sha2-nistp256 "))
            assertTrue(info.fingerprintSha256.startsWith("SHA256:"))
            assertEquals(104, info.publicKeyBlob.size)

            // Cached metadata read works cleanly
            val cached = provider.publicKeyInfo(alias)
            assertTrue(cached is DeviceKeyResult.Success)
            assertEquals(info.fingerprintSha256, (cached as DeviceKeyResult.Success).value.fingerprintSha256)

            // Sign challenge payload and verify RFC 5656 signature via Java Signature API
            val challenge = "shinphony-real-device-ssh-challenge-$suffix".toByteArray(Charsets.UTF_8)
            val signResult = provider.sign(alias, challenge)
            assertTrue("Expected signing success, got $signResult", signResult is DeviceKeyResult.Success)
            val rfc5656Sig = (signResult as DeviceKeyResult.Success).value

            val derSig = SshKeyCodec.rfc5656SignatureToDer(rfc5656Sig)
            val ks = KeyStore.getInstance("AndroidKeyStore").apply { load(null) }
            val cert = ks.getCertificate(alias)
            val verifier = Signature.getInstance("SHA256withECDSA")
            verifier.initVerify(cert.publicKey)
            verifier.update(challenge)
            assertTrue("ECDSA signature verification failed", verifier.verify(derSig))
        } finally {
            assertTrue(provider.deleteKey(alias))
            scope.cancel()
            metaFile.delete()
        }
    }
}
