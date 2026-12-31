package net.potafree.shinphony.core.pairing

import java.net.URI
import java.security.SecureRandom

data class PairMessage(
    val payload: String,
    val mac: String,
    val proof: String? = null,
) {
    fun toJsonObject(): PairJsonValue.Obj {
        val map = linkedMapOf<String, PairJsonValue>(
            "payload" to PairJsonValue.Str(payload),
            "mac" to PairJsonValue.Str(mac),
        )
        if (proof != null) map["proof"] = PairJsonValue.Str(proof)
        return PairJsonValue.Obj(map)
    }

    companion object {
        fun fromJsonObject(obj: PairJsonValue.Obj): PairMessage? {
            val payload = (obj.fields["payload"] as? PairJsonValue.Str)?.value ?: return null
            val mac = (obj.fields["mac"] as? PairJsonValue.Str)?.value ?: return null
            val proof = (obj.fields["proof"] as? PairJsonValue.Str)?.value
            return PairMessage(payload = payload, mac = mac, proof = proof)
        }
    }
}

class SshPairInvitation internal constructor(
    val id: String,
    internal val secret: String,
    val expires: Long,
    val mode: Mode,
    val helloHash: String? = null,
) {
    enum class Mode(val rawValue: String) {
        QR("qr"),
        COMMAND("command"),
        ;

        companion object {
            fun fromRaw(raw: String): Mode? = entries.firstOrNull { it.rawValue == raw }
        }
    }

    enum class Role(val rawValue: String) {
        PHONE("phone"),
        HOST("host"),
    }

    internal fun decodedSecretBytes(): ByteArray =
        PairCrypto.base64UrlDecode(secret, SECRET_B64_LIMIT) ?: ByteArray(0)

    fun auth(role: Role): String = PairCrypto.relayAuthCapability(decodedSecretBytes(), id, role)

    fun seal(kind: String, values: List<PairJsonValue>): PairMessage {
        val envelope = ArrayList<PairJsonValue>(3 + values.size)
        envelope.add(PairJsonValue.Str(PROTOCOL_LABEL))
        envelope.add(PairJsonValue.Str(kind))
        envelope.add(PairJsonValue.Str(id))
        envelope.addAll(values)
        val encodedJson = PairJson.encode(PairJsonValue.Arr(envelope))
        val payload = PairCrypto.base64UrlEncode(encodedJson.toByteArray(Charsets.UTF_8))
        if (payload.length > MAXIMUM_PAYLOAD) throw PairingException.MessageTooLong
        val mac = PairCrypto.signMessagePayload(decodedSecretBytes(), payload)
        return PairMessage(payload = payload, mac = mac)
    }

    fun open(message: PairMessage, kind: String): List<PairJsonValue> {
        if (!PairCrypto.verifyMessageMac(decodedSecretBytes(), message)) {
            throw PairingException.AuthenticationFailed
        }
        val bytes = PairCrypto.base64UrlDecode(message.payload, MAXIMUM_PAYLOAD)
            ?: throw PairingException.MessageMismatch
        val text = runCatching {
            val decoder = Charsets.UTF_8.newDecoder()
            decoder.decode(java.nio.ByteBuffer.wrap(bytes)).toString()
        }.getOrNull() ?: throw PairingException.MessageMismatch
        val arr = (PairJson.parseOrNull(text) as? PairJsonValue.Arr)?.items
            ?: throw PairingException.MessageMismatch
        if (arr.size < 3 ||
            arr[0] != PairJsonValue.Str(PROTOCOL_LABEL) ||
            arr[1] != PairJsonValue.Str(kind) ||
            arr[2] != PairJsonValue.Str(id)
        ) {
            throw PairingException.MessageMismatch
        }
        return arr.subList(3, arr.size)
    }

    fun sas(hello: PairMessage, key: PairMessage): String =
        PairCrypto.computeSasCode(decodedSecretBytes(), hello, key)

    fun toCanonicalJson(): String {
        val fields = linkedMapOf<String, PairJsonValue>(
            "v" to PairJsonValue.IntNum(VERSION.toLong()),
            "id" to PairJsonValue.Str(id),
            "secret" to PairJsonValue.Str(secret),
            "expires" to PairJsonValue.IntNum(expires),
            "mode" to PairJsonValue.Str(mode.rawValue),
        )
        if (helloHash != null) fields["helloHash"] = PairJsonValue.Str(helloHash)
        return PairJson.encode(PairJsonValue.Obj(fields))
    }

    fun toLink(): String {
        val encoded = PairCrypto.base64UrlEncode(toCanonicalJson().toByteArray(Charsets.UTF_8))
        return "shinphony://ssh-pair#$encoded"
    }

    override fun toString(): String =
        "SshPairInvitation(id=$id, mode=${mode.rawValue}, expires=$expires, secret=<redacted>)"

    override fun equals(other: Any?): Boolean =
        other is SshPairInvitation &&
            id == other.id &&
            secret == other.secret &&
            expires == other.expires &&
            mode == other.mode &&
            helloHash == other.helloHash

    override fun hashCode(): Int {
        var result = id.hashCode()
        result = 31 * result + secret.hashCode()
        result = 31 * result + expires.hashCode()
        result = 31 * result + mode.hashCode()
        result = 31 * result + (helloHash?.hashCode() ?: 0)
        return result
    }

    companion object {
        const val VERSION: Int = 1
        const val MAXIMUM_TEXT: Int = 4096
        const val MAXIMUM_LIFETIME_MS: Long = 310_000L
        const val COMMAND_LIFETIME_MS: Long = 5L * 60L * 1000L
        const val MAXIMUM_PAYLOAD: Int = 1400
        val ALLOWED_KEYS: Set<String> = setOf("v", "id", "secret", "expires", "mode", "helloHash")

        private const val PROTOCOL_LABEL = "shinphony-ssh-pair-v1"
        private const val ID_BYTE_LEN = 16
        private const val SECRET_BYTE_LEN = 32
        private const val HELLO_HASH_BYTE_LEN = 32
        private const val ID_B64_LIMIT = 22
        private const val SECRET_B64_LIMIT = 43
        private const val HELLO_HASH_B64_LIMIT = 43
        private const val LINK_FRAGMENT_LIMIT = 3000

        fun command(nowMillis: Long, random: SecureRandom = SecureRandom()): SshPairInvitation =
            SshPairInvitation(
                id = randomBase64(ID_BYTE_LEN, random),
                secret = randomBase64(SECRET_BYTE_LEN, random),
                expires = nowMillis + COMMAND_LIFETIME_MS,
                mode = Mode.COMMAND,
                helloHash = null,
            )

        fun qr(nowMillis: Long, helloHash: String, random: SecureRandom = SecureRandom()): SshPairInvitation {
            val decodedHash = PairCrypto.base64UrlDecode(helloHash, HELLO_HASH_B64_LIMIT)
            if (decodedHash?.size != HELLO_HASH_BYTE_LEN) {
                throw PairingException.InvalidInvitation(InvitationProblem.BAD_ENCODING)
            }
            return SshPairInvitation(
                id = randomBase64(ID_BYTE_LEN, random),
                secret = randomBase64(SECRET_BYTE_LEN, random),
                expires = nowMillis + COMMAND_LIFETIME_MS,
                mode = Mode.QR,
                helloHash = helloHash,
            )
        }

        fun parse(text: String, nowMillis: Long): SshPairInvitation {
            if (text.length > MAXIMUM_TEXT) {
                throw PairingException.InvalidInvitation(InvitationProblem.TOO_LONG)
            }
            val jsonText = if (text.startsWith("shinphony://")) decodeLinkPayload(text) else text
            val obj = (PairJson.parseOrNull(jsonText) as? PairJsonValue.Obj)?.fields
                ?: throw PairingException.InvalidInvitation(InvitationProblem.MALFORMED)
            if (!obj.keys.all { it in ALLOWED_KEYS }) {
                throw PairingException.InvalidInvitation(InvitationProblem.UNKNOWN_FIELD)
            }
            val version = obj["v"]
            if (version != PairJsonValue.IntNum(VERSION.toLong())) {
                throw PairingException.InvalidInvitation(InvitationProblem.UNSUPPORTED_VERSION)
            }
            val id = (obj["id"] as? PairJsonValue.Str)?.value
                ?: throw PairingException.InvalidInvitation(InvitationProblem.BAD_FIELD)
            val secret = (obj["secret"] as? PairJsonValue.Str)?.value
                ?: throw PairingException.InvalidInvitation(InvitationProblem.BAD_FIELD)
            val expires = (obj["expires"] as? PairJsonValue.IntNum)?.value
                ?: throw PairingException.InvalidInvitation(InvitationProblem.BAD_FIELD)
            val modeRaw = (obj["mode"] as? PairJsonValue.Str)?.value
                ?: throw PairingException.InvalidInvitation(InvitationProblem.BAD_FIELD)
            val mode = Mode.fromRaw(modeRaw)
                ?: throw PairingException.InvalidInvitation(InvitationProblem.BAD_FIELD)
            if (expires <= nowMillis) {
                throw PairingException.InvalidInvitation(InvitationProblem.EXPIRED)
            }
            if (expires > nowMillis + MAXIMUM_LIFETIME_MS) {
                throw PairingException.InvalidInvitation(InvitationProblem.EXPIRY_TOO_FAR)
            }
            if (PairCrypto.base64UrlDecode(id, ID_B64_LIMIT)?.size != ID_BYTE_LEN ||
                PairCrypto.base64UrlDecode(secret, SECRET_B64_LIMIT)?.size != SECRET_BYTE_LEN
            ) {
                throw PairingException.InvalidInvitation(InvitationProblem.BAD_ENCODING)
            }
            val helloHash = if (mode == Mode.QR) {
                val hash = (obj["helloHash"] as? PairJsonValue.Str)?.value
                    ?: throw PairingException.InvalidInvitation(InvitationProblem.MISSING_HELLO_HASH)
                if (PairCrypto.base64UrlDecode(hash, HELLO_HASH_B64_LIMIT)?.size != HELLO_HASH_BYTE_LEN) {
                    throw PairingException.InvalidInvitation(InvitationProblem.BAD_ENCODING)
                }
                hash
            } else {
                null
            }
            return SshPairInvitation(
                id = id,
                secret = secret,
                expires = expires,
                mode = mode,
                helloHash = helloHash,
            )
        }

        private fun decodeLinkPayload(text: String): String {
            val uri = runCatching { URI(text) }.getOrNull()
                ?: throw PairingException.InvalidInvitation(InvitationProblem.BAD_LINK)
            if (uri.scheme != "shinphony" ||
                uri.host != "ssh-pair" ||
                !uri.rawPath.isNullOrEmpty() ||
                uri.rawQuery != null ||
                uri.rawUserInfo != null ||
                uri.port != -1
            ) {
                throw PairingException.InvalidInvitation(InvitationProblem.BAD_LINK)
            }
            val fragment = uri.rawFragment
                ?: throw PairingException.InvalidInvitation(InvitationProblem.BAD_LINK)
            val bytes = PairCrypto.base64UrlDecode(fragment, LINK_FRAGMENT_LIMIT)
                ?: throw PairingException.InvalidInvitation(InvitationProblem.BAD_LINK)
            return runCatching {
                Charsets.UTF_8.newDecoder().decode(java.nio.ByteBuffer.wrap(bytes)).toString()
            }.getOrNull() ?: throw PairingException.InvalidInvitation(InvitationProblem.BAD_LINK)
        }

        private fun randomBase64(count: Int, random: SecureRandom): String {
            val bytes = ByteArray(count)
            random.nextBytes(bytes)
            return PairCrypto.base64UrlEncode(bytes)
        }
    }
}
