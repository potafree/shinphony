package net.potafree.shinphony.feature.settings

import java.io.BufferedInputStream
import java.io.ByteArrayOutputStream
import java.net.InetAddress
import java.net.ServerSocket
import java.net.Socket
import java.util.concurrent.atomic.AtomicBoolean
import kotlinx.coroutines.test.runTest
import net.potafree.shinphony.core.models.voice.VoiceCloudConfig
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.RobolectricTestRunner
import org.robolectric.annotation.Config

@RunWith(RobolectricTestRunner::class)
@Config(sdk = [35])
class VoiceCloudClientTest {

    @Test
    fun postsMultipartFormDataToLoopbackServerAndParsesTranscript() = runTest {
        var capturedAuth = ""
        var capturedContentType = ""
        var capturedBody = ""
        var capturedMethod = ""

        val server = LoopbackHttpServer { req ->
            capturedMethod = req.method
            capturedAuth = req.headers["authorization"].orEmpty()
            capturedContentType = req.headers["content-type"].orEmpty()
            capturedBody = req.body.toString(Charsets.ISO_8859_1)
            200 to """{"text":"hello from \"whisper\"\nこんにちは"}"""
        }
        try {
            val port = server.port
            val fakeKey = "sk-" + "loopback-test-key-98765"
            val config = VoiceCloudConfig(
                endpointUrl = "http://127.0.0.1:$port/v1/audio/transcriptions",
                model = "whisper-1",
                languageHint = "en",
            )
            val client = VoiceCloudClient()
            val result = client.transcribe(
                VoiceTranscriptionRequest(
                    config = config,
                    apiKey = fakeKey,
                    audioBytes = "FAKE-AUDIO-BYTES".toByteArray(Charsets.US_ASCII),
                    fileName = "clip.m4a",
                    contentType = "audio/mp4",
                ),
            )

            assertTrue(result is VoiceTranscriptionResult.Success)
            assertEquals("hello from \"whisper\"\nこんにちは", (result as VoiceTranscriptionResult.Success).text)
            assertEquals("POST", capturedMethod)
            assertEquals("Bearer $fakeKey", capturedAuth)
            assertTrue(capturedContentType.startsWith("multipart/form-data; boundary="))
            assertTrue(capturedBody.contains("name=\"model\""))
            assertTrue(capturedBody.contains("whisper-1"))
            assertTrue(capturedBody.contains("name=\"language\""))
            assertTrue(capturedBody.contains("name=\"file\"; filename=\"clip.m4a\""))
            assertTrue(capturedBody.contains("FAKE-AUDIO-BYTES"))
        } finally {
            server.close()
        }
    }

    @Test
    fun rewriteRequiresExplicitOptInAndPostsToSameProviderChatEndpoint() = runTest {
        var requests = 0
        var path = ""
        var body = ""
        val server = LoopbackHttpServer { req ->
            requests++
            path = req.path
            body = req.body.toString(Charsets.UTF_8)
            200 to """{"choices":[{"message":{"content":"git status"}}]}"""
        }
        try {
            val config = VoiceCloudConfig(endpointUrl = "http://127.0.0.1:${server.port}/v1/audio/transcriptions")
            val client = VoiceCloudClient()
            assertEquals(null, client.rewrite("get status", config, null))
            assertEquals(0, requests)
            assertEquals("git status", client.rewrite("get status", config.copy(rewriteEnabled = true, rewriteModel = "test-chat"), null))
            assertEquals(1, requests)
            assertEquals("/v1/chat/completions", path)
            assertTrue(body.contains("test-chat"))
            assertTrue(body.contains("get status"))
        } finally {
            server.close()
        }
    }

    @Test
    fun rejectsNonHttpsNonLoopbackEndpointWithoutSendingRequest() = runTest {
        val config = VoiceCloudConfig(
            endpointUrl = "http://api.example.test/v1/audio/transcriptions",
            model = "whisper-1",
        )
        val result = VoiceCloudClient().transcribe(
            VoiceTranscriptionRequest(
                config = config,
                apiKey = "sk-" + "should-never-leave",
                audioBytes = byteArrayOf(1, 2, 3),
            ),
        )
        assertTrue(result is VoiceTranscriptionResult.Failure)
        assertEquals(VoiceCloudErrorKind.INVALID_ENDPOINT, (result as VoiceTranscriptionResult.Failure).kind)
    }

    @Test
    fun returnsRedactedErrorOnHttpFailureAndRedactsToString() = runTest {
        val fakeKey = "sk-" + "secret-must-be-redacted"
        val server = LoopbackHttpServer {
            401 to """{"error":{"message":"Unauthorized for key $fakeKey"}}"""
        }
        try {
            val port = server.port
            val request = VoiceTranscriptionRequest(
                config = VoiceCloudConfig(endpointUrl = "http://127.0.0.1:$port/v1/audio/transcriptions"),
                apiKey = fakeKey,
                audioBytes = "SECRET-AUDIO".toByteArray(Charsets.US_ASCII),
            )
            assertFalse(request.toString().contains(fakeKey))
            assertFalse(request.toString().contains("SECRET-AUDIO"))
            assertTrue(request.toString().contains("[REDACTED]"))

            val result = VoiceCloudClient().transcribe(request)
            assertTrue(result is VoiceTranscriptionResult.Failure)
            result as VoiceTranscriptionResult.Failure
            assertEquals(VoiceCloudErrorKind.HTTP_ERROR, result.kind)
            assertEquals(401, result.statusCode)
            assertFalse(result.toString().contains(fakeKey))
        } finally {
            server.close()
        }
    }

    @Test
    fun round2_p1d_rejectsControlCharsInApiKeyWithoutOpeningConnection() = runTest {
        var hitCount = 0
        val server = LoopbackHttpServer {
            hitCount++
            200 to """{"text":"should never run"}"""
        }
        try {
            val result = VoiceCloudClient().transcribe(
                VoiceTranscriptionRequest(
                    config = VoiceCloudConfig(endpointUrl = "http://127.0.0.1:${server.port}/v1/audio/transcriptions"),
                    apiKey = "sk-valid\r\nX-Injected: evil",
                    audioBytes = byteArrayOf(1, 2, 3, 4),
                ),
            )
            assertTrue("Expected Failure for CRLF apiKey, got $result", result is VoiceTranscriptionResult.Failure)
            assertEquals("Server must not be contacted when apiKey has control chars", 0, hitCount)
        } finally {
            server.close()
        }
    }

    private data class RecordedRequest(
        val method: String,
        val path: String,
        val headers: Map<String, String>,
        val body: ByteArray,
    )

    private class LoopbackHttpServer(
        private val handler: (RecordedRequest) -> Pair<Int, String>,
    ) : AutoCloseable {
        private val running = AtomicBoolean(true)
        private val serverSocket = ServerSocket(0, 8, InetAddress.getByName("127.0.0.1"))
        val port: Int get() = serverSocket.localPort
        private val thread = Thread {
            while (running.get()) {
                val socket = runCatching { serverSocket.accept() }.getOrNull() ?: break
                socket.use { handle(it) }
            }
        }.apply {
            isDaemon = true
            start()
        }

        private fun handle(socket: Socket) {
            val input = BufferedInputStream(socket.getInputStream())
            val requestLine = readLine(input) ?: return
            val parts = requestLine.split(" ")
            val method = parts.getOrNull(0).orEmpty()
            val path = parts.getOrNull(1).orEmpty()
            val headers = LinkedHashMap<String, String>()
            while (true) {
                val line = readLine(input) ?: break
                if (line.isEmpty()) break
                val colon = line.indexOf(':')
                if (colon > 0) {
                    headers[line.substring(0, colon).trim().lowercase()] = line.substring(colon + 1).trim()
                }
            }
            val contentLength = headers["content-length"]?.toIntOrNull() ?: 0
            val body = ByteArray(contentLength)
            var offset = 0
            while (offset < contentLength) {
                val read = input.read(body, offset, contentLength - offset)
                if (read <= 0) break
                offset += read
            }
            val (status, json) = handler(RecordedRequest(method, path, headers, body))
            val payload = json.toByteArray(Charsets.UTF_8)
            val reason = if (status in 200..299) "OK" else "Error"
            val responseHeader = buildString {
                append("HTTP/1.1 $status $reason\r\n")
                append("Content-Type: application/json\r\n")
                append("Content-Length: ${payload.size}\r\n")
                append("Connection: close\r\n")
                append("\r\n")
            }.toByteArray(Charsets.US_ASCII)
            socket.getOutputStream().apply {
                write(responseHeader)
                write(payload)
                flush()
            }
        }

        private fun readLine(input: BufferedInputStream): String? {
            val out = ByteArrayOutputStream()
            while (true) {
                val b = input.read()
                if (b == -1) return if (out.size() == 0) null else out.toString("US-ASCII")
                if (b == '\n'.code) break
                if (b != '\r'.code) out.write(b)
            }
            return out.toString("US-ASCII")
        }

        override fun close() {
            running.set(false)
            runCatching { serverSocket.close() }
            thread.join(1_000)
        }
    }
}
