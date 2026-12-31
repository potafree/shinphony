package net.potafree.shinphony.design.compose

import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.ui.Modifier
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.test.MouseButton
import androidx.compose.ui.test.junit4.createComposeRule
import androidx.compose.ui.test.onNodeWithTag
import androidx.compose.ui.test.onRoot
import androidx.compose.ui.test.performMouseInput
import androidx.compose.ui.unit.dp
import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Rule
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.RobolectricTestRunner
import org.robolectric.annotation.Config

@RunWith(RobolectricTestRunner::class)
@Config(sdk = [35], qualifiers = "en-rUS-w840dp-h700dp-xhdpi")
class ShinAdaptiveTest {
    @get:Rule val compose = createComposeRule()

    @Test fun widthBreakpoints() {
        assertEquals(ShinWindowWidthClass.COMPACT, shinWindowWidthClass(599.9.dp))
        assertEquals(ShinWindowWidthClass.MEDIUM, shinWindowWidthClass(600.dp))
        assertEquals(ShinWindowWidthClass.MEDIUM, shinWindowWidthClass(839.9.dp))
        assertEquals(ShinWindowWidthClass.EXPANDED, shinWindowWidthClass(840.dp))
    }

    @Test fun dashboardColumnsFitMinimumWidthAndClamp() {
        assertEquals(1, shinDashboardColumns(195.dp, 1f))
        assertEquals(2, shinDashboardColumns(404.dp, 1f))
        assertEquals(4, shinDashboardColumns(820.dp, 1f))
        assertEquals(5, shinDashboardColumns(2000.dp, 1f))
        assertEquals(1, shinDashboardColumns(650.dp, 1.5f))
        assertEquals(2, shinDashboardColumns(652.dp, 1.5f))
        assertEquals(3, shinDashboardColumns(2000.dp, 2f))
    }

    @Test fun secondaryClickInvokesOnlyContextAction() {
        var primary = 0
        var secondary = 0
        compose.setContent {
            ShinTheme(dark = true) {
                Box(Modifier.fillMaxWidth().height(100.dp)
                    .shinPointerHover()
                    .shinSecondaryClick { secondary++ }
                    .clickable { primary++ }.testTag("target"))
            }
        }
        compose.onNodeWithTag("target").performMouseInput {
            moveTo(center)
            press(MouseButton.Secondary)
            release(MouseButton.Secondary)
        }
        assertEquals(1, secondary)
        assertEquals(0, primary)
        compose.onNodeWithTag("target").performMouseInput {
            moveTo(center)
            press(MouseButton.Primary)
            release(MouseButton.Primary)
        }
        assertEquals(1, secondary)
        assertEquals(1, primary)
    }

    @Test fun modalStaysWithinWidestBookPane() {
        compose.setContent {
            ShinTheme(dark = true) {
                ShinAdaptiveModalCard(
                    bookHingeLeftDp = 300.dp,
                    bookHingeWidthDp = 24.dp,
                    onDismiss = {},
                ) {
                    Box(Modifier.fillMaxWidth().height(100.dp).testTag("content"))
                }
            }
        }
        val bounds = compose.onNodeWithTag("content").fetchSemanticsNode().boundsInRoot
        assertTrue(bounds.left >= 648f)
        assertTrue(bounds.right <= 1680f)
        assertEquals((648f + 1680f) / 2f, bounds.center.x, 2f)
    }

    @Test
    @Config(sdk = [35], qualifiers = "en-rUS-w393dp-h852dp-xhdpi")
    fun compactModalIsBottomAnchored() {
        compose.setContent {
            ShinTheme(dark = true) {
                ShinAdaptiveModalCard(onDismiss = {}) {
                    Box(Modifier.fillMaxWidth().height(100.dp).testTag("content"))
                }
            }
        }
        val bounds = compose.onNodeWithTag("content").fetchSemanticsNode().boundsInRoot
        val root = compose.onRoot().fetchSemanticsNode().boundsInRoot
        assertEquals(root.width, bounds.width, 1f)
        assertEquals(root.bottom, bounds.bottom, 1f)
    }

    @Test
    @Config(sdk = [35], qualifiers = "en-rUS-w1180dp-h820dp-xhdpi")
    fun expandedModalIsCenteredAndCapped() {
        compose.setContent {
            ShinTheme(dark = false) {
                ShinAdaptiveModalCard(onDismiss = {}) {
                    Box(Modifier.fillMaxWidth().height(100.dp).testTag("content"))
                }
            }
        }
        val bounds = compose.onNodeWithTag("content").fetchSemanticsNode().boundsInRoot
        val root = compose.onRoot().fetchSemanticsNode().boundsInRoot
        assertEquals(1120f, bounds.width, 1f)
        assertEquals(root.center.x, bounds.center.x, 1f)
        assertEquals(root.center.y, bounds.center.y, 1f)
    }

}
