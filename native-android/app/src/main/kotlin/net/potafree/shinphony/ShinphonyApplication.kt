package net.potafree.shinphony

import android.app.Application
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.launch
import net.potafree.shinphony.app.ShinphonyAppCoordinator
import net.potafree.shinphony.core.auth.AuthMode
import net.potafree.shinphony.core.auth.BiometricAuthenticator
import net.potafree.shinphony.core.auth.CredentialGate
import net.potafree.shinphony.core.auth.PromptResult
import net.potafree.shinphony.core.connect.HostKeyDecision
import net.potafree.shinphony.core.connect.ServiceLease
import net.potafree.shinphony.core.connect.ServiceLeasePool
import net.potafree.shinphony.core.connect.SshAuthSpec
import net.potafree.shinphony.core.connect.SshConnectConfig
import net.potafree.shinphony.core.connect.TofuHostKeyVerifier
import net.potafree.shinphony.core.models.server.HardwareKeyPolicy
import net.potafree.shinphony.core.models.server.SshAuthMethod
import net.potafree.shinphony.core.store.KnownHostStore
import net.potafree.shinphony.core.store.PushRelayBindingRepository
import net.potafree.shinphony.core.store.RelayOfflineInventoryRepository
import net.potafree.shinphony.core.store.ServerPlatformStore
import net.potafree.shinphony.core.store.ServerRepository
import net.potafree.shinphony.feature.settings.AppSettingsStore
import net.potafree.shinphony.m4a.AndroidLocalTransferFileIo
import net.potafree.shinphony.m4a.AppFilesGitBridge
import net.potafree.shinphony.m4a.AppPushBridge
import net.potafree.shinphony.m4a.SftpTransferJobRunner
import net.potafree.shinphony.m4b.AppLocaleManager
import net.potafree.shinphony.native.ssh.Libssh2SshClient
import net.potafree.shinphony.native.markdown.NativeMarkdownRuntime
import net.potafree.shinphony.platform.network.UserInitiatedTransferScheduler
import net.potafree.shinphony.platform.push.PushRelayHttpClient
import net.potafree.shinphony.platform.storage.AndroidKeystoreDeviceKeyProvider
import net.potafree.shinphony.platform.storage.DataStoreKeyValueStore
import net.potafree.shinphony.platform.storage.TinkSecretVault

/**
 * Process-wide singleton owner for Shinphony's DataStore, Tink vault, background push bridge,
 * and background UIDT transfer runner. Ensures:
 * - Only ONE DataStore instance ever opens each `.preferences_pb` file per process.
 * - Cold-start FCM messages (`ShinphonyFirebaseMessagingService`) and User-Initiated Data
 *   Transfer jobs (`UserInitiatedTransferJobService`) always have live hooks even when
 *   [MainActivity] is not running or has been destroyed.
 */
class ShinphonyApplication : Application() {

    val appScope: CoroutineScope = CoroutineScope(SupervisorJob() + Dispatchers.IO)

    val keyValueStore: DataStoreKeyValueStore by lazy {
        DataStoreKeyValueStore.create(applicationContext, scope = appScope)
    }

    val secretVault: TinkSecretVault by lazy {
        TinkSecretVault.create(applicationContext, scope = appScope)
    }

    val deviceKeyProvider: AndroidKeystoreDeviceKeyProvider by lazy {
        AndroidKeystoreDeviceKeyProvider(metadataStore = keyValueStore)
    }

    val silentCredentialGate: CredentialGate by lazy {
        CredentialGate(
            authenticator = BiometricAuthenticator { _, _ ->
                PromptResult.Error("Interactive biometric prompt unavailable in background")
            },
        )
    }

    val backgroundSshClient: Libssh2SshClient by lazy {
        Libssh2SshClient(
            deviceKeyProvider = deviceKeyProvider,
            credentialGate = silentCredentialGate,
        )
    }

    val backgroundLeasePool: ServiceLeasePool by lazy {
        ServiceLeasePool(backgroundSshClient)
    }

    val uidtScheduler: UserInitiatedTransferScheduler by lazy {
        UserInitiatedTransferScheduler(applicationContext)
    }

    val pushRelayBindingRepository: PushRelayBindingRepository by lazy {
        PushRelayBindingRepository(keyValueStore)
    }

    val relayOfflineInventoryRepository: RelayOfflineInventoryRepository by lazy {
        RelayOfflineInventoryRepository(keyValueStore)
    }

    val pushRelayHttpClient: PushRelayHttpClient by lazy {
        PushRelayHttpClient()
    }

    val appPushBridge: AppPushBridge by lazy {
        AppPushBridge(
            context = applicationContext,
            keyValueStore = keyValueStore,
            secretVault = secretVault,
            scope = appScope,
            relayBindingRepo = pushRelayBindingRepository,
            offlineInventoryRepo = relayOfflineInventoryRepository,
            relayHttpClient = pushRelayHttpClient,
        )
    }

    override fun onCreate() {
        super.onCreate()
        NativeMarkdownRuntime.install()
        installProcessHooks()
        appScope.launch {
            runCatching {
                val persisted = AppSettingsStore(keyValueStore).load()
                appPushBridge.previewMode = persisted.notificationPreviewMode
                appPushBridge.privateMode = persisted.pushPrivateMode
                if (persisted.languageTag != null || AppLocaleManager.readPersistedLanguageTag(applicationContext) != null) {
                    AppLocaleManager.applyLanguageTag(applicationContext, persisted.languageTag)
                }
            }
            runCatching { appPushBridge.start() }
            runCatching {
                if (pushRelayBindingRepository.load() != null) {
                    appPushBridge.syncOfflineInventory()
                }
            }
        }
    }

    fun installProcessHooks() {
        appPushBridge.installServiceHooks()
        AppFilesGitBridge.installUidtHooks(
            context = applicationContext,
            runner = SftpTransferJobRunner(
                leaseAcquirer = ::acquireBackgroundTransferLease,
                localFileIo = AndroidLocalTransferFileIo(applicationContext),
                ioDispatcher = Dispatchers.IO,
            ),
        )
    }

    suspend fun acquireBackgroundTransferLease(serverId: String): ServiceLease {
        val knownHostStore = KnownHostStore(keyValueStore)
        val repository = ServerRepository(
            store = keyValueStore,
            platformStore = ServerPlatformStore(keyValueStore),
            knownHostStore = knownHostStore,
        )
        val server = repository.get(serverId)
            ?: throw IllegalStateException("Server not found for transfer: $serverId")

        // Background transfers reject unknown or mismatched host keys strictly (never blind-accept).
        val verifier = TofuHostKeyVerifier(
            lookup = { host, port, keyType, fingerprint ->
                knownHostStore.verify(host, port, keyType, fingerprint)
            },
            onTrust = { _ -> Unit },
            onUnknown = { HostKeyDecision.REJECT },
            onMismatch = { _, _ -> Unit },
        )

        val auth = resolveSilentAuthSpec(
            serverId = server.id,
            authMethod = server.authMethod,
            identityKeyId = server.identityKeyId,
            hardwareKeyPolicy = server.hardwareKeyPolicy,
        )
        val jumpConfigs = server.jumpChain.map { jump ->
            val linked = jump.linkedServerId?.let { repository.get(it) }
            val jumpServerId = linked?.id ?: jump.id
            val jumpAuth = resolveSilentAuthSpec(
                serverId = if (jump.inheritIdentity && linked == null) server.id else jumpServerId,
                authMethod = linked?.authMethod ?: jump.authMethod ?: server.authMethod,
                identityKeyId = linked?.identityKeyId ?: jump.identityKeyId ?: server.identityKeyId,
                hardwareKeyPolicy = linked?.hardwareKeyPolicy ?: server.hardwareKeyPolicy,
            )
            SshConnectConfig(
                serverId = jumpServerId,
                host = linked?.host ?: jump.host,
                port = linked?.port ?: jump.port,
                username = linked?.username ?: jump.username ?: server.username,
                auth = jumpAuth,
                hostKeyVerifier = verifier,
            )
        }
        val config = SshConnectConfig(
            serverId = server.id,
            host = server.host,
            port = server.port,
            username = server.username,
            auth = auth,
            jumpHosts = jumpConfigs,
            hostKeyVerifier = verifier,
        )
        return backgroundLeasePool.acquire(config)
    }

    private suspend fun resolveSilentAuthSpec(
        serverId: String,
        authMethod: SshAuthMethod,
        identityKeyId: String?,
        hardwareKeyPolicy: HardwareKeyPolicy,
    ): SshAuthSpec = when (authMethod) {
        SshAuthMethod.PASSWORD -> SshAuthSpec.Password(
            password = secretVault.getSecretString(ShinphonyAppCoordinator.passwordSecretKey(serverId)).orEmpty(),
        )
        SshAuthMethod.PRIVATE_KEY -> SshAuthSpec.PrivateKeyPem(
            pem = secretVault.getSecretString(ShinphonyAppCoordinator.privateKeySecretKey(serverId)).orEmpty(),
            passphrase = secretVault.getSecretString(ShinphonyAppCoordinator.passphraseSecretKey(serverId)),
        )
        SshAuthMethod.DEVICE_KEY -> SshAuthSpec.HardwareDeviceKey(
            keyAlias = identityKeyId ?: "se-p256:$serverId",
            policy = hardwareKeyPolicy,
            authMode = AuthMode.SILENT,
        )
    }
}
