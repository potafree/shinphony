package net.potafree.shinphony.native.ssh

import java.nio.charset.StandardCharsets
import net.potafree.shinphony.core.connect.SshExecResult
import net.potafree.shinphony.core.connect.SshSftpEntry

fun interface NativeHostKeyCallback {
    fun verify(keyType: String, fingerprintSha256: String, rawKeyBytes: ByteArray): Boolean
}

fun interface HardwareSigner {
    fun sign(data: ByteArray): ByteArray?
}

object ShinSshNative {
    private val loaded: Unit by lazy {
        System.loadLibrary("shin_ssh_jni")
    }

    fun ensureLoaded() {
        loaded
    }

    /**
     * Lossy UTF-8 decoder invoked from JNI for untrusted remote strings (SFTP filenames,
     * error messages, host-key algorithm names) so ART CheckJNI never aborts on 4-byte
     * emoji UTF-8 (`0xF0..0xF4`) or malformed non-UTF-8 POSIX byte sequences.
     */
    @JvmStatic
    fun decodeUtf8Lossy(bytes: ByteArray?): String {
        if (bytes == null || bytes.isEmpty()) return ""
        return String(bytes, StandardCharsets.UTF_8)
    }

    fun libssh2Version(): String {
        ensureLoaded()
        return nativeLibssh2Version()
    }

    fun openSslVersion(): String {
        ensureLoaded()
        return nativeOpenSslVersion()
    }

    fun sha256Fingerprint(keyBytes: ByteArray): String {
        ensureLoaded()
        return nativeSha256Fingerprint(keyBytes)
    }

    fun connectAndHandshake(
        host: String,
        port: Int,
        timeoutMs: Long,
        jumpSessionPtr: Long = 0L,
        hostKeyCallback: NativeHostKeyCallback,
    ): Long {
        ensureLoaded()
        return nativeConnectAndHandshake(host, port, timeoutMs, jumpSessionPtr, hostKeyCallback)
    }

    fun authPassword(sessionPtr: Long, username: String, password: String, timeoutMs: Long) {
        val bytes = password.toByteArray(Charsets.UTF_8)
        try {
            authPasswordBytes(sessionPtr, username, bytes, timeoutMs)
        } finally {
            bytes.fill(0)
        }
    }

    fun authPasswordBytes(sessionPtr: Long, username: String, passwordBytes: ByteArray, timeoutMs: Long) {
        ensureLoaded()
        nativeAuthPassword(sessionPtr, username, passwordBytes, timeoutMs)
    }

    fun authPrivateKeyPem(
        sessionPtr: Long,
        username: String,
        pem: String,
        passphrase: String?,
        timeoutMs: Long,
    ) {
        val pemBytes = pem.toByteArray(Charsets.UTF_8)
        val passBytes = passphrase?.toByteArray(Charsets.UTF_8)
        try {
            authPrivateKeyPemBytes(sessionPtr, username, pemBytes, passBytes, timeoutMs)
        } finally {
            pemBytes.fill(0)
            passBytes?.fill(0)
        }
    }

    fun authPrivateKeyPemBytes(
        sessionPtr: Long,
        username: String,
        pemBytes: ByteArray,
        passphraseBytes: ByteArray?,
        timeoutMs: Long,
    ) {
        ensureLoaded()
        nativeAuthPrivateKeyPem(sessionPtr, username, pemBytes, passphraseBytes, timeoutMs)
    }

    fun authHardwareKey(
        sessionPtr: Long,
        username: String,
        publicKeyBlob: ByteArray,
        timeoutMs: Long,
        signer: HardwareSigner,
    ) {
        ensureLoaded()
        nativeAuthHardwareKey(sessionPtr, username, publicKeyBlob, timeoutMs, signer)
    }

    fun sessionIsAlive(sessionPtr: Long): Boolean {
        if (sessionPtr == 0L) return false
        ensureLoaded()
        return nativeSessionIsAlive(sessionPtr)
    }

    fun sessionSignalClose(sessionPtr: Long) {
        if (sessionPtr == 0L) return
        ensureLoaded()
        nativeSessionSignalClose(sessionPtr)
    }

    fun sessionClose(sessionPtr: Long) {
        if (sessionPtr == 0L) return
        ensureLoaded()
        nativeSessionClose(sessionPtr)
    }

    fun exec(
        sessionPtr: Long,
        command: String,
        stdin: ByteArray?,
        timeoutMs: Long,
    ): SshExecResult {
        ensureLoaded()
        return nativeExec(sessionPtr, command, stdin, timeoutMs)
    }

    fun openShell(
        sessionPtr: Long,
        cols: Int,
        rows: Int,
        term: String,
        timeoutMs: Long,
    ): Long {
        ensureLoaded()
        return nativeOpenShell(sessionPtr, cols, rows, term, timeoutMs)
    }

    fun openDirectTcpIp(
        sessionPtr: Long,
        host: String,
        port: Int,
        timeoutMs: Long,
    ): Long {
        ensureLoaded()
        return nativeOpenDirectTcpIp(sessionPtr, host, port, timeoutMs)
    }

    fun channelRead(channelPtr: Long, maxBytes: Int, timeoutMs: Long): ByteArray {
        ensureLoaded()
        return nativeChannelRead(channelPtr, maxBytes, timeoutMs)
    }

    fun channelWrite(channelPtr: Long, data: ByteArray, timeoutMs: Long): Int {
        ensureLoaded()
        return nativeChannelWrite(channelPtr, data, timeoutMs)
    }

    fun channelResize(channelPtr: Long, cols: Int, rows: Int, timeoutMs: Long) {
        ensureLoaded()
        nativeChannelResize(channelPtr, cols, rows, timeoutMs)
    }

    fun channelSendEof(channelPtr: Long, timeoutMs: Long) {
        ensureLoaded()
        nativeChannelSendEof(channelPtr, timeoutMs)
    }

    fun channelIsEof(channelPtr: Long): Boolean {
        if (channelPtr == 0L) return true
        ensureLoaded()
        return nativeChannelIsEof(channelPtr)
    }

    fun channelSignalClose(channelPtr: Long) {
        if (channelPtr == 0L) return
        ensureLoaded()
        nativeChannelSignalClose(channelPtr)
    }

    fun channelClose(channelPtr: Long) {
        if (channelPtr == 0L) return
        ensureLoaded()
        nativeChannelClose(channelPtr)
    }

    fun sftpOpen(sessionPtr: Long, timeoutMs: Long): Long {
        ensureLoaded()
        return nativeSftpOpen(sessionPtr, timeoutMs)
    }

    fun sftpClose(sftpPtr: Long) {
        if (sftpPtr == 0L) return
        ensureLoaded()
        nativeSftpClose(sftpPtr)
    }

    fun sftpStat(sftpPtr: Long, path: String, timeoutMs: Long): SshSftpEntry {
        ensureLoaded()
        return nativeSftpStat(sftpPtr, path, timeoutMs)
    }

    fun sftpListDir(sftpPtr: Long, path: String, timeoutMs: Long): Array<SshSftpEntry> {
        ensureLoaded()
        return nativeSftpListDir(sftpPtr, path, timeoutMs)
    }

    fun sftpReadFile(sftpPtr: Long, path: String, timeoutMs: Long): ByteArray {
        ensureLoaded()
        return nativeSftpReadFile(sftpPtr, path, timeoutMs)
    }

    fun sftpWriteFile(sftpPtr: Long, path: String, data: ByteArray, mode: Int, timeoutMs: Long) {
        ensureLoaded()
        nativeSftpWriteFile(sftpPtr, path, data, mode, timeoutMs)
    }

    fun sftpMkdir(sftpPtr: Long, path: String, mode: Int, timeoutMs: Long) {
        ensureLoaded()
        nativeSftpMkdir(sftpPtr, path, mode, timeoutMs)
    }

    fun sftpRemove(sftpPtr: Long, path: String, timeoutMs: Long) {
        ensureLoaded()
        nativeSftpRemove(sftpPtr, path, timeoutMs)
    }

    fun sftpRename(sftpPtr: Long, oldPath: String, newPath: String, timeoutMs: Long) {
        ensureLoaded()
        nativeSftpRename(sftpPtr, oldPath, newPath, timeoutMs)
    }

    fun sftpFileOpen(
        sftpPtr: Long,
        path: String,
        openMode: Int,
        permissions: Int,
        timeoutMs: Long,
    ): Long {
        ensureLoaded()
        return nativeSftpFileOpen(sftpPtr, path, openMode, permissions, timeoutMs)
    }

    fun sftpFileReadChunk(filePtr: Long, maxBytes: Int, timeoutMs: Long): ByteArray {
        ensureLoaded()
        return nativeSftpFileReadChunk(filePtr, maxBytes, timeoutMs)
    }

    fun sftpFileWriteChunk(
        filePtr: Long,
        data: ByteArray,
        offset: Int,
        length: Int,
        timeoutMs: Long,
    ) {
        ensureLoaded()
        nativeSftpFileWriteChunk(filePtr, data, offset, length, timeoutMs)
    }

    fun sftpFileSignalClose(filePtr: Long) {
        if (filePtr == 0L) return
        ensureLoaded()
        nativeSftpFileSignalClose(filePtr)
    }

    fun sftpFileClose(filePtr: Long) {
        if (filePtr == 0L) return
        ensureLoaded()
        nativeSftpFileClose(filePtr)
    }

    @JvmStatic
    private external fun nativeLibssh2Version(): String

    @JvmStatic
    private external fun nativeOpenSslVersion(): String

    @JvmStatic
    private external fun nativeSha256Fingerprint(keyBytes: ByteArray): String

    @JvmStatic
    private external fun nativeConnectAndHandshake(
        host: String,
        port: Int,
        timeoutMs: Long,
        jumpSessionPtr: Long,
        hostKeyCallback: NativeHostKeyCallback,
    ): Long

    @JvmStatic
    private external fun nativeAuthPassword(
        sessionPtr: Long,
        username: String,
        passwordBytes: ByteArray,
        timeoutMs: Long,
    )

    @JvmStatic
    private external fun nativeAuthPrivateKeyPem(
        sessionPtr: Long,
        username: String,
        pemBytes: ByteArray,
        passphraseBytes: ByteArray?,
        timeoutMs: Long,
    )

    @JvmStatic
    private external fun nativeAuthHardwareKey(
        sessionPtr: Long,
        username: String,
        publicKeyBlob: ByteArray,
        timeoutMs: Long,
        signer: HardwareSigner,
    )

    @JvmStatic
    private external fun nativeSessionIsAlive(sessionPtr: Long): Boolean

    @JvmStatic
    private external fun nativeSessionSignalClose(sessionPtr: Long)

    @JvmStatic
    private external fun nativeSessionClose(sessionPtr: Long)

    @JvmStatic
    private external fun nativeExec(
        sessionPtr: Long,
        command: String,
        stdin: ByteArray?,
        timeoutMs: Long,
    ): SshExecResult

    @JvmStatic
    private external fun nativeOpenShell(
        sessionPtr: Long,
        cols: Int,
        rows: Int,
        term: String,
        timeoutMs: Long,
    ): Long

    @JvmStatic
    private external fun nativeOpenDirectTcpIp(
        sessionPtr: Long,
        host: String,
        port: Int,
        timeoutMs: Long,
    ): Long

    @JvmStatic
    private external fun nativeChannelRead(channelPtr: Long, maxBytes: Int, timeoutMs: Long): ByteArray

    @JvmStatic
    private external fun nativeChannelWrite(channelPtr: Long, data: ByteArray, timeoutMs: Long): Int

    @JvmStatic
    private external fun nativeChannelResize(channelPtr: Long, cols: Int, rows: Int, timeoutMs: Long)

    @JvmStatic
    private external fun nativeChannelSendEof(channelPtr: Long, timeoutMs: Long)

    @JvmStatic
    private external fun nativeChannelIsEof(channelPtr: Long): Boolean

    @JvmStatic
    private external fun nativeChannelSignalClose(channelPtr: Long)

    @JvmStatic
    private external fun nativeChannelClose(channelPtr: Long)

    @JvmStatic
    private external fun nativeSftpOpen(sessionPtr: Long, timeoutMs: Long): Long

    @JvmStatic
    private external fun nativeSftpClose(sftpPtr: Long)

    @JvmStatic
    private external fun nativeSftpStat(sftpPtr: Long, path: String, timeoutMs: Long): SshSftpEntry

    @JvmStatic
    private external fun nativeSftpListDir(sftpPtr: Long, path: String, timeoutMs: Long): Array<SshSftpEntry>

    @JvmStatic
    private external fun nativeSftpReadFile(sftpPtr: Long, path: String, timeoutMs: Long): ByteArray

    @JvmStatic
    private external fun nativeSftpWriteFile(
        sftpPtr: Long,
        path: String,
        data: ByteArray,
        mode: Int,
        timeoutMs: Long,
    )

    @JvmStatic
    private external fun nativeSftpMkdir(sftpPtr: Long, path: String, mode: Int, timeoutMs: Long)

    @JvmStatic
    private external fun nativeSftpRemove(sftpPtr: Long, path: String, timeoutMs: Long)

    @JvmStatic
    private external fun nativeSftpRename(
        sftpPtr: Long,
        oldPath: String,
        newPath: String,
        timeoutMs: Long,
    )

    @JvmStatic
    private external fun nativeSftpFileOpen(
        sftpPtr: Long,
        path: String,
        openMode: Int,
        permissions: Int,
        timeoutMs: Long,
    ): Long

    @JvmStatic
    private external fun nativeSftpFileReadChunk(filePtr: Long, maxBytes: Int, timeoutMs: Long): ByteArray

    @JvmStatic
    private external fun nativeSftpFileWriteChunk(
        filePtr: Long,
        data: ByteArray,
        offset: Int,
        length: Int,
        timeoutMs: Long,
    )

    @JvmStatic
    private external fun nativeSftpFileSignalClose(filePtr: Long)

    @JvmStatic
    private external fun nativeSftpFileClose(filePtr: Long)
}
