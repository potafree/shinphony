package net.potafree.shinphony.m4b

import java.util.Arrays
import java.util.concurrent.atomic.AtomicReference
import kotlinx.coroutines.CancellationException
import net.potafree.shinphony.app.TerminalSessionHandle
import net.potafree.shinphony.core.connect.SshSession
import net.potafree.shinphony.core.models.server.ServerPlatform
import net.potafree.shinphony.core.mosh.MoshConnectParser
import net.potafree.shinphony.core.mosh.MoshEndpoint
import net.potafree.shinphony.core.mosh.MoshHostOp
import net.potafree.shinphony.core.mosh.MoshKey
import net.potafree.shinphony.core.mosh.MoshServerCommand
import net.potafree.shinphony.core.mosh.MoshSession
import net.potafree.shinphony.core.mosh.MoshSessionState

/**
 * Bridges a pure-Kotlin [MoshSession] to a [TerminalSessionHandle] with SSH `mosh-server`
 * bootstrap, UDP roaming rebind, foreground/background pause-resume, and transparent fallback
 * to SSH PTY whenever `mosh-server` is unavailable or inapplicable.
 */
class MoshTerminalBridge(
    val session: MoshSession,
    val terminalHandle: TerminalSessionHandle,
    val serverId: String,
    val sessionId: String,
    val serverPid: Int? = null,
) : AutoCloseable {

    val isActive: Boolean
        get() {
            val s = session.state.value
            return s == MoshSessionState.RUNNING || s == MoshSessionState.PAUSED
        }

    fun sendKeystroke(bytes: ByteArray) {
        if (bytes.isEmpty() || !isActive) return
        runCatching { session.sendInput(bytes) }
    }

    fun sendResize(cols: Int, rows: Int) {
        if (cols <= 0 || rows <= 0 || !isActive) return
        runCatching { session.resize(cols, rows) }
    }

    fun onNetworkChanged() {
        if (!isActive) return
        runCatching { session.onNetworkChanged() }
    }

    fun pause() {
        runCatching { session.pause() }
    }

    fun resume() {
        runCatching { session.resume() }
    }

    override fun close() {
        runCatching { session.close() }
    }

    companion object {
        const val DEFAULT_HANDSHAKE_TIMEOUT_MS: Long = 1_800L

        fun isPosixPlatform(platform: ServerPlatform?): Boolean =
            platform == ServerPlatform.LINUX || platform == ServerPlatform.DARWIN

        /**
         * Attempts to bootstrap `mosh-server` over an existing SSH session, parse the
         * `MOSH CONNECT <port> <key>` line, zero transient key material after [MoshEndpoint] /
         * [MoshSession] creation, and start the encrypted UDP [MoshSession].
         *
         * Returns `null` on any bootstrap or socket failure so callers transparently fall back
         * to a standard SSH PTY without surfacing an error dead-end.
         */
        suspend fun bootstrap(
            host: String,
            sshSession: SshSession,
            terminalHandle: TerminalSessionHandle,
            serverId: String,
            sessionId: String,
            cols: Int,
            rows: Int,
            startupCommand: String? = null,
            handshakeTimeoutMs: Long = DEFAULT_HANDSHAKE_TIMEOUT_MS,
            sessionFactory: (MoshEndpoint, (MoshHostOp) -> Unit) -> MoshSession,
        ): MoshTerminalBridge? {
            if (host.isBlank()) return null
            val command = MoshServerCommand.build(startupCommand = startupCommand)
            val execResult = try {
                sshSession.exec(command)
            } catch (ce: CancellationException) {
                throw ce
            } catch (_: Throwable) {
                return null
            }

            val combinedOutput = buildString {
                if (execResult.stdoutText.isNotEmpty()) append(execResult.stdoutText)
                if (execResult.stderrText.isNotEmpty()) {
                    if (isNotEmpty()) append('\n')
                    append(execResult.stderrText)
                }
            }
            val connectInfo = runCatching { MoshConnectParser.parse(combinedOutput) }.getOrNull()
                ?: return null

            val endpoint = try {
                val rawBytes = connectInfo.key.toRawBytes()
                try {
                    MoshEndpoint(
                        host = host,
                        port = connectInfo.port,
                        key = MoshKey.fromRaw(rawBytes),
                    )
                } finally {
                    Arrays.fill(rawBytes, 0.toByte())
                }
            } finally {
                connectInfo.key.clear()
            }

            val sessionRef = AtomicReference<MoshSession?>(null)
            val hostOpHandler: (MoshHostOp) -> Unit = { op ->
                when (op) {
                    is MoshHostOp.Bytes -> {
                        if (op.bytes.isNotEmpty()) {
                            terminalHandle.writeOutput(op.bytes)
                            val reply = runCatching { terminalHandle.drainPtyResponses() }.getOrNull()
                            if (reply != null && reply.isNotEmpty()) {
                                val activeSession = sessionRef.get()
                                if (activeSession != null && activeSession.state.value == MoshSessionState.RUNNING) {
                                    runCatching { activeSession.sendInput(reply) }
                                }
                            }
                        }
                    }
                    is MoshHostOp.Resize -> {
                        if (op.cols > 0 && op.rows > 0) {
                            terminalHandle.resize(op.cols, op.rows)
                        }
                    }
                    is MoshHostOp.EchoAck -> Unit
                }
            }

            var createdSession: MoshSession? = null
            return try {
                val moshSession = try {
                    sessionFactory(endpoint, hostOpHandler)
                } finally {
                    // MoshSession initializes its AES-128-OCB3 cipher during construction;
                    // immediately zero endpoint key bytes so no plaintext key lingers on heap.
                    endpoint.key.clear()
                }
                createdSession = moshSession
                sessionRef.set(moshSession)
                moshSession.start()
                val bridge = MoshTerminalBridge(
                    session = moshSession,
                    terminalHandle = terminalHandle,
                    serverId = serverId,
                    sessionId = sessionId,
                    serverPid = connectInfo.serverPid,
                )
                if (cols > 0 && rows > 0) {
                    bridge.sendResize(cols, rows)
                }
                // Confirm UDP reachability (first authenticated inbound Mosh datagram) before
                // committing to Mosh; if UDP 60000-61000 is firewalled, fall back cleanly to SSH PTY!
                if (handshakeTimeoutMs > 0L) {
                    val confirmed = moshSession.awaitFirstInbound(handshakeTimeoutMs)
                    if (!confirmed) {
                        sessionRef.set(null)
                        runCatching { moshSession.close() }
                        return null
                    }
                }
                runCatching {
                    android.util.Log.i(
                        "ShinphonyMosh",
                        "Mosh session active: port=${connectInfo.port} pid=${connectInfo.serverPid}",
                    )
                }
                bridge
            } catch (ce: CancellationException) {
                sessionRef.set(null)
                runCatching { createdSession?.close() }
                throw ce
            } catch (_: Throwable) {
                sessionRef.set(null)
                runCatching { createdSession?.close() }
                null
            }
        }
    }
}
