package net.potafree.shinphony.platform.push

import java.io.ByteArrayOutputStream
import java.io.IOException
import java.io.InputStream
import java.net.HttpURLConnection
import java.net.URL
import net.potafree.shinphony.core.models.notification.RelayOfflineInventorySnapshot
import net.potafree.shinphony.core.notify.DeviceRegistrationResponse
import net.potafree.shinphony.core.notify.PairCodeResponse
import net.potafree.shinphony.core.notify.PushRegistrationSpec
import net.potafree.shinphony.core.notify.PushRelayProtocol
import net.potafree.shinphony.core.notify.PushRelayProtocolException
import net.potafree.shinphony.core.notify.SensitiveKeyMaterial

class PushRelayHttpException(
    val code: String,
    val statusCode: Int? = null,
    val retryAfterSeconds: Long? = null,
    message: String = code,
) : RuntimeException(message) {
    override fun toString(): String =
        "PushRelayHttpException(code=$code, statusCode=$statusCode, retryAfterSeconds=$retryAfterSeconds)"
}

/**
 * Native `java.net.HttpURLConnection` client for the Shinphony Push Relay.
 * Zero OkHttp/Retrofit, zero background polling, strict HTTPS (loopback HTTP allowed for tests),
 * explicit connect/read timeouts, explicit `Content-Length`, redirect refusal, and redacted logging.
 */
class PushRelayHttpClient(
    val connectTimeoutMs: Int = DEFAULT_CONNECT_TIMEOUT_MS,
    val readTimeoutMs: Int = DEFAULT_READ_TIMEOUT_MS,
) {
    init {
        require(connectTimeoutMs in 1..60_000) { "connectTimeoutMs out of bounds" }
        require(readTimeoutMs in 1..120_000) { "readTimeoutMs out of bounds" }
    }

    /**
     * Registers this Android device (`transport = "fcm"`) via `POST <lanePrefix>/v1/register`.
     * Open route: sends `ownerToken`, `deviceToken`, `transport` (plus optional `invite` and allowlisted `bundle`).
     */
    fun registerDevice(
        relayUrl: String,
        ownerToken: String,
        spec: PushRegistrationSpec,
        invite: String? = null,
    ): DeviceRegistrationResponse {
        val baseUrl = validateRelayBaseUrl(relayUrl)
        val payloadJson = try {
            PushRelayProtocol.encodeRegisterRequest(
                ownerToken = ownerToken,
                spec = spec,
                invite = invite,
            )
        } catch (_: IllegalArgumentException) {
            throw PushRelayHttpException(code = "invalid_request", message = "Invalid device registration payload")
        }
        val bodyBytes = payloadJson.toByteArray(Charsets.UTF_8)
        val responseBody = executeRequest(
            method = "POST",
            urlString = "$baseUrl${spec.lanePrefix}${PushRelayProtocol.REGISTER_DEVICE_PATH}",
            authToken = null,
            requestBody = bodyBytes,
        )
        return try {
            PushRelayProtocol.parseDeviceRegistrationResponse(responseBody)
        } catch (ex: PushRelayProtocolException) {
            throw PushRelayHttpException(code = ex.code, statusCode = 200, message = ex.code)
        }
    }

    /**
     * Rotates the registered FCM device token via `PUT <lanePrefix>/v1/device` with `Authorization: Bearer <ownerToken>`.
     */
    fun updateDeviceToken(
        relayUrl: String,
        ownerToken: String,
        spec: PushRegistrationSpec,
    ): DeviceRegistrationResponse {
        val baseUrl = validateRelayBaseUrl(relayUrl)
        validateAuthToken(ownerToken)
        val payloadJson = try {
            PushRelayProtocol.encodeDeviceUpdateRequest(spec = spec)
        } catch (_: IllegalArgumentException) {
            throw PushRelayHttpException(code = "invalid_request", message = "Invalid device token update payload")
        }
        val bodyBytes = payloadJson.toByteArray(Charsets.UTF_8)
        val responseBody = executeRequest(
            method = "PUT",
            urlString = "$baseUrl${spec.lanePrefix}${PushRelayProtocol.UPDATE_DEVICE_PATH}",
            authToken = ownerToken,
            requestBody = bodyBytes,
        )
        return try {
            PushRelayProtocol.parseDeviceRegistrationResponse(responseBody)
        } catch (ex: PushRelayProtocolException) {
            throw PushRelayHttpException(code = ex.code, statusCode = 200, message = ex.code)
        }
    }

    /**
     * Requests a short-lived one-time pairing code from the relay (`POST <lanePrefix>/v1/pair`)
     * for handing to `shinphony-hook pair` over SSH.
     */
    fun requestPairingCode(
        relayUrl: String,
        ownerToken: String,
        hostId: String,
        lanePrefix: String = "",
    ): PairCodeResponse {
        val baseUrl = validateRelayBaseUrl(relayUrl)
        validateAuthToken(ownerToken)
        val payloadJson = try {
            PushRelayProtocol.encodePairRequest(hostId)
        } catch (_: IllegalArgumentException) {
            throw PushRelayHttpException(code = "invalid_request", message = "Invalid pair request")
        }
        val responseBody = executeRequest(
            method = "POST",
            urlString = "$baseUrl$lanePrefix${PushRelayProtocol.PAIR_PATH}",
            authToken = ownerToken,
            requestBody = payloadJson.toByteArray(Charsets.UTF_8),
        )
        return try {
            PushRelayProtocol.parsePairResponse(responseBody)
        } catch (ex: PushRelayProtocolException) {
            throw PushRelayHttpException(code = ex.code, statusCode = 200, message = ex.code)
        }
    }

    /**
     * Fetches and decrypts offline sealed inventory snapshots on demand using per-host `hostRef` key lookup
     * (cold start, explicit user refresh, or FCM wake — never polled in the background).
     */
    fun fetchOfflineInventory(
        relayUrl: String,
        authToken: String,
        keyLookup: (hostRef: String) -> Pair<String?, SensitiveKeyMaterial>?,
        lanePrefix: String = "",
    ): List<RelayOfflineInventorySnapshot> {
        val baseUrl = validateRelayBaseUrl(relayUrl)
        validateAuthToken(authToken)
        val responseBody = executeRequest(
            method = "GET",
            urlString = "$baseUrl$lanePrefix${PushRelayProtocol.INVENTORY_PATH}",
            authToken = authToken,
            requestBody = null,
        )
        return try {
            PushRelayProtocol.decryptInventoryResponse(
                json = responseBody,
                keyLookup = keyLookup,
            )
        } catch (ex: PushRelayProtocolException) {
            throw PushRelayHttpException(code = ex.code, statusCode = 200, message = ex.code)
        }
    }

    /**
     * Fetches and decrypts offline sealed inventory snapshots using a single key.
     */
    fun fetchOfflineInventory(
        relayUrl: String,
        authToken: String,
        privateKeySeed: SensitiveKeyMaterial,
        recipientPublicKey: ByteArray? = null,
        lanePrefix: String = "",
    ): List<RelayOfflineInventorySnapshot> {
        val baseUrl = validateRelayBaseUrl(relayUrl)
        validateAuthToken(authToken)
        val responseBody = executeRequest(
            method = "GET",
            urlString = "$baseUrl$lanePrefix${PushRelayProtocol.INVENTORY_PATH}",
            authToken = authToken,
            requestBody = null,
        )
        return try {
            PushRelayProtocol.decryptInventoryResponse(
                json = responseBody,
                privateKeySeed = privateKeySeed,
                recipientPublicKey = recipientPublicKey,
            )
        } catch (ex: PushRelayProtocolException) {
            throw PushRelayHttpException(code = ex.code, statusCode = 200, message = ex.code)
        }
    }

    private fun executeRequest(
        method: String,
        urlString: String,
        authToken: String?,
        requestBody: ByteArray?,
    ): String {
        val connection = try {
            (URL(urlString).openConnection() as HttpURLConnection)
        } catch (_: IOException) {
            throw PushRelayHttpException(code = "network_error", message = "Unable to open relay connection")
        }
        try {
            connection.requestMethod = method
            connection.connectTimeout = connectTimeoutMs
            connection.readTimeout = readTimeoutMs
            connection.instanceFollowRedirects = false
            connection.useCaches = false
            connection.setRequestProperty("Accept", "application/json")
            if (!authToken.isNullOrBlank()) {
                connection.setRequestProperty("Authorization", "Bearer $authToken")
            }
            if (requestBody != null) {
                connection.doOutput = true
                connection.setFixedLengthStreamingMode(requestBody.size)
                connection.setRequestProperty("Content-Type", "application/json; charset=utf-8")
                connection.setRequestProperty("Content-Length", requestBody.size.toString())
                connection.outputStream.use { it.write(requestBody) }
            }

            val status = connection.responseCode
            if (status in 300..399) {
                throw PushRelayHttpException(
                    code = "redirect_refused",
                    statusCode = status,
                    message = "Relay redirect refused",
                )
            }
            if (status !in 200..299) {
                val retryAfter = connection.getHeaderField("Retry-After")?.trim()?.toLongOrNull()
                drainBounded(connection.errorStream)
                throw when (status) {
                    401 -> PushRelayHttpException("unauthorized", statusCode = status)
                    403 -> PushRelayHttpException("forbidden", statusCode = status)
                    429 -> PushRelayHttpException("rate_limited", statusCode = status, retryAfterSeconds = retryAfter)
                    else -> PushRelayHttpException("http_error", statusCode = status)
                }
            }
            val bytes = readBounded(connection.inputStream, PushRelayProtocol.MAX_RESPONSE_BYTES)
            return String(bytes, Charsets.UTF_8)
        } catch (ex: PushRelayHttpException) {
            throw ex
        } catch (_: IOException) {
            throw PushRelayHttpException(code = "network_error", message = "Relay network request failed")
        } catch (_: SecurityException) {
            throw PushRelayHttpException(code = "network_error", message = "Relay connection blocked")
        } finally {
            connection.disconnect()
        }
    }

    private fun validateRelayBaseUrl(relayUrl: String): String = try {
        PushRelayProtocol.validateRelayUrl(relayUrl)
    } catch (ex: PushRelayProtocolException) {
        throw PushRelayHttpException(code = ex.code, message = ex.code)
    }

    private fun validateAuthToken(authToken: String) {
        if (authToken.isBlank() || authToken.length > MAX_AUTH_TOKEN_LENGTH || authToken.any { it.code <= 0x20 || it.code == 0x7F }) {
            throw PushRelayHttpException(code = "invalid_request", message = "Invalid relay auth token")
        }
    }

    private fun readBounded(stream: InputStream?, maxBytes: Int): ByteArray {
        if (stream == null) return ByteArray(0)
        stream.use { input ->
            val out = ByteArrayOutputStream()
            val buffer = ByteArray(4_096)
            var total = 0
            while (true) {
                val read = input.read(buffer)
                if (read < 0) break
                total += read
                if (total > maxBytes) {
                    throw PushRelayHttpException(code = "oversized_response", statusCode = 200)
                }
                out.write(buffer, 0, read)
            }
            return out.toByteArray()
        }
    }

    private fun drainBounded(stream: InputStream?) {
        if (stream == null) return
        try {
            stream.use { input ->
                val buffer = ByteArray(1_024)
                var remaining = 8_192
                while (remaining > 0) {
                    val read = input.read(buffer, 0, minOf(buffer.size, remaining))
                    if (read < 0) break
                    remaining -= read
                }
            }
        } catch (_: IOException) {
            // Best-effort drain only.
        }
    }

    override fun toString(): String =
        "PushRelayHttpClient(connectTimeoutMs=$connectTimeoutMs, readTimeoutMs=$readTimeoutMs)"

    companion object {
        const val DEFAULT_CONNECT_TIMEOUT_MS: Int = 10_000
        const val DEFAULT_READ_TIMEOUT_MS: Int = 15_000
        private const val MAX_AUTH_TOKEN_LENGTH: Int = 512
    }
}
