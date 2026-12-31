package net.potafree.shinphony.core.pairing

enum class InvitationProblem {
    TOO_LONG,
    BAD_LINK,
    MALFORMED,
    UNKNOWN_FIELD,
    UNSUPPORTED_VERSION,
    BAD_FIELD,
    BAD_ENCODING,
    MISSING_HELLO_HASH,
    EXPIRED,
    EXPIRY_TOO_FAR,
}

sealed class PairingException(message: String) : Exception(message) {
    data class InvalidInvitation(val problem: InvitationProblem) : PairingException(
        when (problem) {
            InvitationProblem.TOO_LONG -> "Pairing code is too long"
            InvitationProblem.BAD_LINK -> "Invalid pairing link"
            else -> "This pairing code is invalid or expired"
        },
    )

    data object AuthenticationFailed : PairingException("Pairing authentication failed")
    data object MessageMismatch : PairingException("Pairing message does not match this invitation")
    data object MessageTooLong : PairingException("Pairing message is too long")
    data object HostMismatch : PairingException("The host does not match the scanned code")
    data object InvalidHostDetails : PairingException("Invalid host details")
    data object InvalidResponse : PairingException("Invalid pairing response")
    data object Expired : PairingException("Pairing expired. Start a new invitation.")
    data object ReviewCancelled : PairingException("Pairing cancelled")
    data object HostChanged : PairingException("The host changed during pairing")
    data object ReceiptMismatch : PairingException("The installation receipt does not match this device")
    data class DeviceKeyFailure(val stage: String, val reason: String) :
        PairingException("Device key $stage failed ($reason)")

    data class TransportFailure(val statusCode: Int? = null, val reason: String = "transport_failed") :
        PairingException("Pairing transport failed ($reason)")
}
