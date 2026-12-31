package net.potafree.shinphony.platform.storage

import android.content.Context
import android.os.Build
import android.security.keystore.KeyGenParameterSpec
import android.security.keystore.KeyInfo
import android.security.keystore.KeyPermanentlyInvalidatedException
import android.security.keystore.KeyProperties
import android.security.keystore.StrongBoxUnavailableException
import android.security.keystore.UserNotAuthenticatedException
import android.util.Base64
import androidx.biometric.BiometricManager
import androidx.biometric.BiometricPrompt
import androidx.core.content.ContextCompat
import androidx.datastore.core.DataStore
import androidx.datastore.preferences.core.PreferenceDataStoreFactory
import androidx.datastore.preferences.core.Preferences
import androidx.datastore.preferences.core.edit
import androidx.datastore.preferences.core.stringPreferencesKey
import androidx.fragment.app.FragmentActivity
import com.google.crypto.tink.Aead
import com.google.crypto.tink.KeyTemplates
import com.google.crypto.tink.RegistryConfiguration
import com.google.crypto.tink.aead.AeadConfig
import com.google.crypto.tink.integration.android.AndroidKeysetManager
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.flow.Flow
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.distinctUntilChanged
import kotlinx.coroutines.flow.first
import kotlinx.coroutines.flow.map
import kotlinx.coroutines.suspendCancellableCoroutine
import kotlinx.coroutines.sync.Mutex
import kotlinx.coroutines.sync.withLock
import kotlinx.coroutines.withContext
import net.potafree.shinphony.core.auth.BiometricAuthenticator
import net.potafree.shinphony.core.auth.DeviceKeyError
import net.potafree.shinphony.core.auth.DeviceKeyInfo
import net.potafree.shinphony.core.auth.DeviceKeyProvider
import net.potafree.shinphony.core.auth.DeviceKeyResult
import net.potafree.shinphony.core.auth.ForegroundAwaiter
import net.potafree.shinphony.core.auth.PromptResult
import net.potafree.shinphony.core.auth.SshKeyCodec
import net.potafree.shinphony.core.models.server.HardwareKeyPolicy
import net.potafree.shinphony.core.store.KeyValueStore
import net.potafree.shinphony.core.store.SecretVault
import java.io.File
import java.security.GeneralSecurityException
import java.security.KeyFactory
import java.security.KeyPairGenerator
import java.security.KeyStore
import java.security.PrivateKey
import java.security.ProviderException
import java.security.Signature
import java.security.interfaces.ECPublicKey
import java.security.spec.ECGenParameterSpec
import java.util.concurrent.ConcurrentHashMap
import kotlin.coroutines.resume

class DataStoreKeyValueStore(
    private val dataStore: DataStore<Preferences>,
) : KeyValueStore {

    override suspend fun getString(key: String): String? =
        dataStore.data.first()[stringPreferencesKey(key)]

    override suspend fun setString(key: String, value: String) {
        dataStore.edit { prefs ->
            prefs[stringPreferencesKey(key)] = value
        }
    }

    override suspend fun remove(key: String) {
        dataStore.edit { prefs ->
            prefs.remove(stringPreferencesKey(key))
        }
    }

    override suspend fun allKeys(): Set<String> =
        dataStore.data.first().asMap().keys.map { it.name }.toSet()

    override suspend fun clear() {
        dataStore.edit { prefs -> prefs.clear() }
    }

    override fun observeString(key: String): Flow<String?> {
        val prefKey = stringPreferencesKey(key)
        return dataStore.data.map { it[prefKey] }.distinctUntilChanged()
    }

    override fun observeKeys(): Flow<Set<String>> =
        dataStore.data.map { prefs -> prefs.asMap().keys.map { it.name }.toSet() }.distinctUntilChanged()

    companion object {
        fun create(
            file: File,
            scope: CoroutineScope = CoroutineScope(Dispatchers.IO + SupervisorJob()),
        ): DataStoreKeyValueStore {
            file.parentFile?.mkdirs()
            val ds = PreferenceDataStoreFactory.create(
                scope = scope,
                produceFile = { file },
            )
            return DataStoreKeyValueStore(ds)
        }

        fun create(
            context: Context,
            name: String = "shinphony_prefs",
            scope: CoroutineScope = CoroutineScope(Dispatchers.IO + SupervisorJob()),
        ): DataStoreKeyValueStore {
            val file = File(context.applicationContext.filesDir, "datastore/$name.preferences_pb")
            return create(file, scope)
        }
    }
}

class TinkSecretVault(
    private val dataStore: DataStore<Preferences>,
    private val aeadProvider: suspend () -> Aead,
) : SecretVault {
    private val initMutex = Mutex()
    @Volatile
    private var cachedAead: Aead? = null

    private suspend fun aead(): Aead {
        cachedAead?.let { return it }
        return initMutex.withLock {
            cachedAead?.let { return@withLock it }
            aeadProvider().also { cachedAead = it }
        }
    }

    override suspend fun putSecret(key: String, value: ByteArray) {
        val ciphertext = aead().encrypt(value, key.toByteArray(Charsets.UTF_8))
        val encoded = Base64.encodeToString(ciphertext, Base64.NO_WRAP)
        dataStore.edit { prefs ->
            prefs[stringPreferencesKey(key)] = encoded
        }
    }

    override suspend fun getSecret(key: String): ByteArray? {
        val encoded = dataStore.data.first()[stringPreferencesKey(key)] ?: return null
        val ciphertext = Base64.decode(encoded, Base64.NO_WRAP)
        return aead().decrypt(ciphertext, key.toByteArray(Charsets.UTF_8))
    }

    override suspend fun removeSecret(key: String) {
        dataStore.edit { prefs ->
            prefs.remove(stringPreferencesKey(key))
        }
    }

    override suspend fun hasSecret(key: String): Boolean =
        dataStore.data.first().contains(stringPreferencesKey(key))

    override suspend fun clearAll() {
        dataStore.edit { prefs -> prefs.clear() }
    }

    companion object {
        const val DEFAULT_MASTER_KEY_URI: String = "android-keystore://shinphony_tink_master_key"

        @Volatile
        private var tinkRegistered: Boolean = false
        private val registerLock = Any()

        private fun ensureTinkRegistered() {
            if (tinkRegistered) return
            synchronized(registerLock) {
                if (!tinkRegistered) {
                    AeadConfig.register()
                    tinkRegistered = true
                }
            }
        }

        fun createWithAead(
            dataStore: DataStore<Preferences>,
            aead: Aead,
        ): TinkSecretVault {
            ensureTinkRegistered()
            return TinkSecretVault(dataStore) { aead }
        }

        fun create(
            context: Context,
            dataStoreFile: File? = null,
            dataStoreName: String = "shinphony_secrets",
            keysetName: String = "shinphony_tink_keyset",
            keysetPrefName: String = "shinphony_tink_keyset_prefs",
            masterKeyUri: String = DEFAULT_MASTER_KEY_URI,
            scope: CoroutineScope = CoroutineScope(Dispatchers.IO + SupervisorJob()),
        ): TinkSecretVault {
            val appContext = context.applicationContext
            val targetFile = dataStoreFile ?: File(appContext.filesDir, "datastore/$dataStoreName.preferences_pb")
            targetFile.parentFile?.mkdirs()
            val dataStore = PreferenceDataStoreFactory.create(
                scope = scope,
                produceFile = { targetFile },
            )
            return TinkSecretVault(dataStore) {
                withContext(Dispatchers.IO) {
                    ensureTinkRegistered()
                    val handle = AndroidKeysetManager.Builder()
                        .withKeyTemplate(KeyTemplates.get("AES256_GCM"))
                        .withSharedPref(appContext, keysetName, keysetPrefName)
                        .withMasterKeyUri(masterKeyUri)
                        .build()
                        .keysetHandle
                    handle.getPrimitive(RegistryConfiguration.get(), Aead::class.java)
                }
            }
        }
    }
}

class AndroidKeystoreDeviceKeyProvider(
    private val metadataStore: KeyValueStore? = null,
) : DeviceKeyProvider {
    private val mutex = Mutex()
    private val memoryCache = ConcurrentHashMap<String, DeviceKeyInfo>()

    override suspend fun ensureKey(
        alias: String,
        policy: HardwareKeyPolicy,
        requireBiometricAuth: Boolean,
        burstWindowSeconds: Int,
        comment: String,
    ): DeviceKeyResult<DeviceKeyInfo> = mutex.withLock {
        withContext(Dispatchers.IO) {
            try {
                val ks = loadKeyStore()
                if (ks.containsAlias(alias)) {
                    val existing = readPublicKeyInfoFromKeyStore(ks, alias, policy, comment)
                    if (existing != null) {
                        cacheInfo(existing)
                        return@withContext DeviceKeyResult.Success(existing)
                    }
                }

                val isStrongBox = generateKeyWithFallback(
                    alias = alias,
                    policy = policy,
                    requireBiometricAuth = requireBiometricAuth,
                    burstWindowSeconds = burstWindowSeconds,
                )

                val reloaded = loadKeyStore()
                val info = readPublicKeyInfoFromKeyStore(reloaded, alias, policy, comment, isStrongBox)
                    ?: return@withContext DeviceKeyResult.Error(
                        DeviceKeyError.HardwareFailure("Generated key missing from AndroidKeyStore: $alias"),
                    )
                cacheInfo(info)
                DeviceKeyResult.Success(info)
            } catch (e: KeyPermanentlyInvalidatedException) {
                DeviceKeyResult.Error(DeviceKeyError.KeyPermanentlyInvalidated(alias))
            } catch (e: UserNotAuthenticatedException) {
                DeviceKeyResult.Error(DeviceKeyError.AuthenticationRequired(alias))
            } catch (e: GeneralSecurityException) {
                DeviceKeyResult.Error(DeviceKeyError.HardwareFailure("Keystore error: ${e.message}", e))
            } catch (e: ProviderException) {
                DeviceKeyResult.Error(DeviceKeyError.HardwareFailure("Keystore provider error: ${e.message}", e))
            }
        }
    }

    override suspend fun publicKeyInfo(alias: String): DeviceKeyResult<DeviceKeyInfo> {
        memoryCache[alias]?.let { return DeviceKeyResult.Success(it) }
        readCachedInfo(alias)?.let {
            memoryCache[alias] = it
            return DeviceKeyResult.Success(it)
        }
        return withContext(Dispatchers.IO) {
            try {
                val ks = loadKeyStore()
                if (!ks.containsAlias(alias)) {
                    return@withContext DeviceKeyResult.Error(DeviceKeyError.KeyNotFound(alias))
                }
                val info = readPublicKeyInfoFromKeyStore(ks, alias, HardwareKeyPolicy.BIOMETRIC_BURST, "")
                    ?: return@withContext DeviceKeyResult.Error(DeviceKeyError.KeyNotFound(alias))
                cacheInfo(info)
                DeviceKeyResult.Success(info)
            } catch (e: GeneralSecurityException) {
                DeviceKeyResult.Error(DeviceKeyError.HardwareFailure("Failed reading public key: ${e.message}", e))
            }
        }
    }

    override suspend fun sign(alias: String, payload: ByteArray): DeviceKeyResult<ByteArray> =
        withContext(Dispatchers.IO) {
            try {
                val ks = loadKeyStore()
                val privateKey = ks.getKey(alias, null) as? PrivateKey
                    ?: return@withContext DeviceKeyResult.Error(DeviceKeyError.KeyNotFound(alias))
                val signature = Signature.getInstance("SHA256withECDSA")
                signature.initSign(privateKey)
                signature.update(payload)
                val der = signature.sign()
                DeviceKeyResult.Success(SshKeyCodec.derSignatureToRfc5656(der))
            } catch (e: KeyPermanentlyInvalidatedException) {
                DeviceKeyResult.Error(DeviceKeyError.KeyPermanentlyInvalidated(alias))
            } catch (e: UserNotAuthenticatedException) {
                DeviceKeyResult.Error(DeviceKeyError.AuthenticationRequired(alias))
            } catch (e: GeneralSecurityException) {
                DeviceKeyResult.Error(DeviceKeyError.HardwareFailure("ECDSA sign failed: ${e.message}", e))
            } catch (e: ProviderException) {
                DeviceKeyResult.Error(DeviceKeyError.HardwareFailure("Keystore sign failed: ${e.message}", e))
            }
        }

    override suspend fun deleteKey(alias: String): Boolean = mutex.withLock {
        memoryCache.remove(alias)
        metadataStore?.remove(metaKey(alias))
        withContext(Dispatchers.IO) {
            runCatching {
                val ks = loadKeyStore()
                if (ks.containsAlias(alias)) {
                    ks.deleteEntry(alias)
                    true
                } else {
                    false
                }
            }.getOrDefault(false)
        }
    }

    override suspend fun isHardwareBacked(alias: String): Boolean = withContext(Dispatchers.IO) {
        runCatching {
            val ks = loadKeyStore()
            val privateKey = ks.getKey(alias, null) as? PrivateKey ?: return@runCatching false
            isKeyHardwareBacked(privateKey)
        }.getOrDefault(false)
    }

    override suspend fun listKeyAliases(): List<String> {
        val aliases = LinkedHashSet<String>()
        aliases.addAll(memoryCache.keys)
        metadataStore?.allKeys()?.forEach { key ->
            if (key.startsWith(META_KEY_PREFIX)) {
                val alias = key.removePrefix(META_KEY_PREFIX)
                if (alias.isNotBlank()) aliases.add(alias)
            }
        }
        withContext(Dispatchers.IO) {
            runCatching {
                val ks = loadKeyStore()
                val enumAliases = ks.aliases()
                while (enumAliases.hasMoreElements()) {
                    val candidate = enumAliases.nextElement()
                    if (candidate.startsWith(MANAGED_ALIAS_PREFIX)) {
                        aliases.add(candidate)
                    }
                }
            }
        }
        return aliases.sorted()
    }

    private fun generateKeyWithFallback(
        alias: String,
        policy: HardwareKeyPolicy,
        requireBiometricAuth: Boolean,
        burstWindowSeconds: Int,
    ): Boolean {
        return try {
            generateKey(
                alias = alias,
                policy = policy,
                requireBiometricAuth = requireBiometricAuth,
                burstWindowSeconds = burstWindowSeconds,
                strongBox = true,
            )
            true
        } catch (_: StrongBoxUnavailableException) {
            generateKey(
                alias = alias,
                policy = policy,
                requireBiometricAuth = requireBiometricAuth,
                burstWindowSeconds = burstWindowSeconds,
                strongBox = false,
            )
            false
        } catch (_: ProviderException) {
            generateKey(
                alias = alias,
                policy = policy,
                requireBiometricAuth = requireBiometricAuth,
                burstWindowSeconds = burstWindowSeconds,
                strongBox = false,
            )
            false
        } catch (_: IllegalArgumentException) {
            generateKey(
                alias = alias,
                policy = policy,
                requireBiometricAuth = requireBiometricAuth,
                burstWindowSeconds = burstWindowSeconds,
                strongBox = false,
            )
            false
        }
    }

    private fun generateKey(
        alias: String,
        policy: HardwareKeyPolicy,
        requireBiometricAuth: Boolean,
        burstWindowSeconds: Int,
        strongBox: Boolean,
    ) {
        val builder = KeyGenParameterSpec.Builder(alias, KeyProperties.PURPOSE_SIGN)
            .setAlgorithmParameterSpec(ECGenParameterSpec("secp256r1"))
            .setDigests(KeyProperties.DIGEST_SHA256)
            .setIsStrongBoxBacked(strongBox)

        val keystoreTimeoutSeconds = effectiveKeystoreAuthTimeoutSeconds(policy, burstWindowSeconds)
        if (keystoreTimeoutSeconds != null && requireBiometricAuth) {
            builder.setUserAuthenticationRequired(true)
            builder.setUserAuthenticationParameters(
                keystoreTimeoutSeconds,
                KeyProperties.AUTH_BIOMETRIC_STRONG,
            )
            builder.setInvalidatedByBiometricEnrollment(true)
        }

        val kpg = KeyPairGenerator.getInstance(KeyProperties.KEY_ALGORITHM_EC, ANDROID_KEYSTORE)
        kpg.initialize(builder.build())
        kpg.generateKeyPair()
    }

    private fun readPublicKeyInfoFromKeyStore(
        ks: KeyStore,
        alias: String,
        policy: HardwareKeyPolicy,
        comment: String,
        knownStrongBox: Boolean? = null,
    ): DeviceKeyInfo? {
        val cert = ks.getCertificate(alias) ?: return null
        val ecPub = cert.publicKey as? ECPublicKey ?: return null
        val x = ecPub.w.affineX.toByteArray()
        val y = ecPub.w.affineY.toByteArray()
        val blob = SshKeyCodec.encodeEcdsaP256PublicKeyBlob(x, y)
        val openSsh = SshKeyCodec.formatOpenSshPublicKey(x, y, comment)
        val fp = SshKeyCodec.sha256Fingerprint(blob)
        val privateKey = runCatching { ks.getKey(alias, null) as? PrivateKey }.getOrNull()
        val hardwareBacked = privateKey?.let(::isKeyHardwareBacked) ?: false
        val strongBox = knownStrongBox ?: privateKey?.let(::isKeyStrongBoxBacked) ?: false
        return DeviceKeyInfo(
            alias = alias,
            keyType = SshKeyCodec.ECDSA_P256_KEY_TYPE,
            publicKeyBlob = blob,
            openSshPublicKey = openSsh,
            fingerprintSha256 = fp,
            isHardwareBacked = hardwareBacked,
            isStrongBoxBacked = strongBox,
            policy = policy,
        )
    }

    private fun isKeyHardwareBacked(privateKey: PrivateKey): Boolean = runCatching {
        val factory = KeyFactory.getInstance(privateKey.algorithm, ANDROID_KEYSTORE)
        val keyInfo = factory.getKeySpec(privateKey, KeyInfo::class.java)
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) {
            keyInfo.securityLevel == KeyProperties.SECURITY_LEVEL_TRUSTED_ENVIRONMENT ||
                keyInfo.securityLevel == KeyProperties.SECURITY_LEVEL_STRONGBOX
        } else {
            @Suppress("DEPRECATION")
            keyInfo.isInsideSecureHardware
        }
    }.getOrDefault(false)

    private fun isKeyStrongBoxBacked(privateKey: PrivateKey): Boolean = runCatching {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.S) return@runCatching false
        val factory = KeyFactory.getInstance(privateKey.algorithm, ANDROID_KEYSTORE)
        val keyInfo = factory.getKeySpec(privateKey, KeyInfo::class.java)
        keyInfo.securityLevel == KeyProperties.SECURITY_LEVEL_STRONGBOX
    }.getOrDefault(false)

    private suspend fun cacheInfo(info: DeviceKeyInfo) {
        memoryCache[info.alias] = info
        metadataStore?.setString(metaKey(info.alias), encodeMeta(info))
    }

    private suspend fun readCachedInfo(alias: String): DeviceKeyInfo? {
        val raw = metadataStore?.getString(metaKey(alias)) ?: return null
        return decodeMeta(alias, raw)
    }

    private fun encodeMeta(info: DeviceKeyInfo): String {
        val blobB64 = Base64.encodeToString(info.publicKeyBlob, Base64.NO_WRAP)
        val openSshB64 = Base64.encodeToString(info.openSshPublicKey.toByteArray(Charsets.UTF_8), Base64.NO_WRAP)
        return listOf(
            info.keyType,
            blobB64,
            openSshB64,
            info.fingerprintSha256,
            info.isHardwareBacked.toString(),
            info.isStrongBoxBacked.toString(),
            info.policy.rawValue,
        ).joinToString("\n")
    }

    private fun decodeMeta(alias: String, raw: String): DeviceKeyInfo? {
        val parts = raw.split('\n')
        if (parts.size < 7) return null
        return runCatching {
            DeviceKeyInfo(
                alias = alias,
                keyType = parts[0],
                publicKeyBlob = Base64.decode(parts[1], Base64.NO_WRAP),
                openSshPublicKey = Base64.decode(parts[2], Base64.NO_WRAP).toString(Charsets.UTF_8),
                fingerprintSha256 = parts[3],
                isHardwareBacked = parts[4].toBoolean(),
                isStrongBoxBacked = parts[5].toBoolean(),
                policy = HardwareKeyPolicy.byName(parts[6]),
            )
        }.getOrNull()
    }

    private fun metaKey(alias: String): String = "$META_KEY_PREFIX$alias"

    private fun loadKeyStore(): KeyStore =
        KeyStore.getInstance(ANDROID_KEYSTORE).apply { load(null) }

    companion object {
        const val MAX_KEYSTORE_BURST_WINDOW_SECONDS: Int = 15
        private const val META_KEY_PREFIX: String = "shinphony.deviceKeyMeta.v1."
        private const val MANAGED_ALIAS_PREFIX: String = "se-p256:"

        fun effectiveKeystoreAuthTimeoutSeconds(
            policy: HardwareKeyPolicy,
            requestedBurstSeconds: Int,
        ): Int? = when (policy) {
            // SESSION_CACHED_TINK: never bake an OS-wide Keymaster timeout across app close;
            // CredentialGate enforces the in-process unlock window in RAM and resets on app exit.
            HardwareKeyPolicy.SESSION_CACHED_TINK -> null
            // BIOMETRIC_BURST: cap Keymaster timeout at 15s (never 3600s); CredentialGate
            // dynamically enforces 0ms (PER_SIGN) or 15s on every signWithDeviceKey call.
            HardwareKeyPolicy.BIOMETRIC_BURST -> requestedBurstSeconds.coerceIn(1, MAX_KEYSTORE_BURST_WINDOW_SECONDS)
        }

        private const val ANDROID_KEYSTORE: String = "AndroidKeyStore"
    }
}

class BiometricPromptHelper(
    private val activityProvider: () -> FragmentActivity?,
    private val titleProvider: (keyAlias: String) -> String,
    private val negativeButtonTextProvider: () -> String,
) : BiometricAuthenticator {

    constructor(
        activityProvider: () -> FragmentActivity?,
        titleProvider: (keyAlias: String) -> String,
        negativeButtonText: String,
    ) : this(
        activityProvider = activityProvider,
        titleProvider = titleProvider,
        negativeButtonTextProvider = { negativeButtonText },
    )

    override suspend fun authenticate(keyAlias: String, reason: String): PromptResult =
        withContext(Dispatchers.Main.immediate) {
            val activity = activityProvider()
                ?: return@withContext PromptResult.Error("No active FragmentActivity for biometric prompt")

            val manager = BiometricManager.from(activity)
            val canAuth = manager.canAuthenticate(BiometricManager.Authenticators.BIOMETRIC_STRONG)
            if (canAuth != BiometricManager.BIOMETRIC_SUCCESS) {
                return@withContext PromptResult.Error("Biometric strong unavailable (status=$canAuth)")
            }

            suspendCancellableCoroutine<PromptResult> { cont ->
                val executor = ContextCompat.getMainExecutor(activity)
                val callback = object : BiometricPrompt.AuthenticationCallback() {
                    override fun onAuthenticationSucceeded(result: BiometricPrompt.AuthenticationResult) {
                        if (cont.isActive) cont.resume(PromptResult.Authenticated)
                    }

                    override fun onAuthenticationError(errorCode: Int, errString: CharSequence) {
                        if (!cont.isActive) return
                        val outcome = when (errorCode) {
                            BiometricPrompt.ERROR_USER_CANCELED,
                            BiometricPrompt.ERROR_NEGATIVE_BUTTON,
                            BiometricPrompt.ERROR_CANCELED -> PromptResult.Cancelled
                            else -> PromptResult.Error("$errorCode: $errString")
                        }
                        cont.resume(outcome)
                    }

                    override fun onAuthenticationFailed() {
                        // BiometricPrompt stays open for retry until user cancels or locks out.
                    }
                }

                val prompt = BiometricPrompt(activity, executor, callback)
                val infoBuilder = BiometricPrompt.PromptInfo.Builder()
                    .setTitle(titleProvider(keyAlias))
                    .setAllowedAuthenticators(BiometricManager.Authenticators.BIOMETRIC_STRONG)
                    .setNegativeButtonText(negativeButtonTextProvider())
                if (reason.isNotBlank()) {
                    infoBuilder.setSubtitle(reason)
                }

                cont.invokeOnCancellation {
                    runCatching { prompt.cancelAuthentication() }
                }

                prompt.authenticate(infoBuilder.build())
            }
        }
}

class ActivityForegroundAwaiter(
    initialForeground: Boolean = false,
) : ForegroundAwaiter {
    private val foregroundState = MutableStateFlow(initialForeground)

    fun setForeground(isForeground: Boolean) {
        foregroundState.value = isForeground
    }

    override suspend fun awaitForeground(): Boolean {
        foregroundState.first { it }
        return true
    }
}
