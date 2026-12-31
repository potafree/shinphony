package net.potafree.shinphony.core.screenproto

import java.io.File
import org.junit.jupiter.api.Assertions.assertArrayEquals
import org.junit.jupiter.api.Assertions.assertEquals
import org.junit.jupiter.api.Assertions.assertFalse
import org.junit.jupiter.api.Assertions.assertNotNull
import org.junit.jupiter.api.Assertions.assertNull
import org.junit.jupiter.api.Assertions.assertTrue
import org.junit.jupiter.api.Test

/**
 * Byte-for-byte parity tests directly against the canonical Engine C UDP media v1
 * golden vectors in `apple/RemoteScreen/Tests/ShinphonyRemoteScreenTests/Fixtures/udp_media_v1.json`.
 */
class ScreenUDPGoldenVectorTest {
    private val vectors: ScreenJsonValue.Obj by lazy {
        val fixture = locateFixture()
        val parsed = ScreenJson.parseOrNull(fixture.readText()) as? ScreenJsonValue.Obj
            ?: error("Failed to parse ${fixture.path}")
        assertEquals(1L, parsed.long("version"))
        parsed
    }

    private fun locateFixture(): File {
        val relative = "apple/RemoteScreen/Tests/ShinphonyRemoteScreenTests/Fixtures/udp_media_v1.json"
        var dir: File? = File(System.getProperty("user.dir")).canonicalFile
        while (dir != null) {
            val candidate = File(dir, relative)
            if (candidate.isFile) return candidate
            dir = dir.parentFile
        }
        error("Could not locate golden fixture $relative from ${System.getProperty("user.dir")}")
    }

    private fun hex(str: String): ByteArray {
        require(str.length % 2 == 0) { "Odd hex length: ${str.length}" }
        return ByteArray(str.length / 2) { i ->
            val hi = Character.digit(str[i * 2], 16)
            val lo = Character.digit(str[i * 2 + 1], 16)
            require(hi >= 0 && lo >= 0) { "Invalid hex in $str" }
            ((hi shl 4) or lo).toByte()
        }
    }

    private fun u64Hex(str: String): ULong = str.toULong(16)

    @Test
    fun sessionKeysMatchGoldenHkdfVectors() {
        val keys = vectors.array("keys")
        assertEquals(2, keys.size)
        for (item in keys) {
            val v = item as ScreenJsonValue.Obj
            val k = ScreenUDPSessionKeys(
                masterSecret = hex(v.str("master_secret")),
                sessionId = u64Hex(v.str("session_id")),
            )
            assertArrayEquals(hex(v.str("k_c2h")), k.c2hCopy(), "k_c2h")
            assertArrayEquals(hex(v.str("k_h2c")), k.h2cCopy(), "k_h2c")
            assertArrayEquals(hex(v.str("salt_c2h")), k.saltC2hCopy(), "salt_c2h")
            assertArrayEquals(hex(v.str("salt_h2c")), k.saltH2cCopy(), "salt_h2c")
            assertArrayEquals(hex(v.str("k_token")), k.tokenCopy(), "k_token")
        }
    }

    @Test
    fun pathTokensMatchGoldenVectors() {
        val tokens = vectors.array("path_tokens")
        assertEquals(3, tokens.size)
        for (item in tokens) {
            val v = item as ScreenJsonValue.Obj
            val token = ScreenUDPCrypto.pathToken(
                tokenKey = hex(v.str("k_token")),
                ip = hex(v.str("src_ip_bytes")),
                port = v.int("src_port"),
                probeNonce = u64Hex(v.str("probe_nonce")),
            )
            assertEquals(u64Hex(v.str("path_token")).toLong(), token, v.str("src_ip"))
        }
    }

    @Test
    fun datagramsSealAndOpenByteForByteWithTamperRejection() {
        val grams = vectors.array("datagrams")
        assertEquals(5, grams.size)
        for (item in grams) {
            val v = item as ScreenJsonValue.Obj
            val type = requireNotNull(ScreenUDPPacketType.fromRaw(v.int("type_code")))
            val header = ScreenUDPOuterHeader(
                type = type,
                generation = v.int("generation"),
                sessionId = u64Hex(v.str("session_id")),
                seq = u64Hex(v.str("packet_seq")),
            )
            val key = hex(v.str("key"))
            val salt = hex(v.str("salt"))
            assertArrayEquals(hex(v.str("nonce")), ScreenUDPCrypto.nonce(salt, header.seq))

            val inner = hex(v.str("inner"))
            val sealed = requireNotNull(ScreenUDPWire.sealDatagram(key, salt, header, inner))
            assertArrayEquals(hex(v.str("datagram")), sealed, "${v.str("type")} ${v.str("direction")}")
            assertTrue(sealed.size <= ScreenUDPWire.MAX_DATAGRAM)

            val opened = requireNotNull(ScreenUDPWire.openDatagram(key, salt, sealed))
            assertEquals(header, opened.first)
            assertArrayEquals(inner, opened.second)

            for (flipIndex in listOf(0, 3, 12, 19, 20, sealed.size - 1)) {
                if (flipIndex < sealed.size) {
                    val tampered = sealed.copyOf()
                    tampered[flipIndex] = (tampered[flipIndex].toInt() xor 0x01).toByte()
                    assertNull(ScreenUDPWire.openDatagram(key, salt, tampered), "flip at $flipIndex")
                }
            }
        }
    }

    @Test
    fun probeReqProbeAckAndHeartbeatMatchGoldenEncodings() {
        val req = vectors.obj("probe_req")
        val r = ScreenUDPProbeReq(
            probeNonce = u64Hex(req.str("probe_nonce")),
            clientMonoUs = req.long("client_mono_us").toULong(),
            maxUdpPayload = req.int("max_udp_payload"),
        )
        assertArrayEquals(hex(req.str("encoded")), r.encoded())
        assertEquals(r, ScreenUDPProbeReq.decode(hex(req.str("encoded"))))

        val ack = vectors.obj("probe_ack")
        val a = ScreenUDPProbeAck(
            probeNonce = u64Hex(ack.str("probe_nonce")),
            clientMonoUs = ack.long("client_mono_us").toULong(),
            hostMonoUs = ack.long("host_mono_us").toULong(),
            pathToken = u64Hex(ack.str("path_token")).toLong(),
        )
        assertArrayEquals(hex(ack.str("encoded")), a.encoded())
        assertEquals(a, ScreenUDPProbeAck.decode(hex(ack.str("encoded"))))
        assertEquals(64, a.encoded().size)

        val hb = vectors.obj("heartbeat")
        val h = ScreenUDPHeartbeat(
            senderMonoUs = hb.long("sender_mono_us").toULong(),
            echoedPeerMonoUs = hb.long("echoed_peer_mono_us").toULong(),
        )
        assertArrayEquals(hex(hb.str("encoded")), h.encoded())
        assertEquals(h, ScreenUDPHeartbeat.decode(hex(hb.str("encoded"))))
    }

    @Test
    fun shardHeaderMatchesGoldenEncoding() {
        val v = vectors.obj("shard_header")
        val h = ScreenUDPVideoShardHeader(
            frameSeq = v.long("frame_seq"),
            frameTotalLen = v.long("frame_total_len"),
            sendMicros = v.long("send_micros"),
            captureDelta100us = v.int("capture_delta_100us"),
            formatEpoch = v.int("format_epoch"),
            regionEpoch = v.int("region_epoch"),
            flags = v.int("flags"),
            totalBlocks = v.int("total_blocks"),
            blockIdx = v.int("block_idx"),
            shardIdx = v.int("shard_idx"),
            blockK = v.int("block_k"),
            blockM = v.int("block_m"),
        )
        assertArrayEquals(hex(v.str("encoded")), h.encoded())
        assertEquals(ScreenUDPWire.SHARD_HEADER_SIZE, h.encoded().size)
        assertEquals(h, ScreenUDPVideoShardHeader.decode(hex(v.str("encoded"))))
    }

    @Test
    fun inlineMetaAndEnvelopeMatchGoldenEncoding() {
        val v = vectors.obj("inline_meta")
        val sets = v.array("parameter_sets").map { hex((it as ScreenJsonValue.Str).value) }
        val meta = ScreenUDPInlineMeta(
            regionX = v.int("region_x"),
            regionY = v.int("region_y"),
            regionW = v.int("region_w"),
            regionH = v.int("region_h"),
            codec = v.int("codec"),
            parameterSets = sets,
        )
        assertArrayEquals(hex(v.str("encoded")), meta.encoded())
        val sample = hex(v.str("sample"))
        val envelope = ScreenUDPEnvelope.build(meta, sample)
        assertArrayEquals(hex(v.str("envelope")), envelope)

        val split = requireNotNull(
            ScreenUDPEnvelope.split(
                flags = ScreenUDPWire.FLAG_KEYFRAME or ScreenUDPWire.FLAG_INLINE_META,
                envelope = envelope,
            ),
        )
        assertEquals(meta, split.first)
        assertArrayEquals(sample, split.second)

        val plainSplit = requireNotNull(ScreenUDPEnvelope.split(ScreenUDPWire.FLAG_KEYFRAME, sample))
        assertNull(plainSplit.first)
        assertArrayEquals(sample, plainSplit.second)
    }

    @Test
    fun mediaFeedbackMatchesGoldenEncodingAndCapsNacksAt16() {
        val v = vectors.obj("media_feedback")
        val nacks = v.array("nacks").map { item ->
            val arr = (item as ScreenJsonValue.Arr).items
            ScreenUDPNackEntry(
                frameSeq = (arr[0] as ScreenJsonValue.IntNum).value,
                blockIdx = (arr[1] as ScreenJsonValue.IntNum).value.toInt(),
                shardIdx = (arr[2] as ScreenJsonValue.IntNum).value.toInt(),
            )
        }
        val f = ScreenUDPMediaFeedback(
            lastDecodedFrameSeq = v.long("last_decoded_frame_seq"),
            lastCompleteFrameSeq = v.long("last_complete_frame_seq"),
            receivedKbps = v.long("received_kbps"),
            owdUs = v.int("owd_us"),
            lossQ16 = v.int("loss_q16"),
            sshRttMs = v.int("ssh_rtt_ms"),
            ackSeq = v.long("ack_seq"),
            flags = v.int("flags"),
            nacks = nacks,
        )
        assertArrayEquals(hex(v.str("encoded")), f.encoded())
        assertEquals(f, ScreenUDPMediaFeedback.decode(hex(v.str("encoded"))))

        val tooMany = f.copy(nacks = List(20) { ScreenUDPNackEntry(1L, 0, 0) })
        assertEquals(16, ScreenUDPMediaFeedback.decode(tooMany.encoded())?.nacks?.size)
    }

    @Test
    fun cauchyFecMatchesAllFiveGoldenVectorsAndRecoversErasures() {
        val cases = vectors.array("fec")
        assertEquals(5, cases.size)
        for (item in cases) {
            val v = item as ScreenJsonValue.Obj
            val k = v.int("k")
            val m = v.int("m")
            val len = v.int("shard_len")
            val data = v.array("data").map { hex((it as ScreenJsonValue.Str).value) }
            val expectedParity = v.array("parity").map { hex((it as ScreenJsonValue.Str).value) }
            assertEquals(k, data.size)

            val actualParity = requireNotNull(ScreenUDPFEC.encode(k, m, data, len))
            assertEquals(expectedParity.size, actualParity.size)
            for (j in 0 until m) {
                assertArrayEquals(expectedParity[j], actualParity[j], "k=$k m=$m parity $j")
            }

            val erased = v.array("erased_data_shards").map { (it as ScreenJsonValue.IntNum).value.toInt() }
            val shards = MutableList(k + m) { idx ->
                if (idx < k) {
                    val src = data[idx]
                    ByteArray(len).also { src.copyInto(it) }
                } else {
                    expectedParity[idx - k].copyOf()
                }
            }
            val present = BooleanArray(k + m) { true }
            for (e in erased) {
                present[e] = false
                shards[e] = ByteArray(len) { 0xEE.toByte() }
            }
            assertTrue(ScreenUDPFEC.decode(k, m, shards, present, len), "k=$k m=$m recovery")
            for (i in 0 until k) {
                assertArrayEquals(data[i], shards[i].copyOf(data[i].size), "k=$k m=$m shard $i")
            }

            if (erased.size == m) {
                val extra = (0 until k).firstOrNull { it !in erased }
                if (extra != null) {
                    val fewer = present.copyOf()
                    fewer[extra] = false
                    assertFalse(ScreenUDPFEC.decode(k, m, shards, fewer, len), "k=$k m=$m must fail with m+1 erasures")
                }
            }
        }
    }

    @Test
    fun packetizeMatchesGoldenInnersAndReassemblerRecoversWithParity() {
        val v = vectors.obj("packetize")
        val frame = ScreenUDPFrameInfo(
            frameSeq = v.long("frame_seq"),
            captureDelta100us = v.int("capture_delta_100us"),
            formatEpoch = v.int("format_epoch"),
            regionEpoch = v.int("region_epoch"),
            flags = v.int("flags"),
        )
        val envelope = hex(v.str("envelope"))
        val fec = ScreenUDPFecParams(maxK = v.int("max_k"), m = v.int("m"))
        val expectedInners = v.array("inners").map { hex((it as ScreenJsonValue.Str).value) }

        val packets = ScreenUDPSharder.packetize(frame, envelope, fec)
        assertEquals(expectedInners.size, packets.size)
        for (i in expectedInners.indices) {
            assertArrayEquals(expectedInners[i], packets[i].inner, "packet $i")
            assertTrue(packets[i].inner.size <= ScreenUDPWire.MAX_INNER)
        }

        val reassembler = ScreenUDPReassembler()
        packets.forEachIndexed { idx, packet ->
            if (idx % 3 != 1) {
                assertTrue(reassembler.onShard(packet.inner, nowUs = 1_000L))
            }
        }
        val completed = reassembler.takeCompleted()
        assertEquals(1, completed.size)
        assertNotNull(completed.firstOrNull())
        assertArrayEquals(envelope, completed.first().envelope)
        assertTrue(completed.first().usedParity)
    }

    private fun ScreenJsonValue.Obj.obj(key: String): ScreenJsonValue.Obj = fields.getValue(key) as ScreenJsonValue.Obj
    private fun ScreenJsonValue.Obj.array(key: String): List<ScreenJsonValue> = (fields.getValue(key) as ScreenJsonValue.Arr).items
    private fun ScreenJsonValue.Obj.str(key: String): String = (fields.getValue(key) as ScreenJsonValue.Str).value
    private fun ScreenJsonValue.Obj.long(key: String): Long = (fields.getValue(key) as ScreenJsonValue.IntNum).value
    private fun ScreenJsonValue.Obj.int(key: String): Int = long(key).toInt()
}
