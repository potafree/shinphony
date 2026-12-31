package net.potafree.shinphony.feature.home

import androidx.compose.ui.test.assertIsDisplayed
import androidx.compose.ui.test.junit4.createComposeRule
import androidx.compose.ui.test.longClick
import androidx.compose.ui.test.onNodeWithTag
import androidx.compose.ui.test.performClick
import androidx.compose.ui.test.performTouchInput
import net.potafree.shinphony.core.inventory.HomeComputerSummary
import net.potafree.shinphony.core.inventory.HomeInventorySnapshot
import net.potafree.shinphony.core.models.server.ServerPlatform
import net.potafree.shinphony.core.models.server.ServerProfile
import org.junit.Assert.assertEquals
import org.junit.Rule
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.RobolectricTestRunner
import org.robolectric.annotation.Config

@RunWith(RobolectricTestRunner::class)
class HomeRemoteScreenEntryTest {

    @get:Rule
    val compose = createComposeRule()

    private fun sampleServerController(): HomeController {
        val mac = ServerProfile(
            id = "srv-mac",
            name = "Studio Mac",
            host = "studio.example.test",
            username = "dev",
        )
        val snapshot = HomeInventorySnapshot(
            computers = listOf(
                HomeComputerSummary(
                    server = mac,
                    platform = ServerPlatform.DARWIN,
                    connected = true,
                ),
            ),
        )
        return HomeController(initialState = HomeUiState(snapshot = snapshot))
    }

    @Test
    @Config(sdk = [35], qualifiers = "en-rUS-w393dp-h852dp-notnight-xxhdpi")
    fun homeScreen_exposesRemoteScreenInComputerContextMenuAndHeaderAddMenuWithoutInlinePill() {
        val controller = sampleServerController()
        val opened = mutableListOf<String>()

        compose.setContent {
            HomeScreen(
                controller = controller,
                darkChrome = false,
                onOpenRemoteScreen = { serverId -> opened.add(serverId) },
            )
        }

        // No inline button soup pill on Computer card.
        compose.onNodeWithTag("computer-remote-screen-srv-mac").assertDoesNotExist()

        // Reachable via Computer row long-press Context Menu.
        compose.onNodeWithTag("home-computer-srv-mac").performTouchInput { longClick() }
        compose.onNodeWithTag("computer-menu-remote-screen-srv-mac").assertIsDisplayed().performClick()
        assertEquals(listOf("srv-mac"), opened)

        // Also reachable via top-bar '+' DropdownMenu.
        compose.onNodeWithTag("home-header-add-computer").performClick()
        compose.onNodeWithTag("home-add-menu-remote-screen").assertIsDisplayed().performClick()
        assertEquals(listOf("srv-mac", "srv-mac"), opened)
    }

    @Test
    @Config(sdk = [35], qualifiers = "en-rUS-w393dp-h852dp-notnight-xxhdpi")
    fun homeScreen_omitsRemoteScreenEntryWhenCallbackNull() {
        val controller = sampleServerController()

        compose.setContent {
            HomeScreen(
                controller = controller,
                darkChrome = false,
            )
        }

        compose.onNodeWithTag("computer-remote-screen-srv-mac").assertDoesNotExist()
        compose.onNodeWithTag("home-computer-srv-mac").performTouchInput { longClick() }
        compose.onNodeWithTag("computer-context-menu-srv-mac").assertIsDisplayed()
        compose.onNodeWithTag("computer-menu-remote-screen-srv-mac").assertDoesNotExist()
    }
}
