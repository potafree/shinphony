package net.potafree.shinphony.feature.screen.ui

import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.ui.Modifier
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.test.assertIsDisplayed
import androidx.compose.ui.test.getBoundsInRoot
import androidx.compose.ui.test.junit4.createComposeRule
import androidx.compose.ui.test.onNodeWithTag
import androidx.compose.ui.unit.dp
import net.potafree.shinphony.core.screenproto.ScreenHostDesktopState
import net.potafree.shinphony.core.screenproto.ScreenHostPlatform
import net.potafree.shinphony.core.screenproto.ScreenInputMode
import net.potafree.shinphony.core.screenproto.ScreenQualityPreset
import net.potafree.shinphony.feature.screen.FakeScreenHostRemoteBridge
import net.potafree.shinphony.feature.screen.FakeScreenRenderBridge
import net.potafree.shinphony.feature.screen.ScreenActiveSheet
import net.potafree.shinphony.feature.screen.ScreenConnectionPhase
import net.potafree.shinphony.feature.screen.ScreenSessionController
import net.potafree.shinphony.feature.screen.ScreenTransportKind
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Rule
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.RobolectricTestRunner
import org.robolectric.annotation.Config

@RunWith(RobolectricTestRunner::class)
class ScreenHingePlacementTest {

    @get:Rule
    val compose = createComposeRule()

    @Test
    fun widestHorizontalSlot_flatReturnsFullWidth() {
        val slot = ScreenHingePlacement.widestHorizontalSlot(
            viewWidthDp = 1180f,
            bookHingeLeftDp = 0f,
            bookHingeWidthDp = 0f,
        )
        assertEquals(0f, slot.startDp, 0.01f)
        assertEquals(1180f, slot.endDp, 0.01f)
        assertEquals(1180f, slot.widthDp, 0.01f)
    }

    @Test
    fun widestHorizontalSlot_symmetricBookHingeSelectsUnobstructedLeftSlot() {
        val slot = ScreenHingePlacement.widestHorizontalSlot(
            viewWidthDp = 840f,
            bookHingeLeftDp = 408f,
            bookHingeWidthDp = 24f,
        )
        assertEquals(0f, slot.startDp, 0.01f)
        assertEquals(408f, slot.endDp, 0.01f)
        assertEquals(408f, slot.widthDp, 0.01f)
    }

    @Test
    fun widestHorizontalSlot_asymmetricBookHingeSelectsWidestSide() {
        val rightWider = ScreenHingePlacement.widestHorizontalSlot(
            viewWidthDp = 840f,
            bookHingeLeftDp = 300f,
            bookHingeWidthDp = 24f,
        )
        assertEquals(324f, rightWider.startDp, 0.01f)
        assertEquals(840f, rightWider.endDp, 0.01f)

        val leftWider = ScreenHingePlacement.widestHorizontalSlot(
            viewWidthDp = 840f,
            bookHingeLeftDp = 500f,
            bookHingeWidthDp = 24f,
        )
        assertEquals(0f, leftWider.startDp, 0.01f)
        assertEquals(500f, leftWider.endDp, 0.01f)
    }

    @Test
    fun tabletopGeometry_enforcesMinimum12dpHingeDeadZone() {
        val narrow = ScreenHingePlacement.computeTabletopGeometry(
            viewHeightDp = 840f,
            tabletopHingeTopDp = 408f,
            tabletopHingeHeightDp = 4f,
        )
        assertEquals(408f, narrow.upperPaneHeightDp, 0.01f)
        assertEquals(12f, narrow.hingeBandHeightDp, 0.01f)
        assertEquals(420f, narrow.lowerPaneTopDp, 0.01f)
        assertEquals(420f, narrow.lowerPaneHeightDp, 0.01f)

        val canonical = ScreenHingePlacement.computeTabletopGeometry(
            viewHeightDp = 840f,
            tabletopHingeTopDp = 408f,
            tabletopHingeHeightDp = 24f,
        )
        assertEquals(408f, canonical.upperPaneHeightDp, 0.01f)
        assertEquals(24f, canonical.hingeBandHeightDp, 0.01f)
        assertEquals(432f, canonical.lowerPaneTopDp, 0.01f)
        assertEquals(408f, canonical.lowerPaneHeightDp, 0.01f)
    }

    @Test
    fun postureResolutionAndWideTabletBreakpoint() {
        assertEquals(
            ScreenPosture.TABLETOP,
            ScreenHingePlacement.resolvePosture(
                viewWidthDp = 700f,
                viewHeightDp = 840f,
                bookHingeLeftDp = 0f,
                bookHingeWidthDp = 0f,
                tabletopHingeTopDp = 408f,
                tabletopHingeHeightDp = 24f,
            ),
        )
        assertEquals(
            ScreenPosture.BOOK,
            ScreenHingePlacement.resolvePosture(
                viewWidthDp = 840f,
                viewHeightDp = 700f,
                bookHingeLeftDp = 408f,
                bookHingeWidthDp = 24f,
                tabletopHingeTopDp = 0f,
                tabletopHingeHeightDp = 0f,
            ),
        )
        assertEquals(
            ScreenPosture.FLAT,
            ScreenHingePlacement.resolvePosture(
                viewWidthDp = 1180f,
                viewHeightDp = 820f,
                bookHingeLeftDp = 0f,
                bookHingeWidthDp = 0f,
                tabletopHingeTopDp = 0f,
                tabletopHingeHeightDp = 0f,
            ),
        )
        assertTrue(ScreenHingePlacement.isWideLandscapeTablet(1180f, hasBookHinge = false, hasTabletopHinge = false))
        assertFalse(ScreenHingePlacement.isWideLandscapeTablet(839f, hasBookHinge = false, hasTabletopHinge = false))
        assertFalse(ScreenHingePlacement.isWideLandscapeTablet(840f, hasBookHinge = true, hasTabletopHinge = false))
    }

    @Test
    @Config(sdk = [35], qualifiers = "en-rUS-w840dp-h700dp-night-xxhdpi")
    fun bookPosture_allFloatingControlsStayStrictlyOutsideVerticalHinge() {
        val controller = newConnectedController(
            desktopState = ScreenHostDesktopState.LOCKED,
            isKeyboardVisible = true,
        )

        compose.setContent {
            ScreenViewerOverlay(
                controller = controller,
                darkChrome = true,
                bookHingeLeftDp = 408.dp,
                bookHingeWidthDp = 24.dp,
            ) {
                Box(modifier = Modifier.fillMaxSize())
            }
        }

        val hingeLeft = 408.dp
        val hingeRight = 432.dp
        val tags = listOf(
            "screen-hud-capsule",
            "screen-desktop-state-banner",
            "screen-key-strip",
            "screen-viewer-toolbar",
        )
        for (tag in tags) {
            val bounds = compose.onNodeWithTag(tag).assertIsDisplayed().getBoundsInRoot()
            val strictlyLeft = bounds.right <= hingeLeft + 0.5.dp
            val strictlyRight = bounds.left >= hingeRight - 0.5.dp
            assertTrue(
                "Control $tag (${bounds.left}..${bounds.right}) must not intersect hinge [$hingeLeft, $hingeRight]",
                strictlyLeft || strictlyRight,
            )
        }
    }

    @Test
    @Config(sdk = [35], qualifiers = "en-rUS-w700dp-h840dp-night-xxhdpi")
    fun tabletopPosture_splitsUpperVideoHudAndLowerTrackpadDockKeyStripCleanly() {
        val controller = newConnectedController(
            desktopState = ScreenHostDesktopState.ACTIVE,
            isKeyboardVisible = true,
        )

        compose.setContent {
            ScreenViewerOverlay(
                controller = controller,
                darkChrome = true,
                tabletopHingeTopDp = 408.dp,
                tabletopHingeHeightDp = 24.dp,
            ) {
                Box(modifier = Modifier.fillMaxSize())
            }
        }

        val hingeTop = 408.dp
        val hingeBottom = 432.dp

        val upperBounds = compose.onNodeWithTag("screen-tabletop-upper").assertIsDisplayed().getBoundsInRoot()
        val hudBounds = compose.onNodeWithTag("screen-hud-capsule").assertIsDisplayed().getBoundsInRoot()
        val hingeBounds = compose.onNodeWithTag("screen-tabletop-hinge").assertIsDisplayed().getBoundsInRoot()
        val lowerBounds = compose.onNodeWithTag("screen-tabletop-lower").assertIsDisplayed().getBoundsInRoot()
        val trackpadBounds = compose.onNodeWithTag("screen-tabletop-trackpad").assertIsDisplayed().getBoundsInRoot()
        val keyStripBounds = compose.onNodeWithTag("screen-key-strip").assertIsDisplayed().getBoundsInRoot()
        val toolbarBounds = compose.onNodeWithTag("screen-viewer-toolbar").assertIsDisplayed().getBoundsInRoot()

        assertTrue("Upper pane must stay above hinge: ${upperBounds.bottom}", upperBounds.bottom <= hingeTop + 0.5.dp)
        assertTrue("HUD must stay in upper pane: ${hudBounds.bottom}", hudBounds.bottom <= hingeTop + 0.5.dp)
        assertTrue("Hinge band starts at hingeTop", hingeBounds.top >= hingeTop - 0.5.dp)
        assertTrue("Hinge band ends at hingeBottom", hingeBounds.bottom <= hingeBottom + 0.5.dp)
        assertTrue("Lower pane starts below hinge: ${lowerBounds.top}", lowerBounds.top >= hingeBottom - 0.5.dp)
        assertTrue("Trackpad starts below hinge: ${trackpadBounds.top}", trackpadBounds.top >= hingeBottom - 0.5.dp)
        assertTrue("KeyStrip starts below hinge: ${keyStripBounds.top}", keyStripBounds.top >= hingeBottom - 0.5.dp)
        assertTrue("Toolbar starts below hinge: ${toolbarBounds.top}", toolbarBounds.top >= hingeBottom - 0.5.dp)
    }

    private fun newConnectedController(
        desktopState: ScreenHostDesktopState,
        isKeyboardVisible: Boolean,
    ): ScreenSessionController {
        val controller = ScreenSessionController(
            hostName = "Studio Mac",
            remoteBridge = FakeScreenHostRemoteBridge(platform = ScreenHostPlatform.MACOS),
            renderBridge = FakeScreenRenderBridge(),
        )
        controller.updateStateForPreview {
            it.copy(
                phase = ScreenConnectionPhase.CONNECTED,
                transportKind = ScreenTransportKind.UDP_ACTIVE,
                desktopState = desktopState,
                inputMode = ScreenInputMode.TRACKPAD,
                qualityPreset = ScreenQualityPreset.AUTO,
                frameWidth = 1920,
                frameHeight = 1080,
                zoom = 1.0f,
                activeSheet = ScreenActiveSheet.NONE,
                isToolbarCollapsed = false,
                isKeyboardVisible = isKeyboardVisible,
            )
        }
        return controller
    }
}
