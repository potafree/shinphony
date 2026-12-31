package net.potafree.shinphony.feature.settings

import androidx.activity.ComponentActivity
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.ui.Modifier
import androidx.compose.ui.test.assertIsDisplayed
import androidx.compose.ui.test.assertIsSelected
import androidx.compose.ui.test.getBoundsInRoot
import androidx.compose.ui.test.junit4.createAndroidComposeRule
import androidx.compose.ui.test.onNodeWithTag
import androidx.compose.ui.test.performClick
import androidx.compose.ui.test.performScrollTo
import androidx.compose.ui.unit.dp
import kotlinx.coroutines.test.runTest
import net.potafree.shinphony.core.store.InMemoryKeyValueStore
import net.potafree.shinphony.design.compose.ShinTheme
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Rule
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.RobolectricTestRunner
import org.robolectric.annotation.Config

@RunWith(RobolectricTestRunner::class)
class SettingsTwoPaneSelectionTest {

    @get:Rule
    val compose = createAndroidComposeRule<ComponentActivity>()

    @Test
    fun layoutResolve_respectsMediumSinglePaneExpandedTwoPaneAxSafetyValveAndBookHinge() {
        assertEquals(
            SettingsLayoutMode.SINGLE_PANE,
            SettingsTwoPaneLayout.resolve(maxWidthDp = 393f, fontScale = 1.0f).mode,
        )
        assertEquals(
            SettingsLayoutMode.SINGLE_PANE,
            SettingsTwoPaneLayout.resolve(maxWidthDp = 600f, fontScale = 1.0f).mode,
        )
        assertEquals(
            SettingsLayoutMode.SINGLE_PANE,
            SettingsTwoPaneLayout.resolve(maxWidthDp = 839f, fontScale = 1.0f).mode,
        )

        val expanded = SettingsTwoPaneLayout.resolve(maxWidthDp = 840f, fontScale = 1.0f)
        assertEquals(SettingsLayoutMode.TWO_PANE_EXPANDED, expanded.mode)
        assertEquals(320f, expanded.leftPaneWidthDp, 0.01f)
        assertEquals(0f, expanded.hingeWidthDp, 0.01f)

        // AX safety valve: fontScale >= 1.5f with width < 1000dp collapses to single column
        assertEquals(
            SettingsLayoutMode.SINGLE_PANE,
            SettingsTwoPaneLayout.resolve(maxWidthDp = 900f, fontScale = 1.5f).mode,
        )
        assertEquals(
            SettingsLayoutMode.TWO_PANE_EXPANDED,
            SettingsTwoPaneLayout.resolve(maxWidthDp = 1000f, fontScale = 1.5f).mode,
        )

        // Book hinge activates 2-pane snapped to hingeLeftDp and hingeWidthDp
        val book = SettingsTwoPaneLayout.resolve(
            maxWidthDp = 840f,
            fontScale = 1.0f,
            bookHingeLeftDp = 408f,
            bookHingeWidthDp = 24f,
        )
        assertEquals(SettingsLayoutMode.TWO_PANE_BOOK, book.mode)
        assertEquals(408f, book.leftPaneWidthDp, 0.01f)
        assertEquals(24f, book.hingeWidthDp, 0.01f)
    }

    @Test
    fun navigationMapping_identifiesOwningCategoriesAndNestedDetails() {
        assertEquals(SettingsTwoPaneCategory.LANGUAGE, SettingsTwoPaneNavigation.DEFAULT_CATEGORY)
        assertTrue(SettingsTwoPaneNavigation.isNestedDetail(SettingsSubSheet.PUSH_SETUP))
        assertTrue(SettingsTwoPaneNavigation.isNestedDetail(SettingsSubSheet.NOTIFICATION_PREVIEW))
        assertTrue(SettingsTwoPaneNavigation.isNestedDetail(SettingsSubSheet.KNOWN_HOSTS))
        assertTrue(SettingsTwoPaneNavigation.isNestedDetail(SettingsSubSheet.KEY_DETAIL))
        assertTrue(SettingsTwoPaneNavigation.isNestedDetail(SettingsSubSheet.KEY_IMPORT))
        assertFalse(SettingsTwoPaneNavigation.isNestedDetail(SettingsSubSheet.LANGUAGE_PICKER))
        assertFalse(SettingsTwoPaneNavigation.isNestedDetail(SettingsSubSheet.SSH_KEYS))
        assertFalse(SettingsTwoPaneNavigation.isNestedDetail(SettingsSubSheet.NONE))

        assertEquals(
            SettingsTwoPaneCategory.NOTIFICATIONS,
            SettingsTwoPaneNavigation.categoryForSubSheet(SettingsSubSheet.PUSH_SETUP),
        )
        assertEquals(
            SettingsTwoPaneCategory.SECURITY,
            SettingsTwoPaneNavigation.categoryForSubSheet(SettingsSubSheet.KNOWN_HOSTS),
        )
        assertEquals(
            SettingsTwoPaneCategory.SSH_KEYS,
            SettingsTwoPaneNavigation.categoryForSubSheet(SettingsSubSheet.KEY_DETAIL),
        )
    }

    @Test
    @Config(sdk = [35], qualifiers = "en-rUS-w1180dp-h820dp-night-xhdpi")
    fun tabletLandscape_activatesTwoPaneDefaultsToLanguageSwitchesInPlaceAndPopsNestedBack() = runTest {
        val store = AppSettingsStore(InMemoryKeyValueStore())
        val controller = SettingsController(store, appVersion = "1.5.0 (300)")
        controller.load()
        var closeSettingsCount = 0

        compose.setContent {
            ShinTheme(dark = true) {
                SettingsScreen(
                    controller = controller,
                    onBack = { closeSettingsCount++ },
                    modifier = Modifier.fillMaxSize(),
                )
            }
        }

        // Two-pane active: left sidebar + right detail pane, defaulting to Language.
        compose.onNodeWithTag("settings-2pane-layout").assertIsDisplayed()
        compose.onNodeWithTag("settings-sidebar-pane").assertIsDisplayed()
        compose.onNodeWithTag("settings-detail-pane").assertIsDisplayed()
        compose.onNodeWithTag("settings-language-picker").assertIsDisplayed()
        compose.onNodeWithTag("settings-row-language").assertIsSelected()

        // Switch to Security in sidebar -> right pane updates in place, left sidebar stays visible.
        compose.onNodeWithTag("settings-row-security").performClick()
        compose.waitForIdle()
        compose.onNodeWithTag("settings-sidebar-pane").assertIsDisplayed()
        compose.onNodeWithTag("settings-security-subpage").assertIsDisplayed()
        compose.onNodeWithTag("settings-row-security").assertIsSelected()

        // Open nested Known Hosts inside right pane -> Back pops nested detail cleanly before closing Settings.
        compose.onNodeWithTag("settings-row-known-hosts").performScrollTo().performClick()
        compose.waitForIdle()
        compose.onNodeWithTag("settings-known-hosts-sheet").assertIsDisplayed()
        compose.onNodeWithTag("settings-row-security").assertIsSelected()

        compose.runOnUiThread {
            compose.activity.onBackPressedDispatcher.onBackPressed()
        }
        compose.waitForIdle()
        compose.onNodeWithTag("settings-security-subpage").assertIsDisplayed()
        assertEquals(0, closeSettingsCount)

        // Switch to Terminal & KeyBar and Licenses in place.
        compose.onNodeWithTag("settings-row-terminal").performClick()
        compose.waitForIdle()
        compose.onNodeWithTag("settings-terminal-subpage").assertIsDisplayed()
        compose.onNodeWithTag("settings-row-terminal").assertIsSelected()

        compose.onNodeWithTag("settings-row-licenses").performScrollTo().performClick()
        compose.waitForIdle()
        compose.onNodeWithTag("settings-licenses-sheet").assertIsDisplayed()
        compose.onNodeWithTag("settings-row-licenses").assertIsSelected()
    }

    @Test
    @Config(sdk = [35], qualifiers = "en-rUS-w840dp-h700dp-notnight-xxhdpi")
    fun bookHinge_snapsSidebarAndDetailAroundVerticalHingeBand() = runTest {
        val store = AppSettingsStore(InMemoryKeyValueStore())
        val controller = SettingsController(store, appVersion = "1.5.0 (300)")
        controller.load()

        compose.setContent {
            ShinTheme(dark = false) {
                SettingsScreen(
                    controller = controller,
                    onBack = {},
                    bookHingeLeftDp = 408.dp,
                    bookHingeWidthDp = 24.dp,
                    modifier = Modifier.fillMaxSize(),
                )
            }
        }

        val sidebarBounds = compose.onNodeWithTag("settings-sidebar-pane").assertIsDisplayed().getBoundsInRoot()
        val hingeBounds = compose.onNodeWithTag("settings-book-hinge-gap").assertIsDisplayed().getBoundsInRoot()
        val detailBounds = compose.onNodeWithTag("settings-detail-pane").assertIsDisplayed().getBoundsInRoot()

        assertTrue("Sidebar ends at hinge left: ${sidebarBounds.right}", sidebarBounds.right <= 408.5.dp)
        assertTrue("Hinge starts at 408dp: ${hingeBounds.left}", hingeBounds.left >= 407.5.dp)
        assertTrue("Hinge ends at 432dp: ${hingeBounds.right}", hingeBounds.right <= 432.5.dp)
        assertTrue("Detail starts after hinge: ${detailBounds.left}", detailBounds.left >= 431.5.dp)
    }

    @Test
    @Config(sdk = [35], qualifiers = "en-rUS-w1180dp-h820dp-night-xhdpi")
    fun inlineConfirmOverlay_capsCardWidthAt560dpOnWideTablet() {
        compose.setContent {
            ShinTheme(dark = true) {
                SettingsInlineConfirmOverlay(
                    message = "Remove trusted host key?",
                    confirmLabel = "Remove",
                    cancelLabel = "Cancel",
                    onConfirm = {},
                    onCancel = {},
                    overlayTestTag = "test-confirm-overlay",
                    confirmTestTag = "test-confirm-ok",
                    cancelTestTag = "test-confirm-cancel",
                    modifier = Modifier.fillMaxSize(),
                )
            }
        }

        val cardBounds = compose.onNodeWithTag("settings-confirm-card").assertIsDisplayed().getBoundsInRoot()
        assertTrue(
            "Confirm card width ${cardBounds.right - cardBounds.left} must be <= 560dp",
            (cardBounds.right - cardBounds.left) <= 560.5.dp,
        )
    }
}
