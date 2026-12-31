package net.potafree.shinphony.feature.settings

import java.io.ByteArrayOutputStream
import java.io.IOException
import java.io.InputStream
import java.net.HttpURLConnection
import java.net.SocketTimeoutException
import java.net.URL
import java.net.URI
import kotlinx.coroutines.runInterruptible
import org.json.JSONArray
import java.util.UUID
import kotlinx.coroutines.CoroutineDispatcher
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.withContext
import net.potafree.shinphony.core.models.voice.VoiceCloudConfig
import org.json.JSONException
import org.json.JSONObject

enum class VoiceCloudErrorKind {
    INVALID_ENDPOINT,
    AUDIO_EMPTY,
    AUDIO_TOO_LARGE,
    TIMEOUT,
    NETWORK_ERROR,
    HTTP_ERROR,
    INVALID_RESPONSE,
}

data class VoiceTranscriptionRequest(
    val config: VoiceCloudConfig,
    val apiKey: String?,
    val audioBytes: ByteArray,
    val fileName: String = "audio.m4a",
    val contentType: String = "audio/mp4",
) {
    override fun toString(): String =
        "VoiceTranscriptionRequest(model=${config.model}, languageHint=${config.languageHint}, " +
            "audioBytes=${audioBytes.size}, fileName=$fileName, " +
            "apiKey=${if (!apiKey.isNullOrBlank()) "[REDACTED]" else "none"}, audio=[REDACTED])"

    override fun equals(other: Any?): Boolean =
        other is VoiceTranscriptionRequest &&
            config == other.config &&
            apiKey == other.apiKey &&
            audioBytes.contentEquals(other.audioBytes) &&
            fileName == other.fileName &&
            contentType == other.contentType

    override fun hashCode(): Int {
        var result = config.hashCode()
        result = 31 * result + (apiKey?.hashCode() ?: 0)
        result = 31 * result + audioBytes.contentHashCode()
        result = 31 * result + fileName.hashCode()
        result = 31 * result + contentType.hashCode()
        return result
    }
}

sealed interface VoiceTranscriptionResult {
    data class Success(val text: String) : VoiceTranscriptionResult {
        override fun toString(): String = "VoiceTranscriptionResult.Success(length=${text.length})"
    }

    data class Failure(
        val kind: VoiceCloudErrorKind,
        val statusCode: Int? = null,
        val message: String = kind.name,
    ) : VoiceTranscriptionResult {
        override fun toString(): String =
            "VoiceTranscriptionResult.Failure(kind=$kind, statusCode=$statusCode, message=[REDACTED])"
    }
}

/**
 * Pure native [HttpURLConnection] multipart/form-data client for OpenAI-compatible Whisper endpoints.
 * Zero OkHttp/Retrofit dependencies. Enforces HTTPS (except loopback test URLs), explicit timeouts,
 * fixed-length streaming multipart upload, and redacted error/toString output.
 */
class VoiceCloudClient(
    private val connectTimeoutMs: Int = DEFAULT_CONNECT_TIMEOUT_MS,
    private val readTimeoutMs: Int = DEFAULT_READ_TIMEOUT_MS,
    private val ioDispatcher: CoroutineDispatcher = Dispatchers.IO,
) {
    suspend fun transcribe(request: VoiceTranscriptionRequest): VoiceTranscriptionResult =
        withContext(ioDispatcher) {
            val config = request.config.normalized()
            if (!config.isValidEndpoint()) {
                return@withContext VoiceTranscriptionResult.Failure(
                    kind = VoiceCloudErrorKind.INVALID_ENDPOINT,
                    message = "Endpoint URL must use HTTPS (or loopback HTTP for local testing).",
                )
            }
            if (request.audioBytes.isEmpty()) {
                return@withContext VoiceTranscriptionResult.Failure(
                    kind = VoiceCloudErrorKind.AUDIO_EMPTY,
                    message = "Audio payload is empty.",
                )
            }
            if (request.audioBytes.size > MAX_AUDIO_BYTES) {
                return@withContext VoiceTranscriptionResult.Failure(
                    kind = VoiceCloudErrorKind.AUDIO_TOO_LARGE,
                    message = "Audio payload exceeds 25 MiB limit.",
                )
            }
            val sanitizedApiKey = request.apiKey?.trim()?.takeIf { it.isNotEmpty() }
            if (sanitizedApiKey != null && sanitizedApiKey.any { it.code <= 0x20 || it.code == 0x7F }) {
                return@withContext VoiceTranscriptionResult.Failure(
                    kind = VoiceCloudErrorKind.INVALID_ENDPOINT,
                    message = "API key contains disallowed control characters.",
                )
            }

            val boundary = "----ShinphonyBoundary${UUID.randomUUID().toString().replace("-", "")}"
            val body = buildMultipartBody(
                boundary = boundary,
                model = config.model,
                languageHint = config.languageHint,
                fileName = sanitizeHeaderToken(request.fileName.ifBlank { "audio.m4a" }),
                contentType = sanitizeHeaderToken(request.contentType.ifBlank { "audio/mp4" }),
                audioBytes = request.audioBytes,
            )

            var connection: HttpURLConnection? = null
            try {
                val url = URL(config.endpointUrl)
                connection = (url.openConnection() as HttpURLConnection).apply {
                    requestMethod = "POST"
                    doOutput = true
                    doInput = true
                    useCaches = false
                    instanceFollowRedirects = false
                    connectTimeout = connectTimeoutMs
                    readTimeout = readTimeoutMs
                    setRequestProperty("Content-Type", "multipart/form-data; boundary=$boundary")
                    setRequestProperty("Accept", "application/json")
                    if (sanitizedApiKey != null) {
                        setRequestProperty("Authorization", "Bearer $sanitizedApiKey")
                    }
                    setFixedLengthStreamingMode(body.size)
                }

                connection.outputStream.use { out ->
                    out.write(body)
                    out.flush()
                }

                val statusCode = connection.responseCode
                if (statusCode !in 200..299) {
                    // Drain error stream bounded quietly without leaking secret server echoes.
                    drainBounded(connection.errorStream, MAX_ERROR_BYTES)
                    return@withContext VoiceTranscriptionResult.Failure(
                        kind = VoiceCloudErrorKind.HTTP_ERROR,
                        statusCode = statusCode,
                        message = "Cloud transcription failed (HTTP $statusCode).",
                    )
                }

                val responseBytes = readBounded(connection.inputStream, MAX_RESPONSE_BYTES)
                    ?: return@withContext VoiceTranscriptionResult.Failure(
                        kind = VoiceCloudErrorKind.INVALID_RESPONSE,
                        statusCode = statusCode,
                        message = "Response payload exceeds size limit.",
                    )
                val responseText = responseBytes.toString(Charsets.UTF_8)
                val transcript = parseJsonTextField(responseText)
                    ?: return@withContext VoiceTranscriptionResult.Failure(
                        kind = VoiceCloudErrorKind.INVALID_RESPONSE,
                        statusCode = statusCode,
                        message = "Response JSON did not contain a valid text field.",
                    )
                VoiceTranscriptionResult.Success(transcript)
            } catch (_: SocketTimeoutException) {
                VoiceTranscriptionResult.Failure(
                    kind = VoiceCloudErrorKind.TIMEOUT,
                    message = "Cloud transcription request timed out.",
                )
            } catch (_: IOException) {
                VoiceTranscriptionResult.Failure(
                    kind = VoiceCloudErrorKind.NETWORK_ERROR,
                    message = "Network error during cloud transcription.",
                )
            } catch (_: RuntimeException) {
                VoiceTranscriptionResult.Failure(
                    kind = VoiceCloudErrorKind.INVALID_RESPONSE,
                    message = "Unexpected error during cloud transcription.",
                )
            } finally {
                connection?.disconnect()
            }
        }

    /** Explicit opt-in rewrite using the same provider's OpenAI-compatible chat endpoint. */
    suspend fun rewrite(transcript: String, config: VoiceCloudConfig, apiKey: String?): String? =
        runInterruptible(ioDispatcher) {
            if (!config.rewriteEnabled || !config.isValidEndpoint() || transcript.isBlank()) return@runInterruptible null
            val uri = URI(config.normalized().endpointUrl)
            val path = uri.path ?: return@runInterruptible null
            if (!path.endsWith("/audio/transcriptions")) return@runInterruptible null
            val endpoint = URI(uri.scheme, null, uri.host, uri.port,
                path.removeSuffix("/audio/transcriptions") + "/chat/completions", null, null)
            val key = apiKey?.trim()?.takeIf { it.isNotEmpty() }
            if (key != null && key.any { it.code <= 0x20 || it.code == 0x7F }) return@runInterruptible null
            val body = JSONObject().apply {
                put("model", config.rewriteModel)
                put("messages", JSONArray()
                    .put(JSONObject().put("role", "system").put("content",
                        "Correct obvious speech transcription mistakes. Preserve the speaker's meaning and language. Return only the revised text."))
                    .put(JSONObject().put("role", "user").put("content", transcript)))
            }.toString().toByteArray(Charsets.UTF_8)
            val connection = endpoint.toURL().openConnection() as HttpURLConnection
            try {
                connection.requestMethod = "POST"
                connection.doOutput = true
                connection.instanceFollowRedirects = false
                connection.connectTimeout = connectTimeoutMs
                connection.readTimeout = readTimeoutMs
                connection.setRequestProperty("Content-Type", "application/json")
                if (key != null) connection.setRequestProperty("Authorization", "Bearer $key")
                connection.setFixedLengthStreamingMode(body.size)
                connection.outputStream.use { it.write(body) }
                if (connection.responseCode !in 200..299) return@runInterruptible null
                val response = readBounded(connection.inputStream, MAX_RESPONSE_BYTES) ?: return@runInterruptible null
                JSONObject(response.toString(Charsets.UTF_8)).optJSONArray("choices")
                    ?.optJSONObject(0)?.optJSONObject("message")?.optString("content")
                    ?.trim()?.takeIf { it.isNotBlank() }
            } finally {
                connection.disconnect()
            }
        }

    override fun toString(): String =
        "VoiceCloudClient(connectTimeoutMs=$connectTimeoutMs, readTimeoutMs=$readTimeoutMs)"

    private fun buildMultipartBody(
        boundary: String,
        model: String,
        languageHint: String,
        fileName: String,
        contentType: String,
        audioBytes: ByteArray,
    ): ByteArray {
        val out = ByteArrayOutputStream(audioBytes.size + 512)
        val crlf = "\r\n"

        fun writeTextPart(name: String, value: String) {
            out.write("--$boundary$crlf".toByteArray(Charsets.US_ASCII))
            out.write("Content-Disposition: form-data; name=\"$name\"$crlf$crlf".toByteArray(Charsets.US_ASCII))
            out.write(value.toByteArray(Charsets.UTF_8))
            out.write(crlf.toByteArray(Charsets.US_ASCII))
        }

        writeTextPart("model", model)
        if (languageHint.isNotBlank()) {
            writeTextPart("language", languageHint)
        }

        out.write("--$boundary$crlf".toByteArray(Charsets.US_ASCII))
        out.write(
            "Content-Disposition: form-data; name=\"file\"; filename=\"$fileName\"$crlf".toByteArray(Charsets.US_ASCII),
        )
        out.write("Content-Type: $contentType$crlf$crlf".toByteArray(Charsets.US_ASCII))
        out.write(audioBytes)
        out.write(crlf.toByteArray(Charsets.US_ASCII))
        out.write("--$boundary--$crlf".toByteArray(Charsets.US_ASCII))
        return out.toByteArray()
    }

    private fun sanitizeHeaderToken(raw: String): String =
        raw.replace("\r", "").replace("\n", "").replace("\"", "")

    /**
     * Minimal dependency-free JSON string field extractor supporting escapes and \uXXXX sequences.
     */
    internal fun extractJsonStringField(json: String, fieldName: String): String? {
        val keyPattern = Regex("\"${Regex.escape(fieldName)}\"\\s*:\\s*\"")
        val match = keyPattern.find(json) ?: return null
        var idx = match.range.last + 1
        val out = StringBuilder()
        while (idx < json.length) {
            val c = json[idx]
            when (c) {
                '"' -> return out.toString()
                '\\' -> {
                    if (idx + 1 >= json.length) return null
                    when (val esc = json[idx + 1]) {
                        '"', '\\', '/' -> out.append(esc)
                        'b' -> out.append('\b')
                        'f' -> out.append('\u000C')
                        'n' -> out.append('\n')
                        'r' -> out.append('\r')
                        't' -> out.append('\t')
                        'u' -> {
                            if (idx + 5 >= json.length) return null
                            val hex = json.substring(idx + 2, idx + 6)
                            val code = hex.toIntOrNull(16) ?: return null
                            out.append(code.toChar())
                            idx += 4
                        }
                        else -> return null
                    }
                    idx += 2
                }
                else -> {
                    out.append(c)
                    idx++
                }
            }
        }
        return null
    }

    private fun parseJsonTextField(json: String): String? = try {
        val obj = JSONObject(json)
        if (!obj.has("text") || obj.isNull("text")) {
            null
        } else {
            obj.opt("text") as? String
        }
    } catch (_: JSONException) {
        null
    } catch (ex: RuntimeException) {
        // Plain JVM unit tests run against Android's stub android.jar where org.json throws "not mocked".
        if (ex.message?.contains("not mocked", ignoreCase = true) == true) {
            extractJsonStringField(json, "text")
        } else {
            null
        }
    }

    private fun readBounded(stream: InputStream?, maxBytes: Int): ByteArray? {
        if (stream == null) return ByteArray(0)
        stream.use { input ->
            val out = ByteArrayOutputStream()
            val buf = ByteArray(4 * 1024)
            var total = 0
            while (true) {
                val read = input.read(buf)
                if (read < 0) break
                total += read
                if (total > maxBytes) return null
                out.write(buf, 0, read)
            }
            return out.toByteArray()
        }
    }

    private fun drainBounded(stream: InputStream?, maxBytes: Int) {
        if (stream == null) return
        runCatching {
            stream.use { input ->
                val buf = ByteArray(1024)
                var remaining = maxBytes
                while (remaining > 0) {
                    val read = input.read(buf, 0, minOf(buf.size, remaining))
                    if (read < 0) break
                    remaining -= read
                }
            }
        }
    }

    companion object {
        const val DEFAULT_CONNECT_TIMEOUT_MS: Int = 15_000
        const val DEFAULT_READ_TIMEOUT_MS: Int = 30_000
        const val MAX_AUDIO_BYTES: Int = 25 * 1024 * 1024
        const val MAX_RESPONSE_BYTES: Int = 256 * 1024
        const val MAX_ERROR_BYTES: Int = 8 * 1024
    }
}
