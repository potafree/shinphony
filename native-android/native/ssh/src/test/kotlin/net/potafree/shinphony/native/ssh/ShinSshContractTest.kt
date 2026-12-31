package net.potafree.shinphony.native.ssh

import kotlinx.coroutines.test.runTest
import net.potafree.shinphony.core.auth.SshKeyCodec
import net.potafree.shinphony.core.connect.SshAuthSpec
import net.potafree.shinphony.core.connect.SshException
import net.potafree.shinphony.core.connect.SshHostKey
import net.potafree.shinphony.core.connect.SshSftpEntry
import net.potafree.shinphony.core.connect.SshSftpOpenMode
import net.potafree.shinphony.kit.DispatcherProvider
import org.junit.Assert.assertArrayEquals
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Assert.fail
import org.junit.Test
import java.io.ByteArrayOutputStream
import java.io.File
import java.security.KeyPairGenerator
import java.security.Signature
import java.security.spec.ECGenParameterSpec
import java.util.concurrent.atomic.AtomicInteger

class ShinSshContractTest {
    @Test
    fun nativeErrorCodesMapToTypedSshExceptions() {
        val hostKey = SshHostKey("203.0.113.30", 22, "ssh-ed25519", "SHA256:test", byteArrayOf(1, 2))
        assertTrue(
            ShinSshErrorMapper.toSshException(ShinSshNativeErrorCode.TIMEOUT, "timed out") is SshException.ConnectTimeout,
        )
        assertTrue(
            ShinSshErrorMapper.toSshException(ShinSshNativeErrorCode.UNREACHABLE, "refused") is SshException.Unreachable,
        )
        assertTrue(
            ShinSshErrorMapper.toSshException(
                ShinSshNativeErrorCode.HOSTKEY_REJECTED,
                "rejected",
                hostKey,
            ) is SshException.HostKeyRejected,
        )
        assertTrue(
            ShinSshErrorMapper.toSshException(ShinSshNativeErrorCode.AUTH_FAILED, "bad auth") is SshException.AuthFailed,
        )
        assertTrue(
            ShinSshErrorMapper.toSshException(
                ShinSshNativeErrorCode.CHANNEL_FAILED,
                "channel failed",
            ) is SshException.ChannelFailed,
        )
        assertTrue(
            ShinSshErrorMapper.toSshException(ShinSshNativeErrorCode.IO_ERROR, "io err") is SshException.IoError,
        )
    }

    @Test
    fun signatureUnwrapperExtractsInnerMpintsFromRfc5656EnvelopeAndPreservesRawInner() {
        val kpg = KeyPairGenerator.getInstance("EC")
        kpg.initialize(ECGenParameterSpec("secp256r1"))
        val kp = kpg.generateKeyPair()
        val signer = Signature.getInstance("SHA256withECDSA").apply {
            initSign(kp.private)
            update("challenge-payload".toByteArray(Charsets.UTF_8))
        }
        val der = signer.sign()
        val fullRfc5656 = SshKeyCodec.derSignatureToRfc5656(der)
        val (r, s) = SshKeyCodec.extractRawRfc5656RS(der)

        val expectedInner = ByteArrayOutputStream().apply {
            writeMpint(this, r)
            writeMpint(this, s)
        }.toByteArray()

        // Full RFC 5656 wire signature -> unwrapped to mpint(r) || mpint(s) for libssh2_userauth_publickey
        val unwrapped = SshSignatureUnwrapper.unwrapForLibssh2(fullRfc5656)
        assertArrayEquals(expectedInner, unwrapped)

        // Already-unwrapped mpint(r) || mpint(s) passes through unchanged
        assertArrayEquals(expectedInner, SshSignatureUnwrapper.unwrapForLibssh2(expectedInner))
    }

    @Test
    fun authSpecsRedactSecretsInToStringAndLossyUtf8HandlesEmojiAndMalformedBytes() {
        val pw = SshAuthSpec.Password("ultra-secret-password")
        assertFalse(pw.toString().contains("ultra-secret-password"))
        assertTrue(pw.toString().contains("[REDACTED]"))

        val pem = SshAuthSpec.PrivateKeyPem("-----BEGIN KEY-----BODY", passphrase = "my-secret-passphrase")
        assertFalse(pem.toString().contains("BODY"))
        assertFalse(pem.toString().contains("my-secret-passphrase"))
        assertTrue(pem.toString().contains("[REDACTED]"))

        // 4-byte emoji UTF-8 + invalid POSIX filename bytes must decode lossily without throwing
        val raw = "log-\uD83D\uDE80-".toByteArray(Charsets.UTF_8) + byteArrayOf(0xFF.toByte(), 0xFE.toByte())
        val decoded = ShinSshNative.decodeUtf8Lossy(raw)
        assertTrue("Expected 4-byte emoji preserved, got $decoded", decoded.contains("\uD83D\uDE80"))
        assertTrue("Expected replacement char for invalid UTF-8 bytes, got $decoded", decoded.contains('\uFFFD'))
    }

    @Test
    fun chunkedSftpStreamingContractExposesSafeChunkSizeAndZeroHandleNoOps() {
        val defaultChunk = net.potafree.shinphony.core.connect.SshSftpFileHandle.DEFAULT_CHUNK_BYTES
        assertTrue("Chunk size should be between 64 KiB and 256 KiB, got $defaultChunk", defaultChunk in (64 * 1024)..(256 * 1024))
        // Zero-pointer close / signalClose must be safe no-ops without loading native library on JVM host.
        ShinSshNative.sftpFileSignalClose(0L)
        ShinSshNative.sftpFileClose(0L)
    }

    @Test
    fun sftpNativeSourceRefcountsSftpOwnerAndLoopsShutdownOnEagain() {
        val candidates = listOf(
            File("src/main/cpp/ssh_session.c"),
            File("native-android/native/ssh/src/main/cpp/ssh_session.c"),
        )
        val cFile = candidates.firstOrNull { it.isFile }
            ?: error("Could not locate ssh_session.c from working dir ${File(".").absolutePath}")
        val src = cFile.readText()

        val sftpStruct = Regex("""struct ShinSshSftp\s*\{[^}]*\}""").find(src)?.value
            ?: error("Missing struct ShinSshSftp")
        assertTrue("ShinSshSftp must contain atomic_int refcount", sftpStruct.contains("atomic_int refcount"))
        assertTrue("ShinSshSftp must contain atomic_int closing", sftpStruct.contains("atomic_int closing"))

        val sftpFileStruct = Regex("""struct ShinSshSftpFile\s*\{[^}]*\}""").find(src)?.value
            ?: error("Missing struct ShinSshSftpFile")
        assertTrue("ShinSshSftpFile must retain ShinSshSftp *sftp_owner", sftpFileStruct.contains("ShinSshSftp *sftp_owner"))

        assertTrue("Missing shin_ssh_sftp_retain helper", src.contains("shin_ssh_sftp_retain("))
        assertTrue("Missing shin_ssh_sftp_release helper", src.contains("shin_ssh_sftp_release("))
        val releaseFn = src.substringAfter("static void shin_ssh_sftp_release(", "")
            .substringBefore("\nvoid shin_ssh_sftp_close(")
        assertTrue("shin_ssh_sftp_release must loop libssh2_sftp_shutdown on LIBSSH2_ERROR_EAGAIN", releaseFn.contains("libssh2_sftp_shutdown") && releaseFn.contains("LIBSSH2_ERROR_EAGAIN"))
    }

    @Test
    fun outOfOrderSftpCloseWithOpenFileHandleFailsChunkIoCleanlyWithoutDoubleClose() = runTest {
        val sftpRefCount = AtomicInteger(1)
        val sftpClosing = AtomicInteger(0)
        val sftpShutdownCount = AtomicInteger(0)
        val fileSignalCount = AtomicInteger(0)
        val fileCloseCount = AtomicInteger(0)
        val fakeOps = object : SftpNativeOps {
            override fun sftpStat(sftpPtr: Long, path: String, timeoutMs: Long): SshSftpEntry =
                SshSftpEntry("a.bin", 4L, false, 0b110_100_100, 0L)

            override fun sftpListDir(sftpPtr: Long, path: String, timeoutMs: Long): Array<SshSftpEntry> = emptyArray()
            override fun sftpReadFile(sftpPtr: Long, path: String, timeoutMs: Long): ByteArray = ByteArray(0)
            override fun sftpWriteFile(sftpPtr: Long, path: String, data: ByteArray, mode: Int, timeoutMs: Long) = Unit
            override fun sftpMkdir(sftpPtr: Long, path: String, mode: Int, timeoutMs: Long) = Unit
            override fun sftpRemove(sftpPtr: Long, path: String, timeoutMs: Long) = Unit
            override fun sftpRename(sftpPtr: Long, oldPath: String, newPath: String, timeoutMs: Long) = Unit
            override fun sftpClose(sftpPtr: Long) {
                sftpClosing.set(1)
                if (sftpRefCount.decrementAndGet() == 0) {
                    sftpShutdownCount.incrementAndGet()
                }
            }

            override fun sftpFileOpen(sftpPtr: Long, path: String, mode: Int, permissions: Int, timeoutMs: Long): Long {
                if (sftpClosing.get() != 0) throw ShinSshNativeException(ShinSshNativeErrorCode.CHANNEL_FAILED, "SFTP closing")
                sftpRefCount.incrementAndGet()
                return 0x2000L
            }

            override fun sftpFileReadChunk(filePtr: Long, maxBytes: Int, timeoutMs: Long): ByteArray {
                if (sftpClosing.get() != 0) throw ShinSshNativeException(ShinSshNativeErrorCode.CHANNEL_FAILED, "SFTP closing")
                return byteArrayOf(1, 2, 3)
            }

            override fun sftpFileWriteChunk(filePtr: Long, data: ByteArray, offset: Int, length: Int, timeoutMs: Long) {
                if (sftpClosing.get() != 0) throw ShinSshNativeException(ShinSshNativeErrorCode.CHANNEL_FAILED, "SFTP closing")
            }

            override fun sftpFileSignalClose(filePtr: Long) {
                fileSignalCount.incrementAndGet()
            }

            override fun sftpFileClose(filePtr: Long) {
                fileCloseCount.incrementAndGet()
                if (sftpRefCount.decrementAndGet() == 0) {
                    sftpShutdownCount.incrementAndGet()
                }
            }
        }
        val dispatchers = DispatcherProvider(
            main = kotlinx.coroutines.Dispatchers.Unconfined,
            io = kotlinx.coroutines.Dispatchers.Unconfined,
            default = kotlinx.coroutines.Dispatchers.Unconfined,
        )
        val sftp = Libssh2SftpClient(initialHandle = 0x1000L, dispatchers = dispatchers, nativeOps = fakeOps)
        val file = sftp.openFile("/srv/big.bin", SshSftpOpenMode.READ)
        assertEquals(2, sftpRefCount.get())

        // Out-of-order close: caller closes parent SFTP before child file handle!
        sftp.close()
        assertEquals("SFTP must not shut down while file handle still holds a ref", 0, sftpShutdownCount.get())
        assertTrue("Closing SFTP should signal open child file handle", fileSignalCount.get() >= 1)

        // Subsequent read/write on child file handle must fail cleanly with ChannelFailed (never crash/UAF).
        try {
            file.readChunk(64)
            fail("Expected ChannelFailed after parent SFTP closed")
        } catch (_: SshException.ChannelFailed) {
            // Expected
        }
        try {
            file.writeChunk(byteArrayOf(1, 2), 0, 2)
            fail("Expected ChannelFailed after parent SFTP closed")
        } catch (_: SshException.ChannelFailed) {
            // Expected
        }

        // Closing file handle now releases last ref and runs shutdown exactly once; repeated close is a no-op.
        file.close()
        file.close()
        sftp.close()
        assertEquals(1, fileCloseCount.get())
        assertEquals(1, sftpShutdownCount.get())
        assertEquals(0, sftpRefCount.get())
    }

    @Test
    fun round3_p0_sftpRenameUsesPosixRenameFirstWithOpUnsupportedFallbackAndRejectsPositiveErrors() {
        val candidates = listOf(
            File("src/main/cpp/ssh_session.c"),
            File("native-android/native/ssh/src/main/cpp/ssh_session.c"),
        )
        val cFile = candidates.firstOrNull { it.isFile }
            ?: error("Could not locate ssh_session.c from working dir ${File(".").absolutePath}")
        val src = cFile.readText()

        val renameFn = src.substringAfter("int shin_ssh_sftp_rename(", "")
            .substringBefore("\nShinSshSftpFile *shin_ssh_sftp_open_file(")
        assertTrue("Missing shin_ssh_sftp_rename function body", renameFn.isNotBlank())

        val posixIdx = renameFn.indexOf("libssh2_sftp_posix_rename_ex(")
        val v3Idx = renameFn.indexOf("libssh2_sftp_rename_ex(")
        assertTrue("shin_ssh_sftp_rename MUST invoke libssh2_sftp_posix_rename_ex first for OpenSSH SFTPv3 atomic overwrite", posixIdx >= 0)
        assertTrue("shin_ssh_sftp_rename MUST keep libssh2_sftp_rename_ex fallback after posix_rename", v3Idx > posixIdx)
        assertTrue(
            "shin_ssh_sftp_rename MUST check LIBSSH2_FX_OP_UNSUPPORTED (both direct positive rc and libssh2_sftp_last_error) before falling back",
            renameFn.contains("LIBSSH2_FX_OP_UNSUPPORTED") &&
                renameFn.contains("LIBSSH2_ERROR_SFTP_PROTOCOL") &&
                renameFn.contains("libssh2_sftp_last_error("),
        )
        assertTrue(
            "shin_ssh_sftp_rename MUST treat any other positive rc > 0 as an error",
            renameFn.contains("rc > 0"),
        )
    }

    @Test
    fun round3_p0_libssh2SftpClientRenameOverwritesExistingAndFailsWhenClosed() = runTest {
        val files = linkedMapOf(
            "/srv/target.txt" to "old".toByteArray(),
            "/srv/.target.txt.shinphony-1.tmp" to "new".toByteArray(),
        )
        var renameCalls = 0
        val fakeOps = object : SftpNativeOps {
            override fun sftpStat(sftpPtr: Long, path: String, timeoutMs: Long): SshSftpEntry =
                SshSftpEntry(path, files[path]?.size?.toLong() ?: 0L, false, 0b110_100_100, 0L)

            override fun sftpListDir(sftpPtr: Long, path: String, timeoutMs: Long): Array<SshSftpEntry> = emptyArray()
            override fun sftpReadFile(sftpPtr: Long, path: String, timeoutMs: Long): ByteArray = files[path] ?: ByteArray(0)
            override fun sftpWriteFile(sftpPtr: Long, path: String, data: ByteArray, mode: Int, timeoutMs: Long) {
                files[path] = data
            }

            override fun sftpMkdir(sftpPtr: Long, path: String, mode: Int, timeoutMs: Long) = Unit
            override fun sftpRemove(sftpPtr: Long, path: String, timeoutMs: Long) {
                files.remove(path)
            }

            override fun sftpRename(sftpPtr: Long, oldPath: String, newPath: String, timeoutMs: Long) {
                renameCalls += 1
                val payload = files.remove(oldPath)
                    ?: throw ShinSshNativeException(ShinSshNativeErrorCode.CHANNEL_FAILED, "missing source")
                files[newPath] = payload
            }

            override fun sftpClose(sftpPtr: Long) = Unit
            override fun sftpFileOpen(sftpPtr: Long, path: String, mode: Int, permissions: Int, timeoutMs: Long): Long = 0L
            override fun sftpFileReadChunk(filePtr: Long, maxBytes: Int, timeoutMs: Long): ByteArray = ByteArray(0)
            override fun sftpFileWriteChunk(filePtr: Long, data: ByteArray, offset: Int, length: Int, timeoutMs: Long) = Unit
            override fun sftpFileSignalClose(filePtr: Long) = Unit
            override fun sftpFileClose(filePtr: Long) = Unit
        }
        val dispatchers = DispatcherProvider(
            main = kotlinx.coroutines.Dispatchers.Unconfined,
            io = kotlinx.coroutines.Dispatchers.Unconfined,
            default = kotlinx.coroutines.Dispatchers.Unconfined,
        )
        val sftp = Libssh2SftpClient(initialHandle = 0x1000L, dispatchers = dispatchers, nativeOps = fakeOps)
        sftp.rename("/srv/.target.txt.shinphony-1.tmp", "/srv/target.txt")
        assertEquals(1, renameCalls)
        assertEquals("new", files["/srv/target.txt"]?.toString(Charsets.UTF_8))
        assertFalse(files.containsKey("/srv/.target.txt.shinphony-1.tmp"))

        sftp.close()
        try {
            sftp.rename("/srv/a", "/srv/b")
            fail("Expected ChannelFailed when renaming on closed SFTP client")
        } catch (_: SshException.ChannelFailed) {
            // Expected
        }
    }

    private fun writeMpint(out: ByteArrayOutputStream, unsigned: ByteArray) {
        val needsZero = unsigned.isNotEmpty() && (unsigned[0].toInt() and 0x80) != 0
        val len = unsigned.size + if (needsZero) 1 else 0
        out.write((len ushr 24) and 0xFF)
        out.write((len ushr 16) and 0xFF)
        out.write((len ushr 8) and 0xFF)
        out.write(len and 0xFF)
        if (needsZero) out.write(0)
        out.write(unsigned)
    }
}
