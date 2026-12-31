package net.potafree.shinphony.platform.push

import java.io.BufferedInputStream
import java.io.ByteArrayOutputStream
import java.io.IOException
import java.net.InetAddress
import java.net.ServerSocket
import java.util.concurrent.atomic.AtomicBoolean
import java.util.concurrent.atomic.AtomicReference
import net.potafree.shinphony.core.notify.PushPayloadCrypto
import net.potafree.shinphony.core.notify.PushRegistrationSpec
import net.potafree.shinphony.core.notify.PushRelayProtocol
import net.potafree.shinphony.core.notify.SensitiveKeyMaterial
import net.potafree.shinphony.core.notify.X25519
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertTrue
import org.junit.Assert.fail
import org.junit.Test

class PushRelayHttpClientTest {
    private val validFcmToken = "dK7_aB9c:APA91b" + "X".repeat(120) + "-0123456789"
    private val authToken = "owner_token_0123456789abcdef_ABCDEFGHIJKLMN"
    private val hostRef = "A5MFjVveSmFFyXjgEwCOLa"

    private fun withLoopbackServer(
        handler: (method: String, path: String, headers: Map<String, String>, body: String) -> Triple<Int, Map<String, String>, String>,
        block: (baseUrl: String) -> Unit,
    ) {
        val server = ServerSocket(0, 8, InetAddress.getByName("127.0.0.1"))
        val running = AtomicBoolean(true)
        val worker = Thread {
            while (running.get() && !server.isClosed) {
                val socket = try {
                    server.accept()
                } catch (_: IOException) {
                    break
                }
                socket.use { sock ->
                    val input = BufferedInputStream(sock.getInputStream())
                    val requestLine = readAsciiLine(input) ?: return@use
                    val parts = requestLine.split(' ')
                    val method = parts.getOrElse(0) { "" }
                    val path = parts.getOrElse(1) { "/" }.substringBefore('?')
                    val headers = linkedMapOf<String, String>()
                    while (true) {
                        val line = readAsciiLine(input) ?: break
                        if (line.isEmpty()) break
                        val colon = line.indexOf(':')
                        if (colon > 0) {
                            headers[line.substring(0, colon).trim().lowercase()] =
                                line.substring(colon + 1).trim()
                        }
                    }
                    val contentLength = headers["content-length"]?.toIntOrNull() ?: 0
                    val bodyBytes = ByteArray(contentLength)
                    var readTotal = 0
                    while (readTotal < contentLength) {
                        val n = input.read(bodyBytes, readTotal, contentLength - readTotal)
                        if (n <= 0) break
                        readTotal += n
                    }
                    val (status, respHeaders, respBody) = handler(
                        method,
                        path,
                        headers,
                        String(bodyBytes, 0, readTotal, Charsets.UTF_8),
                    )
                    val outBytes = respBody.toByteArray(Charsets.UTF_8)
                    val headerBuf = StringBuilder()
                        .append("HTTP/1.1 ").append(status).append(" OK\r\n")
                        .append("Content-Length: ").append(outBytes.size).append("\r\n")
                        .append("Connection: close\r\n")
                    for ((k, v) in respHeaders) {
                        headerBuf.append(k).append(": ").append(v).append("\r\n")
                    }
                    headerBuf.append("\r\n")
                    val output = sock.getOutputStream()
                    output.write(headerBuf.toString().toByteArray(Charsets.US_ASCII))
                    output.write(outBytes)
                    output.flush()
                }
            }
        }.apply {
            isDaemon = true
            name = "push-relay-loopback-test"
            start()
        }
        try {
            block("http://127.0.0.1:${server.localPort}")
        } finally {
            running.set(false)
            runCatching { server.close() }
            worker.join(2_000L)
        }
    }

    private fun readAsciiLine(input: BufferedInputStream): String? {
        val out = ByteArrayOutputStream()
        var sawAny = false
        while (true) {
            val b = input.read()
            if (b == -1) return if (sawAny) out.toString(Charsets.US_ASCII.name()) else null
            sawAny = true
            if (b == '\n'.code) break
            if (b != '\r'.code) out.write(b)
        }
        return out.toString(Charsets.US_ASCII.name())
    }

    @Test
    fun registersDeviceWithFcmTransportExplicitContentLengthAndRedactedToString() {
        val capturedMethod = AtomicReference<String>()
        val capturedPath = AtomicReference<String>()
        val capturedAuth = AtomicReference<String?>()
        val capturedContentLength = AtomicReference<String>()
        val capturedBody = AtomicReference<String>()
        val ownerToken = PushRelayProtocol.generateOwnerToken()

        withLoopbackServer({ method, path, headers, body ->
            capturedMethod.set(method)
            capturedPath.set(path)
            capturedAuth.set(headers["authorization"])
            capturedContentLength.set(headers["content-length"])
            capturedBody.set(body)
            Triple(200, mapOf("Content-Type" to "application/json"), """{"ownerToken":"$ownerToken","environment":"production"}""")
        }) { baseUrl ->
            val client = PushRelayHttpClient()
            assertEquals(10_000, client.connectTimeoutMs)
            assertEquals(15_000, client.readTimeoutMs)
            assertFalse(client.toString().contains(ownerToken))

            val response = client.registerDevice(
                relayUrl = baseUrl,
                ownerToken = ownerToken,
                spec = PushRegistrationSpec(
                    token = validFcmToken,
                    serverIds = listOf("srv-1"),
                    appBundleId = "net.potafree.shinphony",
                    lanePrefix = "/production",
                ),
            )
            assertTrue(response.ok)
            assertEquals(ownerToken, response.ownerToken)
            assertEquals("POST", capturedMethod.get())
            assertEquals("/production/v1/register", capturedPath.get())
            assertEquals(null, capturedAuth.get())
            assertNotNull(capturedContentLength.get())
            assertEquals(capturedBody.get().toByteArray(Charsets.UTF_8).size.toString(), capturedContentLength.get())
            assertTrue(capturedBody.get().contains("\"transport\":\"fcm\""))
            assertTrue(capturedBody.get().contains("\"ownerToken\":\"$ownerToken\""))
            assertTrue(capturedBody.get().contains("\"deviceToken\":\"$validFcmToken\""))
            assertTrue(capturedBody.get().contains("\"bundle\":\"net.potafree.shinphony\""))
            assertFalse(capturedBody.get().contains("device_id"))
            assertFalse(capturedBody.get().contains("host_ids"))
        }

        // Token rotation via PUT <lanePrefix>/v1/device with Bearer ownerToken
        withLoopbackServer({ method, path, headers, body ->
            capturedMethod.set(method)
            capturedPath.set(path)
            capturedAuth.set(headers["authorization"])
            capturedBody.set(body)
            Triple(200, mapOf("Content-Type" to "application/json"), """{"ok":true}""")
        }) { baseUrl ->
            val rotated = PushRelayHttpClient().updateDeviceToken(
                relayUrl = baseUrl,
                ownerToken = ownerToken,
                spec = PushRegistrationSpec(
                    token = validFcmToken,
                    appBundleId = "net.potafree.shinphony",
                    lanePrefix = "/production",
                ),
            )
            assertTrue(rotated.ok)
            assertEquals("PUT", capturedMethod.get())
            assertEquals("/production/v1/device", capturedPath.get())
            assertEquals("Bearer $ownerToken", capturedAuth.get())
            assertTrue(capturedBody.get().contains("\"deviceToken\":\"$validFcmToken\""))
            assertTrue(capturedBody.get().contains("\"transport\":\"fcm\""))
            assertFalse(capturedBody.get().contains("ownerToken"))
        }
    }

    @Test
    fun fetchesAndDecryptsOfflineInventoryOverLoopback() {
        val phonePrivSeed = ByteArray(32) { (it + 21).toByte() }
        val phonePub = X25519.publicKeyFromPrivate(phonePrivSeed)
        val envelope = PushRelayProtocol.sealInventoryEnvelope(
            plaintext = """{"schema":1,"generatedAt":1700000500000,"host":"studio","conversations":[{"id":"hc:1","title":"Refactor","state":"needs_you","message":"Approve?"}]}""".toByteArray(),
            recipientPublicKey = phonePub,
            hostRef = hostRef,
        )
        val responseJson = """[{"hostRef":"$hostRef","receivedAt":1700000500100,"envelope":{"v":1,"epk":"${envelope.epk}","n":"${envelope.n}","ct":"${envelope.ct}"}}]"""

        withLoopbackServer({ method, path, headers, _ ->
            assertEquals("GET", method)
            assertEquals("/v1/inventory", path)
            assertEquals("Bearer $authToken", headers["authorization"])
            Triple(200, mapOf("Content-Type" to "application/json"), responseJson)
        }) { baseUrl ->
            val snapshots = SensitiveKeyMaterial(phonePrivSeed).use { key ->
                PushRelayHttpClient().fetchOfflineInventory(baseUrl, authToken, key)
            }
            assertEquals(1, snapshots.size)
            assertEquals("studio", snapshots[0].serverId)
            assertEquals("hc:1", snapshots[0].items.single().sessionKey)
            assertEquals("Refactor", snapshots[0].items.single().title)
        }
    }

    @Test
    fun handlesUnauthorizedForbiddenRateLimitInvalidJsonTamperedCiphertextAndNonHttpsRejection() {
        val phonePrivSeed = ByteArray(32) { (it + 31).toByte() }
        val client = PushRelayHttpClient()

        // Non-HTTPS non-loopback rejected before any network call
        try {
            client.registerDevice("http://example.com", PushRelayProtocol.generateOwnerToken(), PushRegistrationSpec(validFcmToken))
            fail("Expected PushRelayHttpException for non-HTTPS URL")
        } catch (ex: PushRelayHttpException) {
            assertEquals("invalid_url", ex.code)
        }

        // 401 Unauthorized
        withLoopbackServer({ _, _, _, _ -> Triple(401, emptyMap(), """{"error":"unauthorized"}""") }) { baseUrl ->
            try {
                SensitiveKeyMaterial(phonePrivSeed).use { client.fetchOfflineInventory(baseUrl, authToken, it) }
                fail("Expected 401 exception")
            } catch (ex: PushRelayHttpException) {
                assertEquals("unauthorized", ex.code)
                assertEquals(401, ex.statusCode)
                assertFalse(ex.toString().contains(authToken))
            }
        }

        // 403 Forbidden
        withLoopbackServer({ _, _, _, _ -> Triple(403, emptyMap(), """{"error":"forbidden"}""") }) { baseUrl ->
            try {
                SensitiveKeyMaterial(phonePrivSeed).use { client.fetchOfflineInventory(baseUrl, authToken, it) }
                fail("Expected 403 exception")
            } catch (ex: PushRelayHttpException) {
                assertEquals("forbidden", ex.code)
                assertEquals(403, ex.statusCode)
            }
        }

        // 429 Rate Limit with Retry-After
        withLoopbackServer({ _, _, _, _ -> Triple(429, mapOf("Retry-After" to "60"), """{"error":"rate_limit"}""") }) { baseUrl ->
            try {
                SensitiveKeyMaterial(phonePrivSeed).use { client.fetchOfflineInventory(baseUrl, authToken, it) }
                fail("Expected 429 exception")
            } catch (ex: PushRelayHttpException) {
                assertEquals("rate_limited", ex.code)
                assertEquals(429, ex.statusCode)
                assertEquals(60L, ex.retryAfterSeconds)
            }
        }

        // Invalid JSON
        withLoopbackServer({ _, _, _, _ -> Triple(200, mapOf("Content-Type" to "application/json"), "not-json") }) { baseUrl ->
            try {
                SensitiveKeyMaterial(phonePrivSeed).use { client.fetchOfflineInventory(baseUrl, authToken, it) }
                fail("Expected invalid_response")
            } catch (ex: PushRelayHttpException) {
                assertEquals("invalid_response", ex.code)
            }
        }

        // Tampered E2E ciphertext
        val phonePub = X25519.publicKeyFromPrivate(phonePrivSeed)
        val env = PushRelayProtocol.sealInventoryEnvelope(
            plaintext = """{"host":"srv","conversations":[{"id":"a","title":"SECRET_LEAK","state":"idle"}]}""".toByteArray(),
            recipientPublicKey = phonePub,
            hostRef = hostRef,
        )
        val ctBytes = PushPayloadCrypto.decodeBase64Url(env.ct, PushRelayProtocol.MAX_INVENTORY_BLOB_BYTES)!!
        ctBytes[0] = (ctBytes[0].toInt() xor 0x0F).toByte()
        val tampered = """[{"hostRef":"$hostRef","receivedAt":1700000000000,"envelope":{"v":1,"epk":"${env.epk}","n":"${env.n}","ct":"${PushPayloadCrypto.encodeBase64Url(ctBytes)}"}}]"""
        withLoopbackServer({ _, _, _, _ -> Triple(200, mapOf("Content-Type" to "application/json"), tampered) }) { baseUrl ->
            try {
                SensitiveKeyMaterial(phonePrivSeed).use { client.fetchOfflineInventory(baseUrl, authToken, it) }
                fail("Expected decryption_failed")
            } catch (ex: PushRelayHttpException) {
                assertEquals("decryption_failed", ex.code)
                assertFalse(ex.message.orEmpty().contains("SECRET_LEAK"))
            }
        }
    }
}
