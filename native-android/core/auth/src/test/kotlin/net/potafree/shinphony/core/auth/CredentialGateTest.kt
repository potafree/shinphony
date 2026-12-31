package net.potafree.shinphony.core.auth

import kotlinx.coroutines.CompletableDeferred
import kotlinx.coroutines.ExperimentalCoroutinesApi
import kotlinx.coroutines.async
import kotlinx.coroutines.awaitAll
import kotlinx.coroutines.launch
import kotlinx.coroutines.test.advanceTimeBy
import kotlinx.coroutines.test.runCurrent
import kotlinx.coroutines.test.runTest
import net.potafree.shinphony.kit.ManualClock
import org.junit.jupiter.api.Assertions.assertEquals
import org.junit.jupiter.api.Assertions.assertTrue
import org.junit.jupiter.api.Test
import java.util.concurrent.atomic.AtomicBoolean
import java.util.concurrent.atomic.AtomicInteger

@OptIn(ExperimentalCoroutinesApi::class)
class CredentialGateTest {

    @Test
    fun silentModeNeverTriggersBiometricPromptWhenLocked() = runTest {
        val promptCalls = AtomicInteger(0)
        val gate = CredentialGate(
            authenticator = BiometricAuthenticator { _, _ ->
                promptCalls.incrementAndGet()
                PromptResult.Authenticated
            },
        )

        val outcome = gate.execute("key-1", AuthMode.SILENT, "silent reconnect") {
            ProtectedActionResult.AuthRequired
        }
        assertEquals(GateOutcome.AuthRequired, outcome)
        assertEquals(0, promptCalls.get())
    }

    @Test
    fun parallelInteractiveCallsCoalesceIntoSingleBiometricPrompt() = runTest {
        val promptCalls = AtomicInteger(0)
        val unlocked = AtomicBoolean(false)
        val promptGate = CompletableDeferred<PromptResult>()
        val clock = ManualClock(1_000L)

        val gate = CredentialGate(
            authenticator = BiometricAuthenticator { _, _ ->
                promptCalls.incrementAndGet()
                val res = promptGate.await()
                if (res == PromptResult.Authenticated) {
                    unlocked.set(true)
                }
                res
            },
            clock = clock,
        )

        // Launch 5 parallel ProxyJump / SFTP / channel callers simultaneously
        val jobs = (1..5).map { idx ->
            async {
                gate.execute("key-burst", AuthMode.INTERACTIVE, "connect-$idx") {
                    if (unlocked.get()) {
                        ProtectedActionResult.Value("sig-$idx")
                    } else {
                        ProtectedActionResult.AuthRequired
                    }
                }
            }
        }
        runCurrent()
        assertEquals(1, promptCalls.get(), "All 5 parallel callers must share ONE in-flight biometric prompt")

        promptGate.complete(PromptResult.Authenticated)
        val outcomes = jobs.awaitAll()
        assertEquals(1, promptCalls.get(), "Total prompts must remain 1 after all 5 complete")
        outcomes.forEachIndexed { i, outcome ->
            assertEquals(GateOutcome.Unlocked("sig-${i + 1}"), outcome)
        }
    }

    @Test
    fun cancelledSingleFlightPromptDoesNotRePromptWaitingCallers() = runTest {
        val promptCalls = AtomicInteger(0)
        val promptGate = CompletableDeferred<PromptResult>()
        val gate = CredentialGate(
            authenticator = BiometricAuthenticator { _, _ ->
                promptCalls.incrementAndGet()
                promptGate.await()
            },
        )

        val jobs = (1..3).map {
            async {
                gate.execute("key-cancel", AuthMode.INTERACTIVE, "unlock") {
                    ProtectedActionResult.AuthRequired
                }
            }
        }
        runCurrent()
        assertEquals(1, promptCalls.get())
        promptGate.complete(PromptResult.Cancelled)
        val outcomes = jobs.awaitAll()
        assertEquals(1, promptCalls.get())
        assertTrue(outcomes.all { it == GateOutcome.AuthRequired })
    }

    @Test
    fun foregroundWaitTimesOutAt10SecondsOnVirtualClock() = runTest {
        val promptCalls = AtomicInteger(0)
        val neverForeground = CompletableDeferred<Boolean>()
        val gate = CredentialGate(
            authenticator = BiometricAuthenticator { _, _ ->
                promptCalls.incrementAndGet()
                PromptResult.Authenticated
            },
            foregroundAwaiter = ForegroundAwaiter { neverForeground.await() },
            foregroundWaitTimeoutMs = CredentialGate.DEFAULT_FOREGROUND_WAIT_TIMEOUT_MS,
        )

        var outcome: GateOutcome<String>? = null
        val job = launch {
            outcome = gate.execute("key-fg", AuthMode.INTERACTIVE, "unlock") {
                ProtectedActionResult.AuthRequired
            }
        }
        runCurrent()
        advanceTimeBy(9_999L)
        runCurrent()
        assertEquals(null, outcome, "Should still be awaiting foreground before 10_000ms")

        advanceTimeBy(1L)
        runCurrent()
        job.join()
        assertTrue(outcome is GateOutcome.Failed, "Expected timeout failure at 10_000ms, got $outcome")
        assertEquals(0, promptCalls.get())
    }

    @Test
    fun keyInvalidatedPropagatesWithoutPrompting() = runTest {
        val promptCalls = AtomicInteger(0)
        val gate = CredentialGate(
            authenticator = BiometricAuthenticator { _, _ ->
                promptCalls.incrementAndGet()
                PromptResult.Authenticated
            },
        )
        val outcome = gate.execute("key-dead", AuthMode.INTERACTIVE, "sign") {
            ProtectedActionResult.KeyInvalidated("key-dead")
        }
        assertEquals(GateOutcome.KeyInvalidated("key-dead"), outcome)
        assertEquals(0, promptCalls.get())
    }

    @Test
    fun inMemoryDeviceKeyProviderCreatesSignsAndVerifiesWithGate() = runTest {
        val provider = InMemoryDeviceKeyProvider()
        val created = provider.ensureKey("dev-1", comment = "shinphony-test")
        assertTrue(created is DeviceKeyResult.Success)
        val info = (created as DeviceKeyResult.Success).value
        assertTrue(info.openSshPublicKey.startsWith("ecdsa-sha2-nistp256 "))
        assertTrue(info.fingerprintSha256.startsWith("SHA256:"))

        val gate = CredentialGate(authenticator = BiometricAuthenticator { _, _ -> PromptResult.Authenticated })
        val sigOutcome = gate.signWithDeviceKey(
            deviceKeyProvider = provider,
            keyAlias = "dev-1",
            payload = "hello-ssh".toByteArray(),
            mode = AuthMode.INTERACTIVE,
        )
        assertTrue(sigOutcome is GateOutcome.Unlocked)
        val rfc5656 = (sigOutcome as GateOutcome.Unlocked).value
        assertTrue(rfc5656.size > 60)

        // Follow-up silent sign succeeds within the default 15s burst window.
        val silentOutcome = gate.signWithDeviceKey(
            deviceKeyProvider = provider,
            keyAlias = "dev-1",
            payload = "hello-ssh-2".toByteArray(),
            mode = AuthMode.SILENT,
        )
        assertTrue(silentOutcome is GateOutcome.Unlocked)

        assertTrue(provider.deleteKey("dev-1"))
        assertTrue(provider.publicKeyInfo("dev-1") is DeviceKeyResult.Error)
    }

    @Test
    fun biometricPolicyWindowsEnforcedDynamicallyAcrossPerSignBurst1hSilentAndRestart() = runTest {
        val clock = ManualClock(10_000L)
        val provider = InMemoryDeviceKeyProvider()
        provider.ensureKey("key-live", comment = "live")
        val promptCalls = AtomicInteger(0)

        val gate = CredentialGate(
            authenticator = BiometricAuthenticator { _, _ ->
                promptCalls.incrementAndGet()
                PromptResult.Authenticated
            },
            burstWindowMs = CredentialGate.DEFAULT_BURST_WINDOW_MS,
            clock = clock,
        )

        // 1. BURST_WINDOW_15S: unauthenticated SILENT returns AuthRequired without prompting.
        assertEquals(
            GateOutcome.AuthRequired,
            gate.signWithDeviceKey(provider, "key-live", "p0".toByteArray(), AuthMode.SILENT),
        )
        assertEquals(0, promptCalls.get())

        // Interactive sign prompts once and opens 15s in-process window.
        assertTrue(gate.signWithDeviceKey(provider, "key-live", "p1".toByteArray(), AuthMode.INTERACTIVE) is GateOutcome.Unlocked)
        assertEquals(1, promptCalls.get())

        // Within 15s: both INTERACTIVE and SILENT reuse the in-process unlock without re-prompting.
        clock.advanceBy(14_999L)
        assertTrue(gate.signWithDeviceKey(provider, "key-live", "p2".toByteArray(), AuthMode.INTERACTIVE) is GateOutcome.Unlocked)
        assertTrue(gate.signWithDeviceKey(provider, "key-live", "p3".toByteArray(), AuthMode.SILENT) is GateOutcome.Unlocked)
        assertEquals(1, promptCalls.get())

        // At 15s expiry: SILENT returns AuthRequired; INTERACTIVE prompts again.
        clock.advanceBy(1L)
        assertEquals(
            GateOutcome.AuthRequired,
            gate.signWithDeviceKey(provider, "key-live", "p4".toByteArray(), AuthMode.SILENT),
        )
        assertTrue(gate.signWithDeviceKey(provider, "key-live", "p5".toByteArray(), AuthMode.INTERACTIVE) is GateOutcome.Unlocked)
        assertEquals(2, promptCalls.get())

        // 2. KEEP_UNLOCKED_1H (3_600_000ms): stays unlocked for 59m59s, expires at 1h.
        gate.updateBurstWindowMs(3_600_000L)
        clock.advanceBy(3_599_000L)
        assertTrue(gate.signWithDeviceKey(provider, "key-live", "p6".toByteArray(), AuthMode.INTERACTIVE) is GateOutcome.Unlocked)
        assertEquals(2, promptCalls.get())

        // 3. Tightening 1h -> PER_SIGN (0ms) on existing key IMMEDIATELY requires fresh prompt on EVERY sign!
        gate.updateBurstWindowMs(0L)
        assertEquals(
            GateOutcome.AuthRequired,
            gate.signWithDeviceKey(provider, "key-live", "p7".toByteArray(), AuthMode.SILENT),
        )
        assertTrue(gate.signWithDeviceKey(provider, "key-live", "p8".toByteArray(), AuthMode.INTERACTIVE) is GateOutcome.Unlocked)
        assertEquals(3, promptCalls.get())
        assertTrue(gate.signWithDeviceKey(provider, "key-live", "p9".toByteArray(), AuthMode.INTERACTIVE) is GateOutcome.Unlocked)
        assertEquals(4, promptCalls.get())

        // 4. Simulated app close/restart (new CredentialGate instance with 1h policy) requires fresh auth!
        val restartedPrompts = AtomicInteger(0)
        val restartedGate = CredentialGate(
            authenticator = BiometricAuthenticator { _, _ ->
                restartedPrompts.incrementAndGet()
                PromptResult.Authenticated
            },
            burstWindowMs = 3_600_000L,
            clock = clock,
        )
        assertEquals(
            GateOutcome.AuthRequired,
            restartedGate.signWithDeviceKey(provider, "key-live", "p10".toByteArray(), AuthMode.SILENT),
        )
        assertTrue(restartedGate.signWithDeviceKey(provider, "key-live", "p11".toByteArray(), AuthMode.INTERACTIVE) is GateOutcome.Unlocked)
        assertEquals(1, restartedPrompts.get())
    }
}
