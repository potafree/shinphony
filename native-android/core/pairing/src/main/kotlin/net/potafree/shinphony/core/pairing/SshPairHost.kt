package net.potafree.shinphony.core.pairing

data class SshPairHost(
    val name: String,
    val address: String,
    val port: Int,
    val username: String,
    val pins: Set<String>,
    val helperHash: String,
    val message: PairMessage,
) {
    companion object {
        private val CONTROL_CHAR = Regex("[\\x00-\\x1f\\x7f]")
        private val INVALID_ADDRESS_CHAR = Regex("[ /@]")
        private val HEX_SHA256 = Regex("^[a-f0-9]{64}$")
        private val SSH_SHA256_PIN = Regex("^SHA256:[A-Za-z0-9+/]{43}$")

        fun verify(invitation: SshPairInvitation, hello: PairMessage): SshPairHost {
            val values = invitation.open(hello, "hello")
            if (invitation.mode == SshPairInvitation.Mode.QR &&
                PairCrypto.sha256Base64Url(hello.payload) != invitation.helloHash
            ) {
                throw PairingException.HostMismatch
            }
            if (values.size != 8) throw PairingException.InvalidHostDetails
            val name = safeText(values[0], 80) ?: throw PairingException.InvalidHostDetails
            val address = safeText(values[1], 253) ?: throw PairingException.InvalidHostDetails
            if (INVALID_ADDRESS_CHAR.containsMatchIn(address)) throw PairingException.InvalidHostDetails
            val portLong = (values[2] as? PairJsonValue.IntNum)?.value ?: throw PairingException.InvalidHostDetails
            if (portLong !in 1L..65_535L) throw PairingException.InvalidHostDetails
            val username = safeText(values[3], 64) ?: throw PairingException.InvalidHostDetails
            val pinValues = (values[4] as? PairJsonValue.Arr)?.items ?: throw PairingException.InvalidHostDetails
            if (pinValues.size !in 1..4) throw PairingException.InvalidHostDetails
            val helperHash = (values[5] as? PairJsonValue.Str)?.value ?: throw PairingException.InvalidHostDetails
            if (!HEX_SHA256.matches(helperHash)) throw PairingException.InvalidHostDetails
            if (values[6] != PairJsonValue.Str(invitation.mode.rawValue)) throw PairingException.InvalidHostDetails
            if (values[7] != PairJsonValue.IntNum(invitation.expires)) throw PairingException.InvalidHostDetails

            val pins = LinkedHashSet<String>()
            for (pinItem in pinValues) {
                val pin = (pinItem as? PairJsonValue.Str)?.value ?: throw PairingException.InvalidHostDetails
                if (!SSH_SHA256_PIN.matches(pin)) throw PairingException.InvalidHostDetails
                pins.add(pin)
            }

            return SshPairHost(
                name = name,
                address = address,
                port = portLong.toInt(),
                username = username,
                pins = pins,
                helperHash = helperHash,
                message = hello,
            )
        }

        private fun safeText(value: PairJsonValue, maxLength: Int): String? {
            val text = (value as? PairJsonValue.Str)?.value ?: return null
            if (text.isEmpty() || text.length > maxLength || CONTROL_CHAR.containsMatchIn(text)) {
                return null
            }
            return text
        }
    }
}
