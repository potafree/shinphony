package net.potafree.shinphony.core.connect

import net.potafree.shinphony.core.models.server.HostKeyTrustResult
import net.potafree.shinphony.core.models.server.KnownHostEntry
import java.time.Instant

class TofuHostKeyVerifier(
    private val lookup: suspend (host: String, port: Int, keyType: String, fingerprintSha256: String) -> HostKeyTrustResult,
    private val onTrust: suspend (KnownHostEntry) -> Unit,
    private val onUnknown: suspend (SshHostKey) -> HostKeyDecision,
    private val onMismatch: (suspend (SshHostKey, KnownHostEntry) -> Unit)? = null,
    private val trustedAtIsoProvider: () -> String = { Instant.now().toString() },
) : SshHostKeyVerifier {
    override suspend fun verify(hostKey: SshHostKey): HostKeyDecision {
        return when (
            val result = lookup(hostKey.host, hostKey.port, hostKey.keyType, hostKey.fingerprintSha256)
        ) {
            HostKeyTrustResult.MATCHED -> HostKeyDecision.ACCEPT
            is HostKeyTrustResult.MISMATCHED -> {
                onMismatch?.invoke(hostKey, result.expected)
                throw SshException.HostKeyMismatch(
                    hostKey = hostKey,
                    expected = result.expected,
                    message = "Host key mismatch for ${hostKey.host}:${hostKey.port} " +
                        "(expected ${result.expected.fingerprintSha256}, got ${hostKey.fingerprintSha256})",
                )
            }
            HostKeyTrustResult.UNKNOWN -> {
                val decision = onUnknown(hostKey)
                if (decision == HostKeyDecision.ACCEPT) {
                    onTrust(
                        KnownHostEntry(
                            host = hostKey.host.trim().lowercase(),
                            port = hostKey.port.coerceIn(1, 65535),
                            keyType = hostKey.keyType,
                            fingerprintSha256 = hostKey.fingerprintSha256,
                            trustedAtIso = trustedAtIsoProvider(),
                        ),
                    )
                }
                decision
            }
        }
    }
}
