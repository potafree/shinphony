package net.potafree.shinphony.core.pairing

import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.withContext
import java.io.ByteArrayOutputStream
import java.net.HttpURLConnection
import java.net.URI

interface PairingRelayTransport {
    suspend fun post(path: String, auth: String?, bodyJson: String): String
}

class HttpPairingRelayTransport(
    private val baseUrl: String,
    private val connectTimeoutMs: Int = DEFAULT_CONNECT_TIMEOUT_MS,
    private val readTimeoutMs: Int = DEFAULT_READ_TIMEOUT_MS,
    private val maxResponseBytes: Int = DEFAULT_MAX_RESPONSE_BYTES,
    private val allowInsecureLoopback: Boolean = false,
) : PairingRelayTransport {
    override suspend fun post(path: String, auth: String?, bodyJson: String): String =
        withContext(Dispatchers.IO) {
            if (!path.startsWith("/") || path.contains("..") || path.contains("://")) {
                throw PairingException.TransportFailure(reason = "invalid_path")
            }
            val normalizedBase = baseUrl.trimEnd('/')
            val uri = runCatching { URI("$normalizedBase$path") }.getOrNull()
                ?: throw PairingException.TransportFailure(reason = "invalid_url")
            val scheme = uri.scheme?.lowercase()
            val isLoopback = uri.host == "127.0.0.1" || uri.host == "localhost" || uri.host == "::1"
            if (scheme != "https" && !(allowInsecureLoopback && scheme == "http" && isLoopback)) {
                throw PairingException.TransportFailure(reason = "insecure_scheme")
            }
            val connection = (uri.toURL().openConnection() as HttpURLConnection)
            try {
                connection.requestMethod = "POST"
                connection.instanceFollowRedirects = false
                connection.useCaches = false
                connection.connectTimeout = connectTimeoutMs
                connection.readTimeout = readTimeoutMs
                connection.doOutput = true
                connection.setRequestProperty("Content-Type", "application/json; charset=utf-8")
                connection.setRequestProperty("Accept", "application/json")
                if (auth != null) {
                    connection.setRequestProperty("Authorization", "Bearer $auth")
                }
                val requestBytes = bodyJson.toByteArray(Charsets.UTF_8)
                connection.setFixedLengthStreamingMode(requestBytes.size)
                connection.outputStream.use { it.write(requestBytes) }

                val code = connection.responseCode
                if (code !in 200..299) {
                    throw PairingException.TransportFailure(statusCode = code, reason = "http_$code")
                }
                val stream = connection.inputStream
                    ?: throw PairingException.TransportFailure(statusCode = code, reason = "empty_body")
                stream.use { readBoundedUtf8(it, maxResponseBytes) }
            } catch (ex: PairingException) {
                throw ex
            } catch (_: Throwable) {
                throw PairingException.TransportFailure(reason = "network_error")
            } finally {
                connection.disconnect()
            }
        }

    private fun readBoundedUtf8(stream: java.io.InputStream, limit: Int): String {
        val out = ByteArrayOutputStream()
        val buf = ByteArray(1024)
        var total = 0
        while (true) {
            val read = stream.read(buf)
            if (read == -1) break
            total += read
            if (total > limit) throw PairingException.TransportFailure(reason = "response_too_large")
            out.write(buf, 0, read)
        }
        return out.toByteArray().toString(Charsets.UTF_8)
    }

    companion object {
        const val DEFAULT_CONNECT_TIMEOUT_MS: Int = 10_000
        const val DEFAULT_READ_TIMEOUT_MS: Int = 15_000
        const val DEFAULT_MAX_RESPONSE_BYTES: Int = 16_384
    }
}
