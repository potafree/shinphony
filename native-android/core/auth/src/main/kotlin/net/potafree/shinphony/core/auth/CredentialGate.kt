package net.potafree.shinphony.core.auth

import java.util.concurrent.ConcurrentHashMap
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.CompletableDeferred
import kotlinx.coroutines.sync.Mutex
import kotlinx.coroutines.sync.withLock
import kotlinx.coroutines.withTimeoutOrNull
import net.potafree.shinphony.kit.AppClock

enum class AuthMode {
    INTERACTIVE,
    SILENT,
}

sealed interface GateOutcome<out T> {
    data class Unlocked<T>(val value: T) : GateOutcome<T>
    data object AuthRequired : GateOutcome<Nothing>
    data class KeyInvalidated(val keyAlias: String) : GateOutcome<Nothing>
    data class Failed(val reason: String) : GateOutcome<Nothing>
}

sealed interface ProtectedActionResult<out T> {
    data class Value<T>(val value: T) : ProtectedActionResult<T>
    data object AuthRequired : ProtectedActionResult<Nothing>
    data class KeyInvalidated(val keyAlias: String) : ProtectedActionResult<Nothing>
    data class Failed(val reason: String) : ProtectedActionResult<Nothing>
}

sealed interface PromptResult {
    data object Authenticated : PromptResult
    data object Cancelled : PromptResult
    data class Error(val reason: String) : PromptResult
}

fun interface BiometricAuthenticator {
    suspend fun authenticate(keyAlias: String, reason: String): PromptResult
}

fun interface ForegroundAwaiter {
    suspend fun awaitForeground(): Boolean
}

class CredentialGate(
    private val authenticator: BiometricAuthenticator,
    private val foregroundAwaiter: ForegroundAwaiter = ForegroundAwaiter { true },
    private val foregroundWaitTimeoutMs: Long = DEFAULT_FOREGROUND_WAIT_TIMEOUT_MS,
    private val burstWindowMs: Long = DEFAULT_BURST_WINDOW_MS,
    private val clock: AppClock = AppClock.System,
) {
    private val stateMutex = Mutex()
    private val inFlightPrompts = HashMap<String, CompletableDeferred<PromptResult>>()
    private val lastAuthenticatedAtMs = ConcurrentHashMap<String, Long>()

    @Volatile
    private var _burstWindowMs: Long = burstWindowMs.coerceAtLeast(0L)

    val currentBurstWindowMs: Long
        get() = _burstWindowMs

    fun updateBurstWindowMs(windowMs: Long) {
        val clamped = windowMs.coerceAtLeast(0L)
        _burstWindowMs = clamped
        if (clamped == 0L) {
            lastAuthenticatedAtMs.clear()
        }
    }

    suspend fun <T> execute(
        keyAlias: String,
        mode: AuthMode,
        reason: String = "",
        action: suspend () -> ProtectedActionResult<T>,
    ): GateOutcome<T> {
        when (val first = action()) {
            is ProtectedActionResult.Value -> return GateOutcome.Unlocked(first.value)
            is ProtectedActionResult.KeyInvalidated -> {
                invalidate(first.keyAlias)
                return GateOutcome.KeyInvalidated(first.keyAlias)
            }
            is ProtectedActionResult.Failed -> return GateOutcome.Failed(first.reason)
            ProtectedActionResult.AuthRequired -> {
                if (mode == AuthMode.SILENT) return GateOutcome.AuthRequired
            }
        }

        val promptOutcome = runOrJoinSingleFlightPrompt(keyAlias, reason)
        return when (promptOutcome) {
            PromptResult.Authenticated -> {
                if (_burstWindowMs > 0L) {
                    lastAuthenticatedAtMs[keyAlias] = clock.nowMillis()
                } else {
                    lastAuthenticatedAtMs.remove(keyAlias)
                }
                when (val retry = action()) {
                    is ProtectedActionResult.Value -> GateOutcome.Unlocked(retry.value)
                    ProtectedActionResult.AuthRequired -> GateOutcome.AuthRequired
                    is ProtectedActionResult.KeyInvalidated -> {
                        invalidate(retry.keyAlias)
                        GateOutcome.KeyInvalidated(retry.keyAlias)
                    }
                    is ProtectedActionResult.Failed -> GateOutcome.Failed(retry.reason)
                }
            }
            PromptResult.Cancelled -> GateOutcome.AuthRequired
            is PromptResult.Error -> GateOutcome.Failed(promptOutcome.reason)
        }
    }

    suspend fun signWithDeviceKey(
        deviceKeyProvider: DeviceKeyProvider,
        keyAlias: String,
        payload: ByteArray,
        mode: AuthMode,
        reason: String = "",
    ): GateOutcome<ByteArray> {
        val windowMs = _burstWindowMs
        val lastAuth = lastAuthenticatedAtMs[keyAlias]
        val nowMs = clock.nowMillis()
        val withinInProcessWindow = windowMs > 0L &&
            lastAuth != null &&
            nowMs >= lastAuth &&
            (nowMs - lastAuth) < windowMs

        if (!withinInProcessWindow) {
            if (mode == AuthMode.SILENT) {
                return GateOutcome.AuthRequired
            }
            val promptOutcome = runOrJoinSingleFlightPrompt(keyAlias, reason)
            return when (promptOutcome) {
                PromptResult.Authenticated -> {
                    if (_burstWindowMs > 0L) {
                        lastAuthenticatedAtMs[keyAlias] = clock.nowMillis()
                    } else {
                        lastAuthenticatedAtMs.remove(keyAlias)
                    }
                    signAfterAuth(deviceKeyProvider, keyAlias, payload)
                }
                PromptResult.Cancelled -> GateOutcome.AuthRequired
                is PromptResult.Error -> GateOutcome.Failed(promptOutcome.reason)
            }
        }

        // Within active in-process unlock window: attempt sign without re-prompting.
        return when (val first = deviceKeyProvider.sign(keyAlias, payload)) {
            is DeviceKeyResult.Success -> GateOutcome.Unlocked(first.value)
            is DeviceKeyResult.Error -> when (val err = first.error) {
                is DeviceKeyError.AuthenticationRequired -> {
                    lastAuthenticatedAtMs.remove(keyAlias)
                    if (mode == AuthMode.SILENT) {
                        GateOutcome.AuthRequired
                    } else {
                        val promptOutcome = runOrJoinSingleFlightPrompt(keyAlias, reason)
                        when (promptOutcome) {
                            PromptResult.Authenticated -> {
                                if (_burstWindowMs > 0L) {
                                    lastAuthenticatedAtMs[keyAlias] = clock.nowMillis()
                                } else {
                                    lastAuthenticatedAtMs.remove(keyAlias)
                                }
                                signAfterAuth(deviceKeyProvider, keyAlias, payload)
                            }
                            PromptResult.Cancelled -> GateOutcome.AuthRequired
                            is PromptResult.Error -> GateOutcome.Failed(promptOutcome.reason)
                        }
                    }
                }
                is DeviceKeyError.KeyPermanentlyInvalidated -> {
                    invalidate(err.alias)
                    GateOutcome.KeyInvalidated(err.alias)
                }
                is DeviceKeyError.KeyNotFound -> GateOutcome.Failed("Key not found: ${err.alias}")
                is DeviceKeyError.HardwareFailure -> GateOutcome.Failed(err.message)
            }
        }
    }

    private suspend fun signAfterAuth(
        deviceKeyProvider: DeviceKeyProvider,
        keyAlias: String,
        payload: ByteArray,
    ): GateOutcome<ByteArray> = when (val res = deviceKeyProvider.sign(keyAlias, payload)) {
        is DeviceKeyResult.Success -> GateOutcome.Unlocked(res.value)
        is DeviceKeyResult.Error -> when (val err = res.error) {
            is DeviceKeyError.AuthenticationRequired -> GateOutcome.AuthRequired
            is DeviceKeyError.KeyPermanentlyInvalidated -> {
                invalidate(err.alias)
                GateOutcome.KeyInvalidated(err.alias)
            }
            is DeviceKeyError.KeyNotFound -> GateOutcome.Failed("Key not found: ${err.alias}")
            is DeviceKeyError.HardwareFailure -> GateOutcome.Failed(err.message)
        }
    }

    suspend fun invalidate(keyAlias: String) {
        lastAuthenticatedAtMs.remove(keyAlias)
        val pending = stateMutex.withLock {
            inFlightPrompts.remove(keyAlias)
        }
        pending?.complete(PromptResult.Cancelled)
    }

    private suspend fun runOrJoinSingleFlightPrompt(keyAlias: String, reason: String): PromptResult {
        var leaderDeferred: CompletableDeferred<PromptResult>? = null
        val sharedDeferred: CompletableDeferred<PromptResult> = stateMutex.withLock {
            val existing = inFlightPrompts[keyAlias]
            if (existing != null) {
                existing
            } else {
                val created = CompletableDeferred<PromptResult>()
                inFlightPrompts[keyAlias] = created
                leaderDeferred = created
                created
            }
        }

        val own = leaderDeferred ?: return sharedDeferred.await()

        val result: PromptResult = try {
            val isForeground = withTimeoutOrNull(foregroundWaitTimeoutMs) {
                foregroundAwaiter.awaitForeground()
            }
            if (isForeground != true) {
                PromptResult.Error("Foreground activity unavailable within ${foregroundWaitTimeoutMs}ms")
            } else {
                authenticator.authenticate(keyAlias, reason)
            }
        } catch (ce: CancellationException) {
            stateMutex.withLock {
                if (inFlightPrompts[keyAlias] === own) inFlightPrompts.remove(keyAlias)
            }
            own.complete(PromptResult.Cancelled)
            throw ce
        } catch (t: Throwable) {
            PromptResult.Error(t.message ?: "Biometric prompt failed")
        }

        stateMutex.withLock {
            if (inFlightPrompts[keyAlias] === own) inFlightPrompts.remove(keyAlias)
        }
        own.complete(result)
        return result
    }

    companion object {
        const val DEFAULT_FOREGROUND_WAIT_TIMEOUT_MS: Long = 10_000L
        const val DEFAULT_BURST_WINDOW_MS: Long = 15_000L
    }
}
