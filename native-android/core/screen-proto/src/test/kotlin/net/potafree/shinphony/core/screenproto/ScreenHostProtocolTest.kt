package net.potafree.shinphony.core.screenproto

import org.junit.jupiter.api.Assertions.assertArrayEquals
import org.junit.jupiter.api.Assertions.assertEquals
import org.junit.jupiter.api.Assertions.assertFalse
import org.junit.jupiter.api.Assertions.assertNotEquals
import org.junit.jupiter.api.Assertions.assertThrows
import org.junit.jupiter.api.Assertions.assertTrue
import org.junit.jupiter.api.Test

class ScreenHostProtocolTest {
    private fun roundTrip(message: ScreenHostMessage): ScreenHostMessage {
        val decoder = ScreenFrameDecoder()
        val decoded = decoder.feed(message.encoded())
        assertEquals(1, decoded.size, "Expected 1 frame for $message")
        return decoded.first()
    }

    @Test
    fun allScreenHostMessagesRoundTrip() {
        val secret = ByteArray(32) { (it * 7 + 3).toByte() }
        val messages = listOf(
            ScreenHostMessage.Hello(version = 1, token = "ab12cd34", maxWidth = 1280, maxHeight = 0),
            ScreenHostMessage.Pointer(x = 10, y = 65535, buttons = 5),
            ScreenHostMessage.Scroll(x = 1, y = 2, dx = -3, dy = 4),
            ScreenHostMessage.Key(keysym = 0xFF0DL, down = true),
            ScreenHostMessage.Clipboard("é ✓"),
            ScreenHostMessage.Text("hello 世界"),
            ScreenHostMessage.KeyframeRequest,
            ScreenHostMessage.Ping(123_456_789_012uL),
            ScreenHostMessage.Settings(
                preset = 1,
                maxBitsPerSecond = 6_000_000L,
                maxFps = 60,
                maxWidth = 1920,
                maxHeight = 1080,
            ),
            ScreenHostMessage.Pause,
            ScreenHostMessage.Resume,
            ScreenHostMessage.RegionRequest(x = 100, y = 200, width = 800, height = 600),
            ScreenHostMessage.Network(rttMillis = 42),
            ScreenHostMessage.CaretWatch(enabled = true),
            ScreenHostMessage.UdpActivate(
                sessionId = 0x0123_4567_89AB_CDEFuL,
                generation = 2,
                probeNonce = 0xDEAD_BEEF_CAFE_F00DuL,
                pathToken = 0xF643E795L,
            ),
            ScreenHostMessage.UdpDeactivate(
                sessionId = 0xFEDC_BA98_7654_3210uL,
                lastDecodedFrameSeq = 1024L,
                reason = ScreenUDPDeactivateReason.LOSS_THRESHOLD.rawValue,
            ),
            ScreenHostMessage.TcpMediaFeedback(
                lastDecodedFrameSeq = 1000L,
                ackedVideoBytes = 987_654_321uL,
                receivedKbps = 4500L,
                owdGradientUs = -12345,
            ),
            ScreenHostMessage.Welcome(version = 1, width = 1920, height = 1080, codec = ScreenHostCodec.HEVC),
            ScreenHostMessage.Pong(42uL),
            ScreenHostMessage.Accepted,
            ScreenHostMessage.VideoFormat(
                codec = ScreenHostCodec.HEVC,
                parameterSets = listOf(byteArrayOf(1, 2), byteArrayOf(3), byteArrayOf(4, 5, 6)),
            ),
            ScreenHostMessage.VideoFrame(
                captureMicros = 77uL,
                keyframe = true,
                frameSeq = null,
                data = byteArrayOf(0, 0, 0, 1, 9),
            ),
            ScreenHostMessage.VideoFrame(
                captureMicros = 88uL,
                keyframe = false,
                frameSeq = 4294967290L,
                data = byteArrayOf(1, 2, 3, 4),
            ),
            ScreenHostMessage.UdpOffer(
                ScreenUDPOffer(
                    udpVersion = 1,
                    udpPort = 47310,
                    sessionId = 0x0123_4567_89AB_CDEFuL,
                    masterSecret = secret,
                    maxUdpPayload = 1200,
                    flags = 0x03,
                ),
            ),
            ScreenHostMessage.HostUdpDeactivate(
                sessionId = 0x0123_4567_89AB_CDEFuL,
                lastDecodedFrameSeq = 55L,
                reason = ScreenUDPDeactivateReason.TIMEOUT.rawValue,
            ),
            ScreenHostMessage.HostClipboard("mac"),
            ScreenHostMessage.Stats(
                ScreenHostStats(
                    targetBitsPerSecond = 6_000_000L,
                    width = 1920,
                    height = 1080,
                    refineMaxQP = 24,
                    frames = 1200L,
                    refines = 15L,
                    bytes = 9_876_543_210uL,
                ),
            ),
            ScreenHostMessage.Cursor(x = 640, y = 360, visible = true),
            ScreenHostMessage.CursorImage(
                id = 0xAABBCCDDL,
                hotX = 4,
                hotY = 8,
                width = 32,
                height = 32,
                png = byteArrayOf(0x89.toByte(), 0x50, 0x4E, 0x47),
            ),
            ScreenHostMessage.CursorShape(id = 0xAABBCCDDL),
            ScreenHostMessage.Region(x = 480, y = 270, width = 960, height = 540),
            ScreenHostMessage.Caret(x = 120, y = 340, width = 2, height = 18, source = 1),
            ScreenHostMessage.Timing(
                captureToEncodedMicros = 3200L,
                encodedToSentMicros = 900L,
                rttMillis = 18,
                lowLatency = true,
                framesSent = 500L,
                pictures = 480L,
            ),
            ScreenHostMessage.DesktopState(ScreenHostDesktopState.LOCKED),
            ScreenHostMessage.InputBlocked(true),
            ScreenHostMessage.Bye(reason = ScreenHostByeReason.AUTH, detail = "bad token"),
        )
        for (message in messages) {
            assertEquals(message, roundTrip(message), "Round-trip failed for $message")
        }
    }

    @Test
    fun framingIsBigEndianTypeLengthPayload() {
        val encoded = ScreenHostMessage.Key(keysym = 0x61L, down = true).encoded()
        assertArrayEquals(
            byteArrayOf(0x12, 0, 0, 0, 5, 0, 0, 0, 0x61, 1),
            encoded,
        )
    }

    @Test
    fun decoderHandlesByteByByteSplitsJoinedFramesAndSkipsUnknownTypes() {
        val ping = ScreenHostMessage.Ping(1uL).encoded()
        val unknown = byteArrayOf(0x7E, 0, 0, 0, 2, 9, 9)
        val kf = ScreenHostMessage.KeyframeRequest.encoded()
        val combined = ping + unknown + kf

        val decoder = ScreenFrameDecoder()
        val out = mutableListOf<ScreenHostMessage>()
        for (b in combined) {
            out += decoder.feed(byteArrayOf(b))
        }
        assertEquals(listOf(ScreenHostMessage.Ping(1uL), ScreenHostMessage.KeyframeRequest), out)
    }

    @Test
    fun decoderRejectsOversizedAndMalformedPayloads() {
        val tooLarge = assertThrows(ScreenHostProtocolException::class.java) {
            ScreenFrameDecoder().feed(byteArrayOf(0x83.toByte(), 0x01, 0, 0, 1))
        }
        assertEquals(ScreenHostProtocolError.TOO_LARGE, tooLarge.error)

        val malformed = assertThrows(ScreenHostProtocolException::class.java) {
            ScreenFrameDecoder().feed(byteArrayOf(0x12, 0, 0, 0, 1, 0))
        }
        assertEquals(ScreenHostProtocolError.MALFORMED, malformed.error)

        val trailing = assertThrows(ScreenHostProtocolException::class.java) {
            ScreenFrameDecoder().feed(byteArrayOf(0x20, 0, 0, 0, 1, 0))
        }
        assertEquals(ScreenHostProtocolError.MALFORMED, trailing.error)

        val invalidUtf8 = assertThrows(ScreenHostProtocolException::class.java) {
            ScreenFrameDecoder().feed(byteArrayOf(0x13, 0, 0, 0, 2, 0xFF.toByte(), 0xFE.toByte()))
        }
        assertEquals(ScreenHostProtocolError.MALFORMED, invalidUtf8.error)
    }

    @Test
    fun unknownDesktopStateDefaultsToSecure() {
        val decoded = ScreenFrameDecoder().feed(byteArrayOf(0x8E.toByte(), 0, 0, 0, 1, 0x7F))
        assertEquals(listOf(ScreenHostMessage.DesktopState(ScreenHostDesktopState.SECURE)), decoded)
    }

    @Test
    fun helloAndUdpOfferRedactSecretsInToString() {
        val token = "0123456789abcdef".repeat(4)
        val hello = ScreenHostMessage.Hello(version = 1, token = token, maxWidth = 1920, maxHeight = 1080)
        assertFalse(hello.toString().contains(token), "Hello.toString() leaked token: $hello")
        assertFalse(hello.toString().contains("01234567"), "Hello.toString() leaked token prefix: $hello")

        val secret = ByteArray(32) { 0x5A }
        val offer = ScreenUDPOffer(
            udpVersion = 1,
            udpPort = 47310,
            sessionId = 0x0123_4567_89AB_CDEFuL,
            masterSecret = secret,
            maxUdpPayload = 1200,
            flags = 1,
        )
        val offerMessage = ScreenHostMessage.UdpOffer(offer)
        assertFalse(offer.toString().contains("5a5a"), "UdpOffer.toString() leaked secret hex: $offer")
        assertFalse(offer.toString().contains("90, 90"), "UdpOffer.toString() leaked secret bytes: $offer")
        assertFalse(offerMessage.toString().contains("5a5a"), "UdpOffer message leaked secret: $offerMessage")
        assertTrue(offer.toString().contains("47310"))
    }

    @Test
    fun tokenGenerationAndConstantTimeComparison() {
        assertTrue(ScreenHostToken.matches("a1b2", "a1b2"))
        assertFalse(ScreenHostToken.matches("a1b2", "a1b3"))
        assertFalse(ScreenHostToken.matches("a1b2", "a1b2c"))
        assertFalse(ScreenHostToken.matches("", ""))
        val t1 = ScreenHostToken.make()
        val t2 = ScreenHostToken.make()
        assertEquals(64, t1.length)
        assertTrue(t1.all { it in '0'..'9' || it in 'a'..'f' })
        assertNotEquals(t1, t2)
    }
}
