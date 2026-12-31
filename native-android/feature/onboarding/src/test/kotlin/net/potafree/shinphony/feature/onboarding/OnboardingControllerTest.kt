package net.potafree.shinphony.feature.onboarding

import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.ExperimentalCoroutinesApi
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.cancel
import kotlinx.coroutines.test.StandardTestDispatcher
import kotlinx.coroutines.test.advanceUntilIdle
import kotlinx.coroutines.test.runTest
import net.potafree.shinphony.core.auth.InMemoryDeviceKeyProvider
import net.potafree.shinphony.core.pairing.PairCrypto
import net.potafree.shinphony.core.pairing.PairJson
import net.potafree.shinphony.core.pairing.PairJsonValue
import net.potafree.shinphony.core.pairing.PairMessage
import net.potafree.shinphony.core.pairing.PairingRelayTransport
import net.potafree.shinphony.core.pairing.PairingStage
import net.potafree.shinphony.core.pairing.SshPairInvitation
import net.potafree.shinphony.core.pairing.SshPairingCoordinator
import net.potafree.shinphony.kit.ManualClock
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertTrue
import org.junit.Test
import java.util.Base64

@OptIn(ExperimentalCoroutinesApi::class)
class OnboardingControllerTest {
    private val nowMs = 1_700_000_000_000L
    private val pin = "SHA256:" + Base64.getEncoder().withoutPadding().encodeToString(ByteArray(32) { (it + 3).toByte() })

    private fun testPair(): Pair<SshPairInvitation, PairMessage> {
        val seed = SshPairInvitation.qr(nowMs, PairCrypto.base64UrlEncode(ByteArray(32) { 1 }))
        val hello = seed.seal(
            "hello",
            listOf(
                PairJsonValue.Str("Mini Host"),
                PairJsonValue.Str("mini.example"),
                PairJsonValue.IntNum(22),
                PairJsonValue.Str("ops"),
                PairJsonValue.Arr(listOf(PairJsonValue.Str(pin))),
                PairJsonValue.Str("abcdef0123456789".repeat(4)),
                PairJsonValue.Str("qr"),
                PairJsonValue.IntNum(seed.expires),
            ),
        )
        val inv = SshPairInvitation.parse(
            PairJson.encode(
                PairJsonValue.Obj(
                    mapOf(
                        "v" to PairJsonValue.IntNum(1),
                        "id" to PairJsonValue.Str(seed.id),
                        "secret" to PairJsonValue.Str(PairCrypto.base64UrlEncode(ByteArray(32) { 9 })),
                        "expires" to PairJsonValue.IntNum(seed.expires),
                        "mode" to PairJsonValue.Str("qr"),
                        "helloHash" to PairJsonValue.Str(PairCrypto.sha256Base64Url(hello.payload)),
                    ),
                ),
            ),
            nowMs,
        )
        val signedHello = inv.seal(
            "hello",
            listOf(
                PairJsonValue.Str("Mini Host"),
                PairJsonValue.Str("mini.example"),
                PairJsonValue.IntNum(22),
                PairJsonValue.Str("ops"),
                PairJsonValue.Arr(listOf(PairJsonValue.Str(pin))),
                PairJsonValue.Str("abcdef0123456789".repeat(4)),
                PairJsonValue.Str("qr"),
                PairJsonValue.IntNum(inv.expires),
            ),
        )
        val finalInv = SshPairInvitation.parse(
            PairJson.encode(
                PairJsonValue.Obj(
                    mapOf(
                        "v" to PairJsonValue.IntNum(1),
                        "id" to PairJsonValue.Str(inv.id),
                        "secret" to PairJsonValue.Str(PairCrypto.base64UrlEncode(ByteArray(32) { 9 })),
                        "expires" to PairJsonValue.IntNum(inv.expires),
                        "mode" to PairJsonValue.Str("qr"),
                        "helloHash" to PairJsonValue.Str(PairCrypto.sha256Base64Url(signedHello.payload)),
                    ),
                ),
            ),
            nowMs,
        )
        return finalInv to signedHello
    }

    @Test
    fun controllerCoordinatesQrScanToSasConfirmToCompletedAndManualSwitch() = runTest {
        val (inv, hello) = testPair()
        var lastKey: PairMessage? = null
        val relay = object : PairingRelayTransport {
            override suspend fun post(path: String, auth: String?, bodyJson: String): String {
                val obj = PairJson.parseOrNull(bodyJson) as PairJsonValue.Obj
                val kind = (obj.fields["kind"] as? PairJsonValue.Str)?.value
                val reply = linkedMapOf<String, PairJsonValue>(
                    "schema" to PairJsonValue.IntNum(1),
                    "id" to PairJsonValue.Str(inv.id),
                    "expires" to PairJsonValue.IntNum(inv.expires),
                    "mode" to PairJsonValue.Str("qr"),
                )
                when (kind) {
                    "key" -> lastKey = PairMessage.fromJsonObject(obj.fields["message"] as PairJsonValue.Obj)
                    "acknowledgement" -> Unit
                    null -> {
                        val key = lastKey
                        if (key == null) {
                            reply["kind"] = PairJsonValue.Str("hello")
                            reply["message"] = hello.toJsonObject()
                        } else {
                            val keyId = (inv.open(key, "key")[1] as PairJsonValue.Str).value
                            val receipt = inv.seal(
                                "receipt",
                                listOf(
                                    PairJsonValue.Str(keyId),
                                    PairJsonValue.Str(PairCrypto.sha256Base64Url(key.payload)),
                                    PairJsonValue.Str("installed"),
                                ),
                            )
                            reply["kind"] = PairJsonValue.Str("receipt")
                            reply["message"] = receipt.toJsonObject()
                        }
                    }
                }
                return PairJson.encode(PairJsonValue.Obj(reply))
            }
        }
        val coordinator = SshPairingCoordinator(
            transport = relay,
            deviceKeyProvider = InMemoryDeviceKeyProvider(),
            clock = ManualClock(nowMs),
            maxPollAttempts = 3,
            pollIntervalMs = 0L,
        )
        val controllerScope = CoroutineScope(SupervisorJob() + StandardTestDispatcher(testScheduler))
        try {
            val controller = OnboardingController(coordinator, scope = controllerScope)

            controller.onQrCodeScanned(inv.toLink())
            testScheduler.advanceUntilIdle()
            val afterScan = controller.uiState.value.pairingStage
            assertTrue("Expected VerifySas but got $afterScan", afterScan is PairingStage.VerifySas)

            controller.confirmSas()
            testScheduler.advanceUntilIdle()
            val afterConfirm = controller.uiState.value.pairingStage
            assertTrue("Expected Completed but got $afterConfirm", afterConfirm is PairingStage.Completed)

            controller.openManualForm()
            assertEquals(OnboardingRoute.MANUAL_FORM, controller.uiState.value.route)
            controller.updateForm { it.copy(name = "Lab", host = "lab.example", username = "dev") }
            assertNotNull(controller.submitForm())
        } finally {
            controllerScope.cancel()
        }
    }
}
