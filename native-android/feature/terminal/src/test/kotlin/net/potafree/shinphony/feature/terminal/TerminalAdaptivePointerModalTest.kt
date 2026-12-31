package net.potafree.shinphony.feature.terminal

import android.content.Context
import android.view.InputDevice
import android.view.MotionEvent
import android.view.PointerIcon
import androidx.compose.ui.test.assertIsDisplayed
import androidx.compose.ui.test.getUnclippedBoundsInRoot
import androidx.compose.ui.test.junit4.createComposeRule
import androidx.compose.ui.test.onNodeWithTag
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.width
import androidx.test.core.app.ApplicationProvider
import net.potafree.shinphony.core.models.terminal.MouseMode
import net.potafree.shinphony.core.models.terminal.MouseTracking
import net.potafree.shinphony.core.models.terminal.ScreenBuffer
import net.potafree.shinphony.feature.terminal.bridge.TerminalHostModes
import net.potafree.shinphony.feature.terminal.input.TerminalGestureController
import net.potafree.shinphony.feature.terminal.input.TerminalInputView
import net.potafree.shinphony.feature.terminal.links.TerminalLink
import net.potafree.shinphony.feature.terminal.links.TerminalLinkKind
import net.potafree.shinphony.feature.terminal.ui.TerminalWorkspaceController
import net.potafree.shinphony.feature.terminal.ui.TerminalWorkspaceOverlay
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertTrue
import org.junit.Rule
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.RobolectricTestRunner
import org.robolectric.annotation.Config
import org.robolectric.annotation.GraphicsMode

@RunWith(RobolectricTestRunner::class)
@Config(sdk = [35], qualifiers = "en-rUS-w840dp-h700dp-notnight-xxhdpi")
@GraphicsMode(GraphicsMode.Mode.NATIVE)
class TerminalAdaptivePointerModalTest {

    @get:Rule
    val compose = createComposeRule()

    @Test
    fun inputViewResolvesTextPointerIconScrollsOnWheelAndHandlesSecondaryClick() {
        val context = ApplicationProvider.getApplicationContext<Context>()
        val bridge = FakeTerminalHostBridge(
            modes = TerminalHostModes(screen = ScreenBuffer.PRIMARY, mouseMode = MouseMode(MouseTracking.NONE)),
        )
        val gestures = TerminalGestureController(bridge)
        val inputView = TerminalInputView(context)
        inputView.bindBridge(bridge, gestures)

        // 1. Pointer icon resolves to TYPE_TEXT.
        val hover = MotionEvent.obtain(0L, 0L, MotionEvent.ACTION_HOVER_MOVE, 50f, 50f, 0)
        val icon = inputView.onResolvePointerIcon(hover, 0)
        assertNotNull(icon)
        assertEquals(PointerIcon.getSystemIcon(context, PointerIcon.TYPE_TEXT), icon)
        assertTrue(inputView.onGenericMotionEvent(hover))
        hover.recycle()

        // 2. ACTION_SCROLL forwards vertical scroll to gestureController.
        val scrollProps = arrayOf(MotionEvent.PointerProperties().apply { id = 0; toolType = MotionEvent.TOOL_TYPE_MOUSE })
        val scrollCoords = arrayOf(
            MotionEvent.PointerCoords().apply {
                x = 90f
                y = 180f
                setAxisValue(MotionEvent.AXIS_VSCROLL, 1f)
            },
        )
        val scrollEvent = MotionEvent.obtain(
            0L, 10L, MotionEvent.ACTION_SCROLL, 1, scrollProps, scrollCoords,
            0, 0, 1f, 1f, 0, 0, InputDevice.SOURCE_MOUSE, 0,
        )
        assertTrue(inputView.onGenericMotionEvent(scrollEvent))
        assertTrue("Expected positive scrollback lines on wheel up", bridge.scrollDeltas.any { it > 0 })
        scrollEvent.recycle()

        // 3. Secondary click with mouse reporting OFF -> invokes onSecondaryClick callback.
        val secondaryClicks = mutableListOf<Pair<Float, Float>>()
        inputView.onSecondaryClick = { x, y -> secondaryClicks += x to y }

        val rightDown = MotionEvent.obtain(
            0L, 20L, MotionEvent.ACTION_DOWN, 1, scrollProps,
            arrayOf(MotionEvent.PointerCoords().apply { x = 90f; y = 180f }),
            0, MotionEvent.BUTTON_SECONDARY, 1f, 1f, 0, 0, InputDevice.SOURCE_MOUSE, 0,
        )
        assertTrue(inputView.onTouchEvent(rightDown))
        rightDown.recycle()
        val rightUp = MotionEvent.obtain(
            0L, 25L, MotionEvent.ACTION_UP, 1, scrollProps,
            arrayOf(MotionEvent.PointerCoords().apply { x = 90f; y = 180f }),
            0, 0, 1f, 1f, 0, 0, InputDevice.SOURCE_MOUSE, 0,
        )
        assertTrue(inputView.onTouchEvent(rightUp))
        rightUp.recycle()
        assertEquals(listOf(90f to 180f), secondaryClicks)
        assertEquals("", bridge.sentUtf8())

        // 4. Secondary click with mouse reporting ACTIVE -> sends SGR button 2 press + release.
        bridge.modes = TerminalHostModes(
            screen = ScreenBuffer.ALTERNATE,
            mouseMode = MouseMode(MouseTracking.NORMAL),
        )
        val reportDown = MotionEvent.obtain(
            0L, 30L, MotionEvent.ACTION_DOWN, 1, scrollProps,
            arrayOf(MotionEvent.PointerCoords().apply { x = 90f; y = 180f }),
            0, MotionEvent.BUTTON_SECONDARY, 1f, 1f, 0, 0, InputDevice.SOURCE_MOUSE, 0,
        )
        assertTrue(inputView.onTouchEvent(reportDown))
        reportDown.recycle()
        val reportUp = MotionEvent.obtain(
            0L, 35L, MotionEvent.ACTION_UP, 1, scrollProps,
            arrayOf(MotionEvent.PointerCoords().apply { x = 90f; y = 180f }),
            0, 0, 1f, 1f, 0, 0, InputDevice.SOURCE_MOUSE, 0,
        )
        assertTrue(inputView.onTouchEvent(reportUp))
        reportUp.recycle()
        assertEquals(1, secondaryClicks.size) // did NOT invoke menu callback
        assertEquals("\u001b[<2;6;6M\u001b[<2;6;6m", bridge.sentUtf8())
    }

    @Test
    fun appearanceModalCapsAt560dpAndShiftsClearOfBookHinge() {
        val controller = TerminalWorkspaceController(
            bridge = FakeTerminalHostBridge(),
            initialTitle = "book-shell",
            initialDarkChrome = true,
        )
        controller.openAppearanceSheet()

        compose.setContent {
            TerminalWorkspaceOverlay(
                controller = controller,
                darkChrome = true,
                bookHingeLeftDp = 408.dp,
                bookHingeWidthDp = 24.dp,
            ) {}
        }

        val bounds = compose.onNodeWithTag("terminal-appearance-sheet").assertIsDisplayed().getUnclippedBoundsInRoot()
        assertTrue("Modal width (${bounds.width}) must be <= 560dp", bounds.width <= 560.dp + 1.dp)
        val clearsHinge = bounds.right <= 408.dp + 1.dp || bounds.left >= 432.dp - 1.dp
        assertTrue(
            "Modal [${bounds.left}, ${bounds.right}] must not overlap vertical Book hinge [408dp, 432dp]",
            clearsHinge,
        )
    }

    @Test
    fun linkActionOverlayCapsAt560dpAndShiftsClearOfBookHinge() {
        val controller = TerminalWorkspaceController(
            bridge = FakeTerminalHostBridge(),
            initialTitle = "book-shell",
            initialDarkChrome = true,
        )
        controller.showLinkActions(
            TerminalLink(
                text = "https://github.com/potafree/shinphony/pull/1170",
                kind = TerminalLinkKind.URL,
                url = "https://github.com/potafree/shinphony/pull/1170",
                startCol = 0,
                endCol = 47,
            ),
        )

        compose.setContent {
            TerminalWorkspaceOverlay(
                controller = controller,
                darkChrome = true,
                bookHingeLeftDp = 408.dp,
                bookHingeWidthDp = 24.dp,
            ) {}
        }

        val bounds = compose.onNodeWithTag("terminal-link-action-overlay").assertIsDisplayed().getUnclippedBoundsInRoot()
        assertTrue("Link overlay width (${bounds.width}) must be <= 560dp", bounds.width <= 560.dp + 1.dp)
        val clearsHinge = bounds.right <= 408.dp + 1.dp || bounds.left >= 432.dp - 1.dp
        assertTrue(
            "Link overlay [${bounds.left}, ${bounds.right}] must not overlap vertical Book hinge [408dp, 432dp]",
            clearsHinge,
        )
    }
}
