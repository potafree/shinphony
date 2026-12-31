package net.potafree.shinphony.design.compose

import androidx.compose.foundation.layout.Column
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableIntStateOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Modifier
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.test.assertIsDisplayed
import androidx.compose.ui.test.assertIsSelected
import androidx.compose.ui.test.junit4.createComposeRule
import androidx.compose.ui.test.onNodeWithContentDescription
import androidx.compose.ui.test.onNodeWithTag
import androidx.compose.ui.test.onNodeWithText
import androidx.compose.ui.test.performClick
import androidx.compose.ui.test.performTextInput
import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Rule
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.RobolectricTestRunner
import org.robolectric.annotation.Config

@RunWith(RobolectricTestRunner::class)
@Config(sdk = [35])
class ShinComponentsInteractionTest {

    @get:Rule
    val compose = createComposeRule()

    @Test
    fun segmentedControlSelectsOption() {
        var selected by mutableIntStateOf(0)
        compose.setContent {
            ShinTheme(dark = false) {
                ShinSegmentedControl(
                    options = listOf("New session", "New window"),
                    selectedIndex = selected,
                    onSelect = { selected = it },
                )
            }
        }
        compose.onNodeWithText("New session").assertIsSelected()
        compose.onNodeWithText("New window").performClick()
        assertEquals(1, selected)
        compose.onNodeWithText("New window").assertIsSelected()
    }

    @Test
    fun groupedRowClickAndDisabledState() {
        var clicks = 0
        var disabledClicks = 0
        compose.setContent {
            ShinTheme(dark = true) {
                ShinGroupedSection(header = "Connection") {
                    ShinGroupedRow(
                        title = "SSH Keys",
                        subtitle = "Ed25519 hardware-backed",
                        value = "2 keys",
                        leadingIcon = ShinIcons.Key,
                        leadingIconInBadge = true,
                        showDivider = true,
                        onClick = { clicks++ },
                    )
                    ShinGroupedRow(
                        title = "Disabled Row",
                        enabled = false,
                        onClick = { disabledClicks++ },
                    )
                }
            }
        }
        compose.onNodeWithText("Connection").assertIsDisplayed()
        compose.onNodeWithText("SSH Keys").performClick()
        compose.onNodeWithText("Disabled Row").performClick()
        assertEquals(1, clicks)
        assertEquals(0, disabledClicks)
    }

    @Test
    fun switchTogglesState() {
        var checked by mutableStateOf(false)
        compose.setContent {
            ShinTheme(dark = false) {
                ShinSwitch(
                    label = "Follow system appearance",
                    checked = checked,
                    onCheckedChange = { checked = it },
                )
            }
        }
        compose.onNodeWithText("Follow system appearance").performClick()
        assertTrue(checked)
    }

    @Test
    fun textFieldShowsLabelAboveAcceptsInputAndDisplaysError() {
        var text by mutableStateOf("")
        compose.setContent {
            ShinTheme(dark = false) {
                ShinTextField(
                    value = text,
                    onValueChange = { text = it },
                    label = "Host address",
                    placeholder = "mac-mini.local",
                    errorText = "Host is required",
                    modifier = Modifier.testTag("host-field"),
                    inputTestTag = "host-field-input",
                )
            }
        }
        compose.onNodeWithText("Host address").assertIsDisplayed()
        compose.onNodeWithText("Host is required").assertIsDisplayed()
        compose.onNodeWithTag("host-field-input").performTextInput("studio.lan")
        assertEquals("studio.lan", text)
    }

    @Test
    fun sheetHeaderDismissAndActionFireCallbacks() {
        var dismissed = false
        var saved = false
        compose.setContent {
            ShinTheme(dark = false) {
                ShinSheetHeader(
                    title = "New Session",
                    dismissLabel = "Cancel",
                    onDismiss = { dismissed = true },
                    actionLabel = "Start",
                    onAction = { saved = true },
                )
            }
        }
        compose.onNodeWithText("New Session").assertIsDisplayed()
        compose.onNodeWithText("Cancel").performClick()
        compose.onNodeWithText("Start").performClick()
        assertTrue(dismissed)
        assertTrue(saved)
    }

    @Test
    fun buttonsAndActionPillsInvokeCallbacks() {
        var primary = 0
        var secondary = 0
        var destructive = 0
        var iconTap = 0
        var pillTap = 0
        compose.setContent {
            ShinTheme(dark = true) {
                Column {
                    ShinPrimaryButton(text = "Connect", onClick = { primary++ })
                    ShinSecondaryButton(text = "Details", onClick = { secondary++ })
                    ShinDestructiveButton(text = "Disconnect", onClick = { destructive++ })
                    ShinIconButton(
                        icon = ShinIcons.Settings,
                        contentDescription = "Settings",
                        onClick = { iconTap++ },
                    )
                    ShinActionPill(
                        label = "Terminal",
                        icon = ShinIcons.Terminal,
                        onClick = { pillTap++ },
                    )
                }
            }
        }
        compose.onNodeWithText("Connect").performClick()
        compose.onNodeWithText("Details").performClick()
        compose.onNodeWithText("Disconnect").performClick()
        compose.onNodeWithContentDescription("Settings").performClick()
        compose.onNodeWithText("Terminal").performClick()
        assertEquals(1, primary)
        assertEquals(1, secondary)
        assertEquals(1, destructive)
        assertEquals(1, iconTap)
        assertEquals(1, pillTap)
    }
}
