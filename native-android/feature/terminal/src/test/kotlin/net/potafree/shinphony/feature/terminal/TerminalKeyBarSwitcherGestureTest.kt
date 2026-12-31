package net.potafree.shinphony.feature.terminal

import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.test.junit4.createComposeRule
import androidx.compose.ui.test.onNodeWithTag
import androidx.compose.ui.test.performTouchInput
import androidx.compose.ui.unit.dp
import net.potafree.shinphony.core.models.terminal.KeyBarConfig
import net.potafree.shinphony.core.models.terminal.KeyBarItem
import net.potafree.shinphony.core.models.terminal.TerminalAccessoryAction
import net.potafree.shinphony.design.compose.ShinTheme
import net.potafree.shinphony.feature.terminal.ui.TerminalKeyBar
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Rule
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.RobolectricTestRunner
import org.robolectric.annotation.Config
import org.robolectric.annotation.GraphicsMode

@RunWith(RobolectricTestRunner::class)
@Config(sdk = [35], qualifiers = "en-rUS-w393dp-h851dp-notnight-xxhdpi")
@GraphicsMode(GraphicsMode.Mode.NATIVE)
class TerminalKeyBarSwitcherGestureTest {

    @get:Rule
    val compose = createComposeRule()

    private val switcherTag = KeyBarItem.Action(TerminalAccessoryAction.SWITCHER).identifier
    private val configWithSwitcher = KeyBarConfig(
        pinnedActions = listOf(TerminalAccessoryAction.SWITCHER, TerminalAccessoryAction.ENTER),
    )

    @Test
    fun shortTapTogglesOpenAndClosedWithoutDoubleFiringPinnedAction() {
        var isSheetOpen = false
        var pinnedActionTapCount = 0
        var downAtMs: Long? = null
        var holdPromoted = false
        var upCount = 0
        var cancelCount = 0

        compose.setContent {
            ShinTheme(dark = false) {
                Box(Modifier.fillMaxSize()) {
                    TerminalKeyBar(
                        config = configWithSwitcher,
                        modifierHolds = emptyMap(),
                        onItemTap = {},
                        onModifierLongPress = {},
                        onPinnedActionTap = { action ->
                            if (action == TerminalAccessoryAction.SWITCHER) {
                                pinnedActionTapCount++
                                isSheetOpen = true
                            }
                        },
                        onSwitcherPointerDown = { nowMs ->
                            downAtMs = nowMs
                            holdPromoted = false
                        },
                        onSwitcherHoldThreshold = { _ ->
                            holdPromoted = true
                        },
                        onSwitcherPointerMove = { _, _ -> },
                        onSwitcherPointerUp = { nowMs ->
                            upCount++
                            val elapsed = downAtMs?.let { nowMs - it } ?: 0L
                            if (!holdPromoted && elapsed < 180L) {
                                isSheetOpen = !isSheetOpen
                            }
                            downAtMs = null
                        },
                        onSwitcherPointerCancel = {
                            cancelCount++
                            downAtMs = null
                        },
                        modifier = Modifier.align(Alignment.BottomCenter),
                    )
                }
            }
        }

        // First short tap (< 180 ms): opens sheet cleanly without double-firing onPinnedActionTap.
        compose.onNodeWithTag(switcherTag).performTouchInput {
            down(center)
            advanceEventTime(40L)
            up()
        }
        compose.waitForIdle()
        assertEquals(1, upCount)
        assertEquals(0, cancelCount)
        assertEquals(0, pinnedActionTapCount)
        assertTrue("First short tap should open Quick Switcher sheet", isSheetOpen)

        // Second short tap (< 180 ms): closes sheet cleanly without re-opening via onPinnedActionTap.
        compose.onNodeWithTag(switcherTag).performTouchInput {
            down(center)
            advanceEventTime(40L)
            up()
        }
        compose.waitForIdle()
        assertEquals(2, upCount)
        assertEquals(0, cancelCount)
        assertEquals(0, pinnedActionTapCount)
        assertFalse("Second short tap should close Quick Switcher sheet", isSheetOpen)
    }

    @Test
    fun stationaryHoldPromotesAt180msAndReleaseCommitsPeerWithoutReopeningSheet() {
        var isSheetOpen = false
        var pinnedActionTapCount = 0
        var holdPromoted = false
        var highlightedPeer: String? = null
        var committedPeer: String? = null
        var cancelCount = 0

        compose.setContent {
            ShinTheme(dark = false) {
                Box(Modifier.fillMaxSize()) {
                    TerminalKeyBar(
                        config = configWithSwitcher,
                        modifierHolds = emptyMap(),
                        onItemTap = {},
                        onModifierLongPress = {},
                        onPinnedActionTap = { action ->
                            if (action == TerminalAccessoryAction.SWITCHER) {
                                pinnedActionTapCount++
                                isSheetOpen = true
                            }
                        },
                        onSwitcherPointerDown = { _ ->
                            holdPromoted = false
                            highlightedPeer = null
                        },
                        onSwitcherHoldThreshold = { _ ->
                            holdPromoted = true
                            highlightedPeer = "peer-mru"
                        },
                        onSwitcherPointerMove = { _, _ -> },
                        onSwitcherPointerUp = { _ ->
                            if (holdPromoted) {
                                committedPeer = highlightedPeer
                                isSheetOpen = false
                            } else {
                                isSheetOpen = !isSheetOpen
                            }
                        },
                        onSwitcherPointerCancel = {
                            cancelCount++
                        },
                        modifier = Modifier.align(Alignment.BottomCenter),
                    )
                }
            }
        }

        // Press and hold stationary past 180 ms without releasing yet.
        compose.onNodeWithTag(switcherTag).performTouchInput {
            down(center)
        }
        compose.mainClock.advanceTimeBy(190L)
        compose.waitForIdle()

        assertTrue("Stationary 180 ms hold must trigger onSwitcherHoldThreshold before release", holdPromoted)
        assertEquals("peer-mru", highlightedPeer)
        assertEquals(0, cancelCount)

        // Release commits the highlighted peer and keeps isSheetOpen == false (no clickable re-open).
        compose.onNodeWithTag(switcherTag).performTouchInput {
            advanceEventTime(200L)
            up()
        }
        compose.waitForIdle()

        assertEquals("peer-mru", committedPeer)
        assertFalse("Releasing from scrub must not re-open sheet", isSheetOpen)
        assertEquals(0, pinnedActionTapCount)
        assertEquals(0, cancelCount)
    }

    @Test
    fun holdAndUpwardDragOutsideChipDoesNotCancelOnExitAndStepsPeers() {
        val peers = listOf("peer-0", "peer-1", "peer-2", "peer-3")
        var holdPromoted = false
        var cancelCount = 0
        var upCount = 0
        val moveDeltas = mutableListOf<Float>()
        var highlightedPeer: String? = null
        var committedPeer: String? = null
        val density = compose.density.density
        val stepPx = 48f * density
        val touchSlopPx = 8f * density

        compose.setContent {
            ShinTheme(dark = false) {
                Box(Modifier.fillMaxSize()) {
                    TerminalKeyBar(
                        config = configWithSwitcher,
                        modifierHolds = emptyMap(),
                        onItemTap = {},
                        onModifierLongPress = {},
                        onPinnedActionTap = {},
                        onSwitcherPointerDown = { _ ->
                            holdPromoted = false
                            highlightedPeer = null
                        },
                        onSwitcherHoldThreshold = { _ ->
                            holdPromoted = true
                            highlightedPeer = peers.first()
                        },
                        onSwitcherPointerMove = { _, deltaY ->
                            moveDeltas += deltaY
                            if (kotlin.math.abs(deltaY) >= touchSlopPx) {
                                val travel = (-deltaY - touchSlopPx).coerceAtLeast(0f)
                                val idx = (travel / stepPx).toInt().coerceIn(0, peers.lastIndex)
                                highlightedPeer = peers[idx]
                            }
                        },
                        onSwitcherPointerUp = { _ ->
                            upCount++
                            if (holdPromoted) {
                                committedPeer = highlightedPeer
                            }
                        },
                        onSwitcherPointerCancel = {
                            cancelCount++
                        },
                        modifier = Modifier.align(Alignment.BottomCenter),
                    )
                }
            }
        }

        val dragUpPx = with(compose.density) { 120.dp.toPx() }
        compose.onNodeWithTag(switcherTag).performTouchInput {
            down(center)
        }
        compose.mainClock.advanceTimeBy(190L)
        compose.waitForIdle()
        assertTrue(holdPromoted)

        // Drag -120.dp upwards — far outside the 38.dp chip bounds — in two steps, then release.
        compose.onNodeWithTag(switcherTag).performTouchInput {
            advanceEventTime(210L)
            moveBy(Offset(0f, -dragUpPx / 2f))
            advanceEventTime(30L)
            moveBy(Offset(0f, -dragUpPx / 2f))
            advanceEventTime(30L)
            up()
        }
        compose.waitForIdle()

        assertEquals("Dragging out of 38dp chip bounds must NOT cancel on Exit", 0, cancelCount)
        assertEquals(1, upCount)
        assertTrue("Expected upward move deltas past -100dp, saw $moveDeltas", moveDeltas.any { it <= -(dragUpPx * 0.9f) })
        assertEquals("peer-2", committedPeer)
    }
}
