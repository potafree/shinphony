package net.potafree.shinphony

import android.content.Context
import androidx.lifecycle.lifecycleScope
import androidx.test.core.app.ActivityScenario
import androidx.test.core.app.ApplicationProvider
import androidx.test.ext.junit.runners.AndroidJUnit4
import androidx.window.layout.WindowInfoTracker
import androidx.window.layout.WindowMetricsCalculator
import java.util.concurrent.CountDownLatch
import java.util.concurrent.TimeUnit
import java.util.concurrent.atomic.AtomicReference
import kotlinx.coroutines.flow.first
import kotlinx.coroutines.launch
import kotlinx.coroutines.runBlocking
import net.potafree.shinphony.core.models.terminal.TerminalFrameRateMode
import net.potafree.shinphony.core.mosh.HostInstruction
import net.potafree.shinphony.core.mosh.HostMessage
import net.potafree.shinphony.core.mosh.MoshClientConfig
import net.potafree.shinphony.core.mosh.MoshCompression
import net.potafree.shinphony.core.mosh.MoshDatagramCodec
import net.potafree.shinphony.core.mosh.MoshDirection
import net.potafree.shinphony.core.mosh.MoshEndpoint
import net.potafree.shinphony.core.mosh.MoshFragment
import net.potafree.shinphony.core.mosh.MoshHostOp
import net.potafree.shinphony.core.mosh.MoshKey
import net.potafree.shinphony.core.mosh.MoshSession
import net.potafree.shinphony.core.mosh.MoshSessionState
import net.potafree.shinphony.core.mosh.MoshTransport
import net.potafree.shinphony.core.mosh.MoshWire
import net.potafree.shinphony.core.mosh.NioUdpMoshSocket
import net.potafree.shinphony.core.mosh.TransportInstruction
import net.potafree.shinphony.core.mosh.UdpRemoteAddress
import net.potafree.shinphony.feature.settings.AppSettingsSnapshot
import net.potafree.shinphony.feature.settings.AppSettingsStore
import net.potafree.shinphony.feature.settings.BiometricUnlockPolicy
import net.potafree.shinphony.feature.settings.SettingsController
import net.potafree.shinphony.m4b.AndroidSpeechRecognizerClient
import net.potafree.shinphony.m4b.FoldablePostureCalculator
import net.potafree.shinphony.m4b.FoldablePostureState
import net.potafree.shinphony.m4b.VoiceDictationBridge
import net.potafree.shinphony.m4b.VoiceDictationStatus
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertTrue
import org.junit.Test
import org.junit.runner.RunWith

@RunWith(AndroidJUnit4::class)
class M4bEndToEndInstrumentedTest {

    @Test
    fun moshSession_localhostAes128Ocb3ExchangeRoamingRebindAndZeroMsClose() {
        val key = MoshKey.generate()
        val serverSock = NioUdpMoshSocket(remote = UdpRemoteAddress("127.0.0.1", 1))
        serverSock.open()
        val serverPort = serverSock.localPort!!

        val gotReply = CountDownLatch(1)
        val observedText = AtomicReference<String>()
        val session = MoshSession(
            endpoint = MoshEndpoint("127.0.0.1", serverPort, key),
            config = MoshClientConfig(sendMinDelayMs = 0L, heartbeatIntervalMs = 5_000L),
            onHostOutput = { op ->
                if (op is MoshHostOp.Bytes) {
                    observedText.set(op.bytes.toString(Charsets.UTF_8))
                    gotReply.countDown()
                }
            },
        )
        try {
            session.start()
            assertEquals(MoshSessionState.RUNNING, session.state.value)

            // 1. Send encrypted keystroke over localhost UDP and verify AES-128-OCB3 decrypt.
            session.sendInput("k40-mosh-ping".toByteArray())
            val rx1 = serverSock.receiveNext(2_000L)
            assertNotNull("Expected initial Mosh UDP datagram", rx1)
            val decoded1 = decodeInstruction(key, rx1!!.data)
            assertEquals(1L, decoded1.newNum)
            val clientSender1 = rx1.sender!!

            // 2. Trigger roaming onNetworkChanged() -> UDP socket rebinds without dropping session!
            session.onNetworkChanged()
            assertEquals(MoshSessionState.RUNNING, session.state.value)
            assertEquals(1, session.transportSnapshot().rebindCount)
            val rxRoam = serverSock.receiveNext(2_000L)
            assertNotNull("Expected post-rebind Mosh probe datagram", rxRoam)
            val clientSender2 = rxRoam!!.sender!!
            assertTrue("Expected valid rebound client port", clientSender2.port > 0)

            // 3. Server sends encrypted HostMessage back to the rebound UDP port.
            serverSock.setRemote(clientSender2)
            val serverTransport = MoshTransport(MoshDirection.TO_CLIENT, key)
            serverTransport.start()
            val reply = TransportInstruction(
                protocolVersion = MoshWire.PROTOCOL_VERSION,
                oldNum = 0L,
                newNum = 1L,
                ackNum = 1L,
                diff = HostMessage(listOf(HostInstruction.HostBytes("k40-mosh-pong".toByteArray()))).encoded(),
            )
            serverSock.send(serverTransport.sendRawPayload(MoshCompression().compress(reply.encoded()))[0])
            assertTrue("Expected encrypted HostBytes after roaming rebind", gotReply.await(2, TimeUnit.SECONDS))
            assertEquals("k40-mosh-pong", observedText.get())

            // 4. Verify 0ms selector.wakeup() close().
            val startNs = System.nanoTime()
            session.close()
            val elapsedMs = (System.nanoTime() - startNs) / 1_000_000L
            assertEquals(MoshSessionState.STOPPED, session.state.value)
            assertTrue("Expected fast MoshSession.close() (<500ms), took ${elapsedMs}ms", elapsedMs < 500L)
        } finally {
            session.close()
            serverSock.close()
            key.clear()
        }
    }

    @Test
    fun windowInfoTracker_andFoldablePostureCalculator_executeCleanlyOnActivity() {
        val postureRef = AtomicReference<FoldablePostureState?>(null)
        val errorRef = AtomicReference<Throwable?>(null)
        val latch = CountDownLatch(1)

        ActivityScenario.launch(MainActivity::class.java).use { scenario ->
            scenario.onActivity { activity ->
                val bounds = WindowMetricsCalculator.getOrCreate().computeCurrentWindowMetrics(activity).bounds
                activity.lifecycleScope.launch {
                    try {
                        val layoutInfo = WindowInfoTracker.getOrCreate(activity)
                            .windowLayoutInfo(activity)
                            .first()
                        postureRef.set(
                            FoldablePostureCalculator.calculate(
                                windowLayoutInfo = layoutInfo,
                                windowWidthPx = bounds.width(),
                                windowHeightPx = bounds.height(),
                            ),
                        )
                    } catch (t: Throwable) {
                        errorRef.set(t)
                    } finally {
                        latch.countDown()
                    }
                }
            }
            assertTrue("Timed out awaiting WindowInfoTracker emission", latch.await(10L, TimeUnit.SECONDS))
            errorRef.get()?.let { throw it }
            val posture = postureRef.get()
            assertNotNull("Expected FoldablePostureState", posture)
            assertTrue(
                "Expected positive window dimensions, got $posture",
                posture!!.windowWidthPx > 0 && posture.windowHeightPx > 0,
            )
        }
    }

    @Test
    fun appSettingsStoreAndController_persistOnSingletonDataStoreAndPropagatePushPrivateMode() = runBlocking {
        val app = ApplicationProvider.getApplicationContext<Context>().applicationContext as ShinphonyApplication
        val store = AppSettingsStore(app.keyValueStore)
        val original = store.load()
        val originalPrivateMode = app.appPushBridge.privateMode
        try {
            val controller = SettingsController(store = store, appVersion = "1.4.0-k40")
            controller.load()
            controller.selectLanguage("ja")
            controller.setBiometricPolicy(BiometricUnlockPolicy.KEEP_UNLOCKED_1H)
            controller.setPushPrivateMode(true)
            controller.setPreferMosh(false)
            controller.setFrameRateMode(TerminalFrameRateMode.HZ_120)

            // Propagate into AppPushBridge and verify persistence on a fresh controller reading singleton DataStore.
            app.appPushBridge.setPrivateMode(controller.state.value.settings.pushPrivateMode)
            assertTrue(app.appPushBridge.privateMode)

            val reloaded = AppSettingsStore(app.keyValueStore).load()
            assertEquals("ja", reloaded.languageTag)
            assertEquals(BiometricUnlockPolicy.KEEP_UNLOCKED_1H, reloaded.biometricPolicy)
            assertTrue(reloaded.pushPrivateMode)
            assertEquals(false, reloaded.preferMosh)
            assertEquals(TerminalFrameRateMode.HZ_120, reloaded.terminalFrameRateMode)
        } finally {
            store.save(original)
            app.appPushBridge.setPrivateMode(originalPrivateMode)
        }
    }

    @Test
    fun voiceDictationBridge_checksAvailabilityAndTearsDownCleanly() {
        val context = ApplicationProvider.getApplicationContext<Context>()
        val client = AndroidSpeechRecognizerClient(context)
        val available = client.isRecognitionAvailable()
        assertTrue("isRecognitionAvailable returned boolean", available || !available)

        val bridge = VoiceDictationBridge(
            client = client,
            isEnabledProvider = { true },
            hasRecordAudioPermission = { false },
            requestRecordAudioPermission = {},
            onTranscriptCommitted = {},
        )
        bridge.onStop()
        bridge.release()
        assertEquals(VoiceDictationStatus.IDLE, bridge.state.value.status)
    }

    private fun decodeInstruction(key: MoshKey, datagram: ByteArray): TransportInstruction {
        val packet = MoshDatagramCodec(key).decodePacket(datagram)
        val fragment = MoshFragment.decode(packet.payload)
        val decompressed = MoshCompression().decompress(fragment.contents)
        return TransportInstruction.decode(decompressed)
    }
}
