package net.potafree.shinphony.platform.push

import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test

class NotificationPermissionPrimerModelTest {

    @Test
    fun returnsAlreadyGrantedBelowApi33OrWhenGranted() {
        assertEquals(
            NotificationPermissionPrimerDecision.ALREADY_GRANTED,
            NotificationPermissionPrimerModel.evaluate(
                sdkInt = 32,
                isGranted = false,
                hasRequestedBefore = false,
                shouldShowRationale = false,
            ),
        )
        assertEquals(
            NotificationPermissionPrimerDecision.ALREADY_GRANTED,
            NotificationPermissionPrimerModel.evaluate(
                sdkInt = 35,
                isGranted = true,
                hasRequestedBefore = true,
                shouldShowRationale = false,
            ),
        )
        assertFalse(
            NotificationPermissionPrimerModel.shouldShowPrimer(
                sdkInt = 32,
                isGranted = false,
                hasRequestedBefore = false,
                shouldShowRationale = false,
            ),
        )
    }

    @Test
    fun showsPrimerOnApi33PlusWhenNotGrantedAndNotPermanentlyDenied() {
        assertEquals(
            NotificationPermissionPrimerDecision.SHOW_PRIMER,
            NotificationPermissionPrimerModel.evaluate(
                sdkInt = 33,
                isGranted = false,
                hasRequestedBefore = false,
                shouldShowRationale = false,
            ),
        )
        assertEquals(
            NotificationPermissionPrimerDecision.SHOW_PRIMER,
            NotificationPermissionPrimerModel.evaluate(
                sdkInt = 35,
                isGranted = false,
                hasRequestedBefore = true,
                shouldShowRationale = true,
            ),
        )
        assertTrue(
            NotificationPermissionPrimerModel.shouldShowPrimer(
                sdkInt = 34,
                isGranted = false,
                hasRequestedBefore = false,
                shouldShowRationale = false,
            ),
        )
    }

    @Test
    fun detectsPermanentlyDeniedAndDeferredTransitions() {
        assertEquals(
            NotificationPermissionPrimerDecision.PERMANENTLY_DENIED,
            NotificationPermissionPrimerModel.evaluate(
                sdkInt = 35,
                isGranted = false,
                hasRequestedBefore = true,
                shouldShowRationale = false,
            ),
        )

        var requestedSystemPrompt = 0
        var dismissed = 0
        val model = NotificationPermissionPrimerModel(
            sdkInt = 35,
            initialGranted = false,
            initialHasRequestedBefore = false,
            initialShouldShowRationale = false,
            onRequestSystemPermission = { requestedSystemPrompt++ },
            onDismiss = { dismissed++ },
        )
        assertEquals(NotificationPermissionPrimerDecision.SHOW_PRIMER, model.decision)

        model.onAllowTapped()
        assertEquals(1, requestedSystemPrompt)

        model.onPermissionResult(granted = false, shouldShowRationale = false)
        assertEquals(NotificationPermissionPrimerDecision.PERMANENTLY_DENIED, model.decision)

        val deferredModel = NotificationPermissionPrimerModel(
            sdkInt = 35,
            initialGranted = false,
            onDismiss = { dismissed++ },
        )
        deferredModel.onLaterTapped()
        assertEquals(NotificationPermissionPrimerDecision.DEFERRED, deferredModel.decision)
        assertEquals(1, dismissed)
    }
}
