package net.potafree.shinphony.native.ssh

import kotlinx.coroutines.runBlocking
import kotlinx.coroutines.withContext
import net.potafree.shinphony.core.auth.CredentialGate
import net.potafree.shinphony.core.auth.DeviceKeyError
import net.potafree.shinphony.core.auth.DeviceKeyProvider
import net.potafree.shinphony.core.auth.DeviceKeyResult
import net.potafree.shinphony.core.auth.GateOutcome
import net.potafree.shinphony.core.connect.HostKeyDecision
import net.potafree.shinphony.core.connect.SshAuthSpec
import net.potafree.shinphony.core.connect.SshClient
import net.potafree.shinphony.core.connect.SshConnectConfig
import net.potafree.shinphony.core.connect.SshDirectTcpIpChannel
import net.potafree.shinphony.core.connect.SshException
import net.potafree.shinphony.core.connect.SshExecResult
import net.potafree.shinphony.core.connect.SshHostKey
import net.potafree.shinphony.core.connect.SshSession
import net.potafree.shinphony.core.connect.SshSftpClient
import net.potafree.shinphony.core.connect.SshSftpEntry
import net.potafree.shinphony.core.connect.SshSftpFileHandle
import net.potafree.shinphony.core.connect.SshSftpOpenMode
import net.potafree.shinphony.core.connect.SshShellChannel
import net.potafree.shinphony.kit.DispatcherProvider

/**
 * Reference-counted native handle guard preventing concurrent `close()` vs in-flight JNI calls
 * from racing into a use-after-free while still waking blocked native `poll()` calls in 0 ms.
 */
private class NativeHandleGuard(
    initialHandle: Long,
    private val signalClose: ((Long) -> Unit)? = null,
    private val closeNative: (Long) -> Unit,
    private val closedError: () -> SshException,
) {
    private val lock = Any()
    private var handle: Long = initialHandle
    private var activeOps: Int = 0
    private var closing: Boolean = false

    fun peekRaw(): Long = synchronized(lock) {
        if (closing) 0L else handle
    }

    inline fun <T> withHandle(block: (Long) -> T): T {
        val ptr = acquire()
        return try {
            block(ptr)
        } finally {
            release()
        }
    }

    fun acquire(): Long = synchronized(lock) {
        if (closing || handle == 0L) throw closedError()
        activeOps += 1
        handle
    }

    fun release() {
        var toClose = 0L
        synchronized(lock) {
            activeOps = (activeOps - 1).coerceAtLeast(0)
            if (closing && activeOps == 0 && handle != 0L) {
                toClose = handle
                handle = 0L
            }
        }
        if (toClose != 0L) {
            runCatching { closeNative(toClose) }
        }
    }

    fun close() {
        var toSignal = 0L
        var toClose = 0L
        synchronized(lock) {
            if (closing) return
            closing = true
            val ptr = handle
            if (ptr != 0L) {
                if (activeOps == 0) {
                    handle = 0L
                    toClose = ptr
                } else {
                    toSignal = ptr
                }
            }
        }
        if (toSignal != 0L) {
            runCatching { signalClose?.invoke(toSignal) }
        }
        if (toClose != 0L) {
            runCatching { closeNative(toClose) }
        }
    }
}

class Libssh2SshClient(
    private val deviceKeyProvider: DeviceKeyProvider? = null,
    private val credentialGate: CredentialGate? = null,
    private val dispatchers: DispatcherProvider = DispatcherProvider(),
) : SshClient {

    override suspend fun connect(config: SshConnectConfig): SshSession = withContext(dispatchers.io) {
        val jumpSessions = mutableListOf<Libssh2SshSession>()
        try {
            var previousJumpPtr = 0L
            for (jumpConfig in config.jumpHosts) {
                val hop = connectSingleHop(jumpConfig, jumpSessionPtr = previousJumpPtr, jumpParents = emptyList())
                jumpSessions.add(hop)
                previousJumpPtr = hop.nativeHandle()
            }
            connectSingleHop(config, jumpSessionPtr = previousJumpPtr, jumpParents = jumpSessions.toList())
        } catch (t: Throwable) {
            for (hop in jumpSessions.asReversed()) {
                runCatching { hop.close() }
            }
            throw t
        }
    }

    private suspend fun connectSingleHop(
        config: SshConnectConfig,
        jumpSessionPtr: Long,
        jumpParents: List<Libssh2SshSession>,
    ): Libssh2SshSession {
        var lastHostKey: SshHostKey? = null
        val hostKeyCallback = NativeHostKeyCallback { keyType, fingerprintSha256, rawKeyBytes ->
            val hk = SshHostKey(
                host = config.host,
                port = config.port,
                keyType = keyType,
                fingerprintSha256 = fingerprintSha256,
                rawKeyBytes = rawKeyBytes,
            )
            lastHostKey = hk
            val decision = runBlocking { config.hostKeyVerifier.verify(hk) }
            decision == HostKeyDecision.ACCEPT
        }

        val handle = try {
            ShinSshNative.connectAndHandshake(
                host = config.host,
                port = config.port,
                timeoutMs = config.connectTimeoutMs,
                jumpSessionPtr = jumpSessionPtr,
                hostKeyCallback = hostKeyCallback,
            )
        } catch (ex: SshException) {
            throw ex
        } catch (ex: ShinSshNativeException) {
            throw ShinSshErrorMapper.toSshException(ex.code, ex.message, lastHostKey, ex)
        }

        try {
            authenticate(handle, config)
        } catch (t: Throwable) {
            runCatching { ShinSshNative.sessionClose(handle) }
            throw t
        }

        return Libssh2SshSession(
            serverId = config.serverId,
            initialHandle = handle,
            jumpParents = jumpParents,
            dispatchers = dispatchers,
        )
    }

    private suspend fun authenticate(handle: Long, config: SshConnectConfig) {
        try {
            when (val auth = config.auth) {
                is SshAuthSpec.Password -> {
                    val pwBytes = auth.password.toByteArray(Charsets.UTF_8)
                    try {
                        ShinSshNative.authPasswordBytes(
                            sessionPtr = handle,
                            username = config.username,
                            passwordBytes = pwBytes,
                            timeoutMs = config.connectTimeoutMs,
                        )
                    } finally {
                        pwBytes.fill(0)
                    }
                }

                is SshAuthSpec.PrivateKeyPem -> {
                    val pemBytes = auth.pem.toByteArray(Charsets.UTF_8)
                    val passBytes = auth.passphrase?.toByteArray(Charsets.UTF_8)
                    try {
                        ShinSshNative.authPrivateKeyPemBytes(
                            sessionPtr = handle,
                            username = config.username,
                            pemBytes = pemBytes,
                            passphraseBytes = passBytes,
                            timeoutMs = config.connectTimeoutMs,
                        )
                    } finally {
                        pemBytes.fill(0)
                        passBytes?.fill(0)
                    }
                }

                is SshAuthSpec.HardwareDeviceKey -> {
                    val provider = deviceKeyProvider
                        ?: throw SshException.AuthFailed("DeviceKeyProvider is required for hardware key auth")
                    val pubInfo = when (val infoRes = provider.publicKeyInfo(auth.keyAlias)) {
                        is DeviceKeyResult.Success -> infoRes.value
                        is DeviceKeyResult.Error -> throw mapDeviceKeyError(infoRes.error)
                    }
                    val signer = HardwareSigner { payload ->
                        val signature = signWithHardware(provider, auth, payload)
                        SshSignatureUnwrapper.unwrapForLibssh2(signature)
                    }
                    ShinSshNative.authHardwareKey(
                        sessionPtr = handle,
                        username = config.username,
                        publicKeyBlob = pubInfo.publicKeyBlob,
                        timeoutMs = config.connectTimeoutMs,
                        signer = signer,
                    )
                }
            }
        } catch (ex: SshException) {
            throw ex
        } catch (ex: ShinSshNativeException) {
            throw ShinSshErrorMapper.toSshException(ex.code, ex.message, cause = ex)
        }
    }

    private fun signWithHardware(
        provider: DeviceKeyProvider,
        auth: SshAuthSpec.HardwareDeviceKey,
        payload: ByteArray,
    ): ByteArray {
        val gate = credentialGate
        if (gate != null) {
            return when (
                val outcome = runBlocking {
                    gate.signWithDeviceKey(
                        deviceKeyProvider = provider,
                        keyAlias = auth.keyAlias,
                        payload = payload,
                        mode = auth.authMode,
                        reason = auth.promptReason,
                    )
                }
            ) {
                is GateOutcome.Unlocked -> outcome.value
                GateOutcome.AuthRequired -> throw SshException.AuthRequired(auth.keyAlias)
                is GateOutcome.KeyInvalidated -> throw SshException.AuthFailed("Hardware key invalidated: ${outcome.keyAlias}")
                is GateOutcome.Failed -> throw SshException.AuthFailed(outcome.reason)
            }
        }

        return when (val res = runBlocking { provider.sign(auth.keyAlias, payload) }) {
            is DeviceKeyResult.Success -> res.value
            is DeviceKeyResult.Error -> throw mapDeviceKeyError(res.error)
        }
    }

    private fun mapDeviceKeyError(error: DeviceKeyError): SshException = when (error) {
        is DeviceKeyError.AuthenticationRequired -> SshException.AuthRequired(error.alias)
        is DeviceKeyError.KeyPermanentlyInvalidated -> SshException.AuthFailed("Hardware key invalidated: ${error.alias}")
        is DeviceKeyError.KeyNotFound -> SshException.AuthFailed("Hardware key not found: ${error.alias}")
        is DeviceKeyError.HardwareFailure -> SshException.AuthFailed(error.message, error.cause)
    }
}

internal class Libssh2SshSession(
    override val serverId: String,
    initialHandle: Long,
    private val jumpParents: List<Libssh2SshSession>,
    private val dispatchers: DispatcherProvider,
) : SshSession {
    private val guard = NativeHandleGuard(
        initialHandle = initialHandle,
        signalClose = { ShinSshNative.sessionSignalClose(it) },
        closeNative = { ShinSshNative.sessionClose(it) },
        closedError = { SshException.IoError("SSH session is closed") },
    )

    internal fun nativeHandle(): Long = guard.peekRaw()

    override val isAlive: Boolean
        get() = runCatching {
            guard.withHandle { ptr -> ShinSshNative.sessionIsAlive(ptr) }
        }.getOrDefault(false)

    override suspend fun exec(command: String, stdin: ByteArray?, timeoutMs: Long): SshExecResult =
        withContext(dispatchers.io) {
            guard.withHandle { ptr ->
                mapNativeCall {
                    ShinSshNative.exec(ptr, command, stdin, timeoutMs)
                }
            }
        }

    override suspend fun openShell(cols: Int, rows: Int, term: String): SshShellChannel =
        withContext(dispatchers.io) {
            guard.withHandle { ptr ->
                val chPtr = mapNativeCall {
                    ShinSshNative.openShell(ptr, cols, rows, term, SshConnectConfig.DEFAULT_CONNECT_TIMEOUT_MS)
                }
                Libssh2ShellChannel(chPtr, dispatchers)
            }
        }

    override suspend fun openDirectTcpIp(host: String, port: Int): SshDirectTcpIpChannel =
        withContext(dispatchers.io) {
            guard.withHandle { ptr ->
                val chPtr = mapNativeCall {
                    ShinSshNative.openDirectTcpIp(ptr, host, port, SshConnectConfig.DEFAULT_CONNECT_TIMEOUT_MS)
                }
                Libssh2DirectTcpIpChannel(chPtr, dispatchers)
            }
        }

    override suspend fun openSftp(): SshSftpClient = withContext(dispatchers.io) {
        guard.withHandle { ptr ->
            val sftpPtr = mapNativeCall {
                ShinSshNative.sftpOpen(ptr, SshConnectConfig.DEFAULT_CONNECT_TIMEOUT_MS)
            }
            Libssh2SftpClient(sftpPtr, dispatchers)
        }
    }

    override fun close() {
        guard.close()
        for (parent in jumpParents.asReversed()) {
            runCatching { parent.close() }
        }
    }
}

private class Libssh2ShellChannel(
    initialHandle: Long,
    private val dispatchers: DispatcherProvider,
) : SshShellChannel {
    private val guard = NativeHandleGuard(
        initialHandle = initialHandle,
        signalClose = { ShinSshNative.channelSignalClose(it) },
        closeNative = { ShinSshNative.channelClose(it) },
        closedError = { SshException.ChannelFailed("Shell channel is closed") },
    )

    override suspend fun read(maxBytes: Int, timeoutMs: Long): ByteArray = withContext(dispatchers.io) {
        guard.withHandle { ptr ->
            mapNativeCall { ShinSshNative.channelRead(ptr, maxBytes, timeoutMs) }
        }
    }

    override suspend fun write(data: ByteArray): Int = withContext(dispatchers.io) {
        guard.withHandle { ptr ->
            mapNativeCall { ShinSshNative.channelWrite(ptr, data, DEFAULT_OP_TIMEOUT_MS) }
        }
    }

    override suspend fun resize(cols: Int, rows: Int) = withContext(dispatchers.io) {
        guard.withHandle { ptr ->
            mapNativeCall { ShinSshNative.channelResize(ptr, cols, rows, DEFAULT_OP_TIMEOUT_MS) }
        }
    }

    override suspend fun sendEof() = withContext(dispatchers.io) {
        guard.withHandle { ptr ->
            mapNativeCall { ShinSshNative.channelSendEof(ptr, DEFAULT_OP_TIMEOUT_MS) }
        }
    }

    override val isEof: Boolean
        get() = runCatching {
            guard.withHandle { ptr -> ShinSshNative.channelIsEof(ptr) }
        }.getOrDefault(true)

    override fun close() {
        guard.close()
    }

    companion object {
        private const val DEFAULT_OP_TIMEOUT_MS: Long = 15_000L
    }
}

private class Libssh2DirectTcpIpChannel(
    initialHandle: Long,
    private val dispatchers: DispatcherProvider,
) : SshDirectTcpIpChannel {
    private val guard = NativeHandleGuard(
        initialHandle = initialHandle,
        signalClose = { ShinSshNative.channelSignalClose(it) },
        closeNative = { ShinSshNative.channelClose(it) },
        closedError = { SshException.ChannelFailed("Direct-tcpip channel is closed") },
    )

    override suspend fun read(maxBytes: Int, timeoutMs: Long): ByteArray = withContext(dispatchers.io) {
        guard.withHandle { ptr ->
            mapNativeCall { ShinSshNative.channelRead(ptr, maxBytes, timeoutMs) }
        }
    }

    override suspend fun write(data: ByteArray): Int = withContext(dispatchers.io) {
        guard.withHandle { ptr ->
            mapNativeCall { ShinSshNative.channelWrite(ptr, data, DEFAULT_OP_TIMEOUT_MS) }
        }
    }

    override fun close() {
        guard.close()
    }

    companion object {
        private const val DEFAULT_OP_TIMEOUT_MS: Long = 15_000L
    }
}

internal interface SftpNativeOps {
    fun sftpStat(sftpPtr: Long, path: String, timeoutMs: Long): SshSftpEntry
    fun sftpListDir(sftpPtr: Long, path: String, timeoutMs: Long): Array<SshSftpEntry>
    fun sftpReadFile(sftpPtr: Long, path: String, timeoutMs: Long): ByteArray
    fun sftpWriteFile(sftpPtr: Long, path: String, data: ByteArray, mode: Int, timeoutMs: Long)
    fun sftpMkdir(sftpPtr: Long, path: String, mode: Int, timeoutMs: Long)
    fun sftpRemove(sftpPtr: Long, path: String, timeoutMs: Long)
    fun sftpRename(sftpPtr: Long, oldPath: String, newPath: String, timeoutMs: Long)
    fun sftpClose(sftpPtr: Long)
    fun sftpFileOpen(sftpPtr: Long, path: String, mode: Int, permissions: Int, timeoutMs: Long): Long
    fun sftpFileReadChunk(filePtr: Long, maxBytes: Int, timeoutMs: Long): ByteArray
    fun sftpFileWriteChunk(filePtr: Long, data: ByteArray, offset: Int, length: Int, timeoutMs: Long)
    fun sftpFileSignalClose(filePtr: Long)
    fun sftpFileClose(filePtr: Long)
}

internal object DefaultSftpNativeOps : SftpNativeOps {
    override fun sftpStat(sftpPtr: Long, path: String, timeoutMs: Long): SshSftpEntry =
        ShinSshNative.sftpStat(sftpPtr, path, timeoutMs)

    override fun sftpListDir(sftpPtr: Long, path: String, timeoutMs: Long): Array<SshSftpEntry> =
        ShinSshNative.sftpListDir(sftpPtr, path, timeoutMs)

    override fun sftpReadFile(sftpPtr: Long, path: String, timeoutMs: Long): ByteArray =
        ShinSshNative.sftpReadFile(sftpPtr, path, timeoutMs)

    override fun sftpWriteFile(sftpPtr: Long, path: String, data: ByteArray, mode: Int, timeoutMs: Long) =
        ShinSshNative.sftpWriteFile(sftpPtr, path, data, mode, timeoutMs)

    override fun sftpMkdir(sftpPtr: Long, path: String, mode: Int, timeoutMs: Long) =
        ShinSshNative.sftpMkdir(sftpPtr, path, mode, timeoutMs)

    override fun sftpRemove(sftpPtr: Long, path: String, timeoutMs: Long) =
        ShinSshNative.sftpRemove(sftpPtr, path, timeoutMs)

    override fun sftpRename(sftpPtr: Long, oldPath: String, newPath: String, timeoutMs: Long) =
        ShinSshNative.sftpRename(sftpPtr, oldPath, newPath, timeoutMs)

    override fun sftpClose(sftpPtr: Long) = ShinSshNative.sftpClose(sftpPtr)

    override fun sftpFileOpen(sftpPtr: Long, path: String, mode: Int, permissions: Int, timeoutMs: Long): Long =
        ShinSshNative.sftpFileOpen(sftpPtr, path, mode, permissions, timeoutMs)

    override fun sftpFileReadChunk(filePtr: Long, maxBytes: Int, timeoutMs: Long): ByteArray =
        ShinSshNative.sftpFileReadChunk(filePtr, maxBytes, timeoutMs)

    override fun sftpFileWriteChunk(filePtr: Long, data: ByteArray, offset: Int, length: Int, timeoutMs: Long) =
        ShinSshNative.sftpFileWriteChunk(filePtr, data, offset, length, timeoutMs)

    override fun sftpFileSignalClose(filePtr: Long) = ShinSshNative.sftpFileSignalClose(filePtr)

    override fun sftpFileClose(filePtr: Long) = ShinSshNative.sftpFileClose(filePtr)
}

internal class Libssh2SftpClient(
    initialHandle: Long,
    private val dispatchers: DispatcherProvider,
    private val nativeOps: SftpNativeOps = DefaultSftpNativeOps,
) : SshSftpClient {
    private val openFilesLock = Any()
    private val openFiles = java.util.Collections.newSetFromMap(java.util.IdentityHashMap<Libssh2SftpFileHandle, Boolean>())
    private val closing = java.util.concurrent.atomic.AtomicBoolean(false)

    private val guard = NativeHandleGuard(
        initialHandle = initialHandle,
        closeNative = { nativeOps.sftpClose(it) },
        closedError = { SshException.ChannelFailed("SFTP client is closed") },
    )

    override suspend fun stat(path: String): SshSftpEntry = withContext(dispatchers.io) {
        guard.withHandle { ptr ->
            mapNativeCall { nativeOps.sftpStat(ptr, path, DEFAULT_SFTP_TIMEOUT_MS) }
        }
    }

    override suspend fun listDir(path: String): List<SshSftpEntry> = withContext(dispatchers.io) {
        guard.withHandle { ptr ->
            mapNativeCall { nativeOps.sftpListDir(ptr, path, DEFAULT_SFTP_TIMEOUT_MS).toList() }
        }
    }

    override suspend fun readFile(path: String): ByteArray = withContext(dispatchers.io) {
        guard.withHandle { ptr ->
            mapNativeCall { nativeOps.sftpReadFile(ptr, path, DEFAULT_SFTP_TIMEOUT_MS) }
        }
    }

    override suspend fun writeFile(path: String, data: ByteArray, mode: Int) = withContext(dispatchers.io) {
        guard.withHandle { ptr ->
            mapNativeCall { nativeOps.sftpWriteFile(ptr, path, data, mode, DEFAULT_SFTP_TIMEOUT_MS) }
        }
    }

    override suspend fun mkdir(path: String, mode: Int) = withContext(dispatchers.io) {
        guard.withHandle { ptr ->
            mapNativeCall { nativeOps.sftpMkdir(ptr, path, mode, DEFAULT_SFTP_TIMEOUT_MS) }
        }
    }

    override suspend fun remove(path: String) = withContext(dispatchers.io) {
        guard.withHandle { ptr ->
            mapNativeCall { nativeOps.sftpRemove(ptr, path, DEFAULT_SFTP_TIMEOUT_MS) }
        }
    }

    override suspend fun rename(oldPath: String, newPath: String) = withContext(dispatchers.io) {
        guard.withHandle { ptr ->
            mapNativeCall { nativeOps.sftpRename(ptr, oldPath, newPath, DEFAULT_SFTP_TIMEOUT_MS) }
        }
    }

    override suspend fun openFile(
        path: String,
        mode: SshSftpOpenMode,
        permissions: Int,
    ): SshSftpFileHandle = withContext(dispatchers.io) {
        guard.withHandle { ptr ->
            val nativeMode = when (mode) {
                SshSftpOpenMode.READ -> NATIVE_OPEN_READ
                SshSftpOpenMode.WRITE_TRUNCATE -> NATIVE_OPEN_WRITE_TRUNCATE
            }
            val filePtr = mapNativeCall {
                nativeOps.sftpFileOpen(ptr, path, nativeMode, permissions, DEFAULT_SFTP_TIMEOUT_MS)
            }
            lateinit var handle: Libssh2SftpFileHandle
            handle = Libssh2SftpFileHandle(
                initialHandle = filePtr,
                dispatchers = dispatchers,
                nativeOps = nativeOps,
                onClosed = {
                    synchronized(openFilesLock) { openFiles.remove(handle) }
                },
            )
            val alreadyClosing = synchronized(openFilesLock) {
                if (closing.get()) {
                    true
                } else {
                    openFiles.add(handle)
                    false
                }
            }
            if (alreadyClosing) {
                handle.signalParentClosed()
            }
            handle
        }
    }

    override fun close() {
        closing.set(true)
        val snapshot = synchronized(openFilesLock) { openFiles.toList() }
        snapshot.forEach { it.signalParentClosed() }
        guard.close()
    }

    companion object {
        private const val DEFAULT_SFTP_TIMEOUT_MS: Long = 30_000L
        private const val NATIVE_OPEN_READ: Int = 0
        private const val NATIVE_OPEN_WRITE_TRUNCATE: Int = 1
    }
}

internal class Libssh2SftpFileHandle(
    initialHandle: Long,
    private val dispatchers: DispatcherProvider,
    private val nativeOps: SftpNativeOps = DefaultSftpNativeOps,
    private val onClosed: () -> Unit = {},
) : SshSftpFileHandle {
    private val parentClosed = java.util.concurrent.atomic.AtomicBoolean(false)
    private val guard = NativeHandleGuard(
        initialHandle = initialHandle,
        signalClose = { nativeOps.sftpFileSignalClose(it) },
        closeNative = { nativeOps.sftpFileClose(it) },
        closedError = { SshException.ChannelFailed("SFTP file handle is closed") },
    )

    internal fun signalParentClosed() {
        parentClosed.set(true)
        val raw = guard.peekRaw()
        if (raw != 0L) {
            runCatching { nativeOps.sftpFileSignalClose(raw) }
        }
    }

    override suspend fun readChunk(maxBytes: Int): ByteArray = withContext(dispatchers.io) {
        if (parentClosed.get()) throw SshException.ChannelFailed("SFTP client is closed")
        val clamped = maxBytes.coerceIn(1, SshSftpFileHandle.MAX_CHUNK_BYTES)
        guard.withHandle { ptr ->
            if (parentClosed.get()) throw SshException.ChannelFailed("SFTP client is closed")
            mapNativeCall { nativeOps.sftpFileReadChunk(ptr, clamped, PER_CHUNK_TIMEOUT_MS) }
        }
    }

    override suspend fun writeChunk(data: ByteArray, offset: Int, length: Int) = withContext(dispatchers.io) {
        if (parentClosed.get()) throw SshException.ChannelFailed("SFTP client is closed")
        if (length <= 0) return@withContext
        guard.withHandle { ptr ->
            var cursor = offset
            var remaining = length
            while (remaining > 0) {
                if (parentClosed.get()) throw SshException.ChannelFailed("SFTP client is closed")
                val sliceLen = minOf(remaining, SshSftpFileHandle.MAX_CHUNK_BYTES)
                mapNativeCall {
                    nativeOps.sftpFileWriteChunk(ptr, data, cursor, sliceLen, PER_CHUNK_TIMEOUT_MS)
                }
                cursor += sliceLen
                remaining -= sliceLen
            }
        }
    }

    override fun close() {
        onClosed()
        guard.close()
    }

    companion object {
        private const val PER_CHUNK_TIMEOUT_MS: Long = 30_000L
    }
}

private inline fun <T> mapNativeCall(block: () -> T): T = try {
    block()
} catch (ex: SshException) {
    throw ex
} catch (ex: ShinSshNativeException) {
    throw ShinSshErrorMapper.toSshException(ex.code, ex.message, cause = ex)
}
