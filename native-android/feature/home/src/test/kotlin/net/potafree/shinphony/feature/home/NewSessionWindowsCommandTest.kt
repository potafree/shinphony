package net.potafree.shinphony.feature.home

import net.potafree.shinphony.core.models.NewSessionDraft
import net.potafree.shinphony.core.models.NewSessionPreset
import net.potafree.shinphony.core.models.server.ServerPlatform
import org.junit.Assert.assertEquals
import org.junit.Test

class NewSessionWindowsCommandTest {
    @Test fun powershell51DirectoryAndPreset() {
        val draft = NewSessionDraft("windows", "C:\\team's project", NewSessionPreset.CODEX)
        assertEquals("Set-Location -LiteralPath 'C:\\team''s project'; codex", buildNewSessionCommand(draft, ServerPlatform.WINDOWS))
        assertEquals("Set-Location -LiteralPath 'C:\\team''s project'", buildNewSessionCommand(draft.copy(preset = NewSessionPreset.SHELL), ServerPlatform.WINDOWS))
        assertEquals("claude", buildNewSessionCommand(draft.copy(directory = "", preset = NewSessionPreset.CLAUDE), ServerPlatform.WINDOWS))
    }

    @Test fun cmdShellEntersPowerShellWithEncodedLiteralDirectory() {
        val command = buildNewSessionCommand(
            NewSessionDraft("windows", "C:\\team's project", NewSessionPreset.CLAUDE),
            ServerPlatform.WINDOWS,
            windowsCmdShell = true,
        )
        val script = java.util.Base64.getDecoder().decode(command.substringAfter("-EncodedCommand ")).toString(Charsets.UTF_16LE)
        assertEquals("Set-Location -LiteralPath 'C:\\team''s project'; claude", script)
    }
}
