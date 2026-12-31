package net.potafree.shinphony

import android.content.pm.ServiceInfo
import androidx.test.ext.junit.runners.AndroidJUnit4
import androidx.test.platform.app.InstrumentationRegistry
import kotlinx.coroutines.runBlocking
import net.potafree.shinphony.core.auth.SshKeyCodec
import net.potafree.shinphony.core.connect.BackgroundGraceCoordinator
import net.potafree.shinphony.core.connect.BackgroundGracePhase
import net.potafree.shinphony.core.connect.HostKeyDecision
import net.potafree.shinphony.core.connect.SshAuthSpec
import net.potafree.shinphony.core.connect.SshConnectConfig
import net.potafree.shinphony.core.connect.SshException
import net.potafree.shinphony.core.connect.SshHostKeyVerifier
import net.potafree.shinphony.native.ssh.Libssh2SshClient
import net.potafree.shinphony.native.ssh.ShinSshNative
import net.potafree.shinphony.platform.network.AndroidConnectivityMonitor
import net.potafree.shinphony.platform.network.ShortGraceService
import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Test
import org.junit.runner.RunWith
import java.net.ServerSocket
import java.security.KeyPairGenerator
import java.security.interfaces.ECPublicKey
import java.security.spec.ECGenParameterSpec

@RunWith(AndroidJUnit4::class)
class SshAndNetworkInstrumentedTest {

    @Test
    fun nativeSha256FingerprintMatchesSshKeyCodecByteForByte() {
        val kpg = KeyPairGenerator.getInstance("EC")
        kpg.initialize(ECGenParameterSpec("secp256r1"))
        val pub = kpg.generateKeyPair().public as ECPublicKey
        val blob = SshKeyCodec.encodeEcdsaP256PublicKeyBlob(
            pub.w.affineX.toByteArray(),
            pub.w.affineY.toByteArray(),
        )

        val expected = SshKeyCodec.sha256Fingerprint(blob)
        val actual = ShinSshNative.sha256Fingerprint(blob)
        assertEquals(expected, actual)

        // Empty and arbitrary inputs also match identically
        assertEquals(SshKeyCodec.sha256Fingerprint(ByteArray(0)), ShinSshNative.sha256Fingerprint(ByteArray(0)))
        val sample = "shinphony-hostkey-fingerprint-vector".toByteArray(Charsets.UTF_8)
        assertEquals(SshKeyCodec.sha256Fingerprint(sample), ShinSshNative.sha256Fingerprint(sample))
    }

    @Test
    fun libssh2ClientRefusedLocalPortFailsCleanlyWithTypedExceptionWithinTimeout() = runBlocking {
        // Reserve and immediately close an ephemeral loopback port so connect gets ECONNREFUSED cleanly.
        val closedPort = ServerSocket(0).use { it.localPort }
        val client = Libssh2SshClient()
        val config = SshConnectConfig(
            serverId = "refused-local",
            host = "127.0.0.1",
            port = closedPort,
            username = "tester",
            auth = SshAuthSpec.Password("unused"),
            connectTimeoutMs = 3_000L,
            hostKeyVerifier = SshHostKeyVerifier { HostKeyDecision.ACCEPT },
        )

        val startMs = System.nanoTime() / 1_000_000L
        var caught: SshException? = null
        try {
            client.connect(config).close()
        } catch (ex: SshException) {
            caught = ex
        }
        val elapsedMs = (System.nanoTime() / 1_000_000L) - startMs

        assertTrue(
            "Expected Unreachable or ConnectTimeout for refused local port, got $caught",
            caught is SshException.Unreachable || caught is SshException.ConnectTimeout,
        )
        assertTrue("Expected bounded failure within 5000ms, took ${elapsedMs}ms", elapsedMs < 5_000L)
    }

    @Test
    fun androidConnectivityMonitorRegistersAndUnregistersCleanlyOnDevice() {
        val context = InstrumentationRegistry.getInstrumentation().targetContext
        val monitor = AndroidConnectivityMonitor(context)
        monitor.start()
        try {
            val state = monitor.state.value
            assertTrue("Expected non-negative generation, got ${state.generation}", state.generation >= 0L)
        } finally {
            monitor.stop()
            // Idempotent second stop must not throw
            monitor.stop()
        }
    }

    @Test
    fun shortGraceServiceNotificationAndOnTimeoutExecuteCleanly() {
        val instrumentation = InstrumentationRegistry.getInstrumentation()
        var disconnected = false
        val coordinator = BackgroundGraceCoordinator(
            onDisconnectAll = { disconnected = true },
        )
        coordinator.onActivityStop(hasLiveSessions = true, isChangingConfigurations = false)
        ShortGraceService.bindCoordinator(coordinator)

        try {
            instrumentation.runOnMainSync {
                val context = instrumentation.targetContext
                val notification = ShortGraceService.buildGraceNotification(
                    context = context,
                    title = "Shinphony SSH",
                    body = "Keeping session active briefly",
                )
                assertEquals(ShortGraceService.CHANNEL_ID, notification.channelId)

                val service = ShortGraceService()
                service.onTimeout(1, ServiceInfo.FOREGROUND_SERVICE_TYPE_SHORT_SERVICE)
                service.onDestroy()

                ShortGraceService.stop(context)
            }
            assertTrue("Expected coordinator disconnect on OS timeout", disconnected)
            assertEquals(BackgroundGracePhase.DISCONNECTED, coordinator.phase.value)
        } finally {
            ShortGraceService.clearCallbacks()
        }
    }

    @Test
    fun nativeUtf8LossyDecodeAndZeroHandleSignalCloseDoNotAbortArtCheckJni() {
        val emojiBytes = "hello-\uD83D\uDE80-ok".toByteArray(Charsets.UTF_8)
        assertEquals("hello-\uD83D\uDE80-ok", ShinSshNative.decodeUtf8Lossy(emojiBytes))

        val invalidUtf8 = byteArrayOf(0x61, 0xFF.toByte(), 0xFE.toByte(), 0x62)
        val decoded = ShinSshNative.decodeUtf8Lossy(invalidUtf8)
        assertTrue(decoded.startsWith("a") && decoded.endsWith("b"))

        // Signaling zero handles must be a safe no-op with zero crash.
        ShinSshNative.sessionSignalClose(0L)
        ShinSshNative.channelSignalClose(0L)
    }
}
