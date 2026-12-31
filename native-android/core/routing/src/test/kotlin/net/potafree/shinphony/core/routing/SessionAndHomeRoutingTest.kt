package net.potafree.shinphony.core.routing

import net.potafree.shinphony.core.models.session.HomePinRecord
import net.potafree.shinphony.core.models.session.OpenSessionRecord
import net.potafree.shinphony.core.models.session.SessionProvider
import net.potafree.shinphony.core.models.session.SessionTarget
import org.junit.jupiter.api.Assertions.assertEquals
import org.junit.jupiter.api.Assertions.assertNull
import org.junit.jupiter.api.Assertions.assertTrue
import org.junit.jupiter.api.Test

class SessionAndHomeRoutingTest {
    private fun hcTarget(
        name: String,
        hcSocket: String? = "/run/hc.sock",
        hcCoreId: String? = "core-1",
        hcCreatedMs: Long? = 1000L,
        hcName: String? = null,
        hcSpace: String? = "Ops",
        hcTitle: String? = "Auto prompt text",
    ) = SessionTarget(
        provider = SessionProvider.HC,
        identity = "",
        name = name,
        hcName = hcName,
        hcSpace = hcSpace,
        hcSocket = hcSocket,
        hcCoreId = hcCoreId,
        hcCreatedMs = hcCreatedMs,
        hcTitle = hcTitle,
    )

    @Test
    fun `session routing matches exact identity and partial hc incarnation without cross matching`() {
        val full = hcTarget(name = "t1", hcCreatedMs = 1000L)
        val partial = hcTarget(name = "t1", hcSocket = null, hcCoreId = null, hcCreatedMs = null)
        val differentIncarnation = hcTarget(name = "t1", hcCreatedMs = 9999L)
        val open = listOf(OpenSessionRecord(id = "tab-1", serverId = "srv-1", title = "Ops", target = full))

        assertEquals(HomeRouteAction.FocusOpenSession("tab-1"), SessionRouting.pick("srv-1", full, open))
        assertEquals(HomeRouteAction.FocusOpenSession("tab-1"), SessionRouting.pick("srv-1", partial, open))
        assertEquals(
            HomeRouteAction.AttachTarget("srv-1", differentIncarnation),
            SessionRouting.pick("srv-1", differentIncarnation, open),
        )
        assertEquals(
            HomeRouteAction.AttachTarget("srv-2", full),
            SessionRouting.pick("srv-2", full, open),
        )
    }

    @Test
    fun `home routing dispatches open tab pin history target server and new session actions`() {
        val tOpen = hcTarget(name = "t1", hcName = "Runner")
        val tClosed = hcTarget(name = "t2", hcName = "Helper", hcTitle = "Prompt MUST NOT override")
        val open = listOf(OpenSessionRecord(id = "tab-open", serverId = "srv-1", title = "Runner", target = tOpen))
        val discovered = listOf(
            DiscoveredTarget(id = "row-1", serverId = "srv-1", target = tOpen),
            DiscoveredTarget(id = "row-2", serverId = "srv-1", target = tClosed),
        )
        val servers = setOf("srv-1")

        assertEquals(
            HomeRouteAction.FocusOpenSession("tab-open"),
            HomeRouting.route(HomeSelection.OpenTab("tab-open"), open, discovered, servers),
        )
        assertEquals(
            HomeRouteAction.FocusOpenSession("tab-open"),
            HomeRouting.route(HomeSelection.TargetRow("row-1", "srv-1"), open, discovered, servers),
        )
        assertEquals(
            HomeRouteAction.AttachTarget("srv-1", tClosed),
            HomeRouting.route(HomeSelection.TargetRow("row-2", "srv-1"), open, discovered, servers),
        )

        val pinOpen = HomePinRecord(serverId = "srv-1", targetIdentity = tOpen.canonicalIdentity, shortTitle = "Runner")
        assertEquals(
            HomeRouteAction.FocusOpenSession("tab-open"),
            HomeRouting.route(HomeSelection.PinRow(pinOpen), open, discovered, servers),
        )

        val pinClosed = HomePinRecord(serverId = "srv-1", targetIdentity = tClosed.canonicalIdentity, shortTitle = "Helper")
        val pinAction = HomeRouting.route(HomeSelection.PinRow(pinClosed), open, discovered, servers)
        assertTrue(pinAction is HomeRouteAction.AttachTarget)
        assertEquals("Helper", SessionDisplayTitle.resolve(target = (pinAction as HomeRouteAction.AttachTarget).target).primary)

        val historyAction = HomeRouting.route(HomeSelection.HistoryRow("srv-1", tClosed), open, discovered, servers)
        assertTrue(historyAction is HomeRouteAction.AttachTarget)
        assertEquals(
            "Helper",
            SessionDisplayTitle.resolve(target = (historyAction as HomeRouteAction.AttachTarget).target).primary,
        )

        assertEquals(
            HomeRouteAction.OpenServer("srv-1"),
            HomeRouting.route(HomeSelection.NewSession("srv-1"), open, discovered, servers),
        )
        assertEquals(
            HomeRouteAction.OpenServer("srv-1"),
            HomeRouting.route(HomeSelection.ServerRow("srv-1"), open, discovered, servers),
        )
        assertEquals(
            HomeRouteAction.None,
            HomeRouting.route(HomeSelection.NewSession("unknown"), open, discovered, servers),
        )
        assertEquals(
            HomeRouteAction.FocusOpenSession("tab-open"),
            HomeRouting.route("tab:tab-open", null, open, discovered, servers),
        )
        assertEquals(
            HomeRouteAction.OpenServer("srv-1"),
            HomeRouting.route("new-session:srv-1", null, open, discovered, servers),
        )
        assertNull(SessionRouting.findMatchingOpenSession("srv-1", tClosed, open))
    }
}
