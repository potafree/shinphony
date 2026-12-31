package net.potafree.shinphony.feature.home

import androidx.compose.runtime.mutableStateOf
import androidx.compose.ui.test.*
import androidx.compose.ui.test.junit4.createComposeRule
import net.potafree.shinphony.core.models.NewSessionDraft
import net.potafree.shinphony.core.models.NewSessionPreset
import net.potafree.shinphony.core.models.server.ServerProfile
import net.potafree.shinphony.design.compose.ShinTheme
import org.junit.Assert.assertEquals
import org.junit.Rule
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.RobolectricTestRunner
import org.robolectric.annotation.Config

@RunWith(RobolectricTestRunner::class)
@Config(sdk = [35], qualifiers = "en-rUS-w393dp-h852dp")
class NewSessionSheetTest {
    @get:Rule val compose = createComposeRule()

    @Test fun commandsEscapeDirectoryAndRespectPreset() {
        val draft = NewSessionDraft("one", "/srv/team's project", NewSessionPreset.CODEX)
        assertEquals("cd '/srv/team'\\''s project' && codex", buildNewSessionCommand(draft))
        assertEquals("claude", buildNewSessionCommand(draft.copy(directory = "", preset = NewSessionPreset.CLAUDE)))
        assertEquals("cd '/srv/team'\\''s project'", buildNewSessionCommand(draft.copy(preset = NewSessionPreset.SHELL)))
        assertEquals("", buildNewSessionCommand(NewSessionDraft("one")))
        assertEquals("cd './-project' && claude", buildNewSessionCommand(draft.copy(directory = "-project", preset = NewSessionPreset.CLAUDE)))
        assertEquals("cd '/srv/path '", buildNewSessionCommand(draft.copy(directory = "/srv/path ", preset = NewSessionPreset.SHELL)))
        assertEquals("git status", buildNewSessionCommand(draft.copy(directory = "", preset = NewSessionPreset.CUSTOM, customCommand = "git status")))
    }

    @Test fun selectsComputerDirectoryAndCustomCommand() {
        var result: NewSessionDraft? = null
        compose.setContent {
            ShinTheme {
                NewSessionSheet(
                    servers = listOf(profile("one"), profile("two")),
                    recentDirectories = listOf("/srv/project"),
                    onStart = { result = it },
                    onDismiss = {},
                )
            }
        }
        compose.onNodeWithText("two").performClick()
        compose.onNodeWithText("/srv/project").performClick()
        compose.onNodeWithText("Custom").performClick()
        compose.onNodeWithTag("new-session-start").assertIsNotEnabled()
        compose.onNodeWithTag("new-session-command").performTextInput("git status")
        compose.onNodeWithTag("new-session-label").performTextInput("Review")
        compose.onNodeWithTag("new-session-start").performClick()
        compose.runOnIdle {
            assertEquals(NewSessionDraft("two", "/srv/project", NewSessionPreset.CUSTOM, "git status", "Review"), result)
        }
    }

    @Test fun cannotStartWithoutComputer() {
        compose.setContent { ShinTheme { NewSessionSheet(emptyList(), onStart = {}, onDismiss = {}) } }
        compose.onNodeWithTag("new-session-start").assertIsNotEnabled()
    }

    @Test fun removingSelectedComputerRequiresReselection() {
        val servers = mutableStateOf(listOf(profile("one"), profile("two")))
        compose.setContent {
            ShinTheme { NewSessionSheet(servers.value, onStart = {}, onDismiss = {}) }
        }
        compose.runOnIdle { servers.value = listOf(profile("two")) }
        compose.onNodeWithTag("new-session-start").assertIsNotEnabled()
        compose.onNodeWithText("two").performClick()
        compose.onNodeWithTag("new-session-start").assertIsEnabled()
    }

    private fun profile(id: String) = ServerProfile(id = id, name = id, host = "dev.example", username = "tester")
}
