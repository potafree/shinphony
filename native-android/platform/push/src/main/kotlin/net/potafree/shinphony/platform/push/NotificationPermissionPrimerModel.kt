package net.potafree.shinphony.platform.push

enum class NotificationPermissionPrimerDecision {
    SHOW_PRIMER,
    ALREADY_GRANTED,
    PERMANENTLY_DENIED,
    DEFERRED,
}

/**
 * Pure-Kotlin decision & state model for the Android 13+ (API 33+) pre-permission notification primer.
 * Matches iOS `NotificationPermissionPromptViewController`.
 */
class NotificationPermissionPrimerModel(
    private val sdkInt: Int,
    initialGranted: Boolean,
    initialHasRequestedBefore: Boolean = false,
    initialShouldShowRationale: Boolean = false,
    private val onRequestSystemPermission: () -> Unit = {},
    private val onDismiss: () -> Unit = {},
) {
    private var isGranted: Boolean = initialGranted
    private var hasRequestedBefore: Boolean = initialHasRequestedBefore
    private var shouldShowRationale: Boolean = initialShouldShowRationale
    private var userDeferred: Boolean = false

    val decision: NotificationPermissionPrimerDecision
        get() = evaluate(
            sdkInt = sdkInt,
            isGranted = isGranted,
            hasRequestedBefore = hasRequestedBefore,
            shouldShowRationale = shouldShowRationale,
            userDeferred = userDeferred,
        )

    fun onAllowTapped() {
        if (decision != NotificationPermissionPrimerDecision.SHOW_PRIMER) return
        hasRequestedBefore = true
        userDeferred = false
        onRequestSystemPermission()
    }

    fun onLaterTapped() {
        if (decision == NotificationPermissionPrimerDecision.ALREADY_GRANTED) return
        userDeferred = true
        onDismiss()
    }

    fun onPermissionResult(granted: Boolean, shouldShowRationale: Boolean) {
        this.isGranted = granted
        this.hasRequestedBefore = true
        this.shouldShowRationale = shouldShowRationale
        if (granted) {
            userDeferred = false
        }
    }

    companion object {
        const val POST_NOTIFICATIONS_MIN_SDK: Int = 33

        fun evaluate(
            sdkInt: Int,
            isGranted: Boolean,
            hasRequestedBefore: Boolean,
            shouldShowRationale: Boolean,
            userDeferred: Boolean = false,
        ): NotificationPermissionPrimerDecision {
            if (sdkInt < POST_NOTIFICATIONS_MIN_SDK || isGranted) {
                return NotificationPermissionPrimerDecision.ALREADY_GRANTED
            }
            if (userDeferred) {
                return NotificationPermissionPrimerDecision.DEFERRED
            }
            if (hasRequestedBefore && !shouldShowRationale) {
                return NotificationPermissionPrimerDecision.PERMANENTLY_DENIED
            }
            return NotificationPermissionPrimerDecision.SHOW_PRIMER
        }

        fun shouldShowPrimer(
            sdkInt: Int,
            isGranted: Boolean,
            hasRequestedBefore: Boolean,
            shouldShowRationale: Boolean,
            userDeferred: Boolean = false,
        ): Boolean = evaluate(
            sdkInt = sdkInt,
            isGranted = isGranted,
            hasRequestedBefore = hasRequestedBefore,
            shouldShowRationale = shouldShowRationale,
            userDeferred = userDeferred,
        ) == NotificationPermissionPrimerDecision.SHOW_PRIMER
    }
}
