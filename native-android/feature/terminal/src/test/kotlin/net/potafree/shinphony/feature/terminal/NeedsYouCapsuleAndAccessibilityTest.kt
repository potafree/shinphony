package net.potafree.shinphony.feature.terminal

import androidx.core.view.ViewCompat
import androidx.test.core.app.ApplicationProvider
import net.potafree.shinphony.core.models.terminal.TerminalCellPos
import net.potafree.shinphony.feature.terminal.accessibility.TerminalOutputAnnouncer
import net.potafree.shinphony.feature.terminal.accessibility.TerminalRowAccessibilityDelegate
import net.potafree.shinphony.feature.terminal.bridge.TerminalHostModes
import net.potafree.shinphony.feature.terminal.input.TerminalInputView
import net.potafree.shinphony.feature.terminal.ui.NeedsYouAlert
import net.potafree.shinphony.feature.terminal.ui.TerminalWorkspaceController
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.RobolectricTestRunner
import org.robolectric.annotation.Config

@RunWith(RobolectricTestRunner::class)
@Config(sdk = [35])
class NeedsYouCapsuleAndAccessibilityTest {

    @Test
    fun needsYouAlertStateFlowSupportsShowJumpAndDismiss() {
        val bridge = FakeTerminalHostBridge()
        val controller = TerminalWorkspaceController(bridge = bridge, initialTitle = "active-shell")
        assertNull(controller.state.value.needsYouAlert)

        val alert = NeedsYouAlert(
            sessionId = "sess-build-2",
            title = "build-runner",
            summary = "Waiting for approval",
        )
        controller.showNeedsYouAlert(alert)
        assertEquals(alert, controller.state.value.needsYouAlert)

        val jumpedIds = mutableListOf<String>()
        val jumped = controller.jumpToNeedsYouAlert { jumpedIds.add(it) }
        assertEquals("sess-build-2", jumped)
        assertEquals(listOf("sess-build-2"), jumpedIds)
        assertNull(controller.state.value.needsYouAlert)

        controller.showNeedsYouAlert(alert)
        controller.dismissNeedsYouAlert()
        assertNull(controller.state.value.needsYouAlert)
    }

    @Test
    fun rowAccessibilityAllocatesZeroNodesWhenTalkBackDisabledAndBuildsRowsWhenEnabled() {
        val context = ApplicationProvider.getApplicationContext<android.content.Context>()
        val bridge = FakeTerminalHostBridge(
            modes = TerminalHostModes(cols = 40, rows = 3),
            visibleRows = listOf(
                "dev % ls -la   ",
                "README.md",
                "",
            ),
            cursorPosition = TerminalCellPos(row = 1, col = 9),
        )
        var talkBackEnabled = false
        val view = TerminalInputView(context)
        view.bindBridge(bridge)

        val delegate = TerminalRowAccessibilityDelegate(
            hostView = view,
            bridgeProvider = { bridge },
            isAccessibilityActive = { talkBackEnabled },
        )
        ViewCompat.setAccessibilityDelegate(view, delegate)

        // When TalkBack is disabled: 0 provider allocations, 0 row text reads.
        assertNull(delegate.getAccessibilityNodeProvider(view))
        assertEquals(0, delegate.virtualNodeBuildCount)
        assertEquals(0, bridge.visibleRowTextCalls)

        // Enable TalkBack: virtual row nodes & cursor node built lazily on demand.
        talkBackEnabled = true
        val provider = delegate.getAccessibilityNodeProvider(view)
        assertNotNull(provider)

        val hostNode = provider!!.createAccessibilityNodeInfo(TerminalRowAccessibilityDelegate.HOST_VIEW_ID)
        assertNotNull(hostNode)
        // 3 visible rows + 1 cursor node = 4 virtual children
        assertEquals(4, hostNode!!.childCount)

        val row0 = provider.createAccessibilityNodeInfo(0)
        assertNotNull(row0)
        assertEquals("Row 1: dev % ls -la", row0!!.contentDescription?.toString())

        val row1 = provider.createAccessibilityNodeInfo(1)
        assertNotNull(row1)
        assertEquals("Row 2: README.md", row1!!.contentDescription?.toString())

        val cursorNode = provider.createAccessibilityNodeInfo(TerminalRowAccessibilityDelegate.CURSOR_VIRTUAL_ID)
        assertNotNull(cursorNode)
        assertEquals("Cursor at row 2, column 10", cursorNode!!.contentDescription?.toString())
        assertTrue(delegate.virtualNodeBuildCount >= 3)
    }

    @Test
    fun outputAnnouncerSuppressesWhenOffDropsEchoAndThrottlesCoalescedOutput() {
        var enabled = false
        val announcer = TerminalOutputAnnouncer(isAccessibilityActive = { enabled })

        // Off -> never announces or buffers.
        assertNull(announcer.noteOutput("hello", atMs = 1_000L))
        assertFalse(announcer.hasBufferedOutput)
        assertEquals(0, announcer.announcementCount)

        enabled = true
        // Echo within 300ms of keystroke -> dropped.
        announcer.noteKeystroke(atMs = 2_000L)
        assertNull(announcer.noteOutput("a", atMs = 2_150L))
        assertFalse(announcer.hasBufferedOutput)

        // After echo window -> announces immediately.
        assertEquals("build ok", announcer.noteOutput("build ok", atMs = 2_500L))
        assertEquals(1, announcer.announcementCount)

        // Within 1000ms throttle -> buffered & coalesced.
        assertNull(announcer.noteOutput("line 1", atMs = 2_900L))
        assertNull(announcer.noteOutput("line 2", atMs = 3_200L))
        assertTrue(announcer.hasBufferedOutput)

        // Flush after 1000ms emits coalesced text capped at 200 chars.
        assertEquals("line 1\nline 2", announcer.flush(atMs = 3_500L))
        assertFalse(announcer.hasBufferedOutput)
        assertEquals(2, announcer.announcementCount)

        // Tail cap at 200 chars keeps newest text.
        val longText = "A".repeat(150) + "B".repeat(120)
        val capped = announcer.noteOutput(longText, atMs = 5_000L)
        assertNotNull(capped)
        assertEquals(TerminalOutputAnnouncer.MAXIMUM_CHARACTERS, capped!!.length)
        assertTrue(capped.endsWith("B".repeat(120)))
    }
}
