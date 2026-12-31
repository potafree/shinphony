package net.potafree.shinphony.core.inventory

import net.potafree.shinphony.core.models.server.ServerPlatform
import net.potafree.shinphony.core.models.server.ServerProfile
import net.potafree.shinphony.core.models.session.HomePinRecord
import net.potafree.shinphony.core.models.session.OpenSessionRecord
import net.potafree.shinphony.core.models.session.SessionTarget
import net.potafree.shinphony.core.models.session.SessionTitleSanitizer
import net.potafree.shinphony.core.sessions.RemoteDiscoveryResult

data class HomeSessionCard(
    val id: String,
    val serverId: String,
    val serverName: String,
    val title: String,
    val rawTitle: String = title,
    val target: SessionTarget? = null,
    val openSessionId: String? = null,
    val agent: String? = null,
    val activity: String? = null,
    val message: String? = null,
    val directory: String? = null,
    val updatedAtMs: Long? = null,
    val isOpen: Boolean = false,
    val isPinned: Boolean = false,
    val isConnected: Boolean = false,
    val isConnecting: Boolean = false,
    val isFinished: Boolean = false,
    val isPushOnly: Boolean = false,
    val snapshotCapturedAtMs: Long? = null,
    val helperCount: Int = 0,
    val workingHelperCount: Int = 0,
    val displayQualifier: String? = null,
    val mux: String? = null,
    val sessionName: String? = null,
    val windowName: String? = null,
)

data class HomeComputerSummary(
    val server: ServerProfile,
    val platform: ServerPlatform? = null,
    val connected: Boolean = false,
    val isConnecting: Boolean = false,
    val openTabCount: Int = 0,
    val liveSessionCount: Int = 0,
    val needsYouCount: Int = 0,
    val error: String? = null,
)

data class HomeInventorySnapshot(
    val needsYou: List<HomeSessionCard> = emptyList(),
    val working: List<HomeSessionCard> = emptyList(),
    val continueWorking: List<HomeSessionCard> = emptyList(),
    val pinned: List<HomeSessionCard> = emptyList(),
    val computers: List<HomeComputerSummary> = emptyList(),
    val machines: List<TreeMachine> = emptyList(),
)

object HomeInventoryBuilder {
    private val NEEDS_YOU_ACTIVITIES = setOf("blocked", "question", "approval")

    fun build(
        servers: List<ServerProfile>,
        discoveries: Map<String, RemoteDiscoveryResult> = emptyMap(),
        openSessions: List<OpenSessionRecord> = emptyList(),
        customTitles: Map<String, Map<String, String>> = emptyMap(),
        pins: List<HomePinRecord> = emptyList(),
        connectedServerIds: Set<String> = emptySet(),
        connectingServerIds: Set<String> = emptySet(),
        snapshotTimestampsMs: Map<String, Long> = emptyMap(),
        serverErrors: Map<String, String> = emptyMap(),
    ): HomeInventorySnapshot {
        val inputs = servers.map { server ->
            val discovery = discoveries[server.id]
            MachineTreeInput(
                server = server,
                connected = server.id in connectedServerIds,
                isConnecting = server.id in connectingServerIds,
                openSessions = openSessions.filter { it.serverId == server.id && it.showOnHome },
                discovered = discovery?.sessions.orEmpty(),
                tmuxWindows = discovery?.tmuxWindows.orEmpty(),
                pins = pins.filter { it.serverId == server.id },
                snapshotTimestampsMs = snapshotTimestampsMs,
                error = serverErrors[server.id],
            )
        }
        val tree = ConversationTree.build(inputs, customTitles = customTitles)

        val needsYou = mutableListOf<HomeSessionCard>()
        val working = mutableListOf<HomeSessionCard>()
        val pinnedCards = mutableListOf<Pair<Int, HomeSessionCard>>()
        val continueWorking = mutableListOf<HomeSessionCard>()
        val computers = mutableListOf<HomeComputerSummary>()

        for (machine in tree.machines) {
            val serverId = machine.serverId
            val serverName = machine.serverName
            val discovery = discoveries[serverId]
            val serverConversations = machine.conversations
            var needsYouOnServer = 0

            for (conv in serverConversations) {
                val card = conv.toCard(
                    serverName = serverName,
                    isConnected = machine.connected,
                )
                if (conv.activity in NEEDS_YOU_ACTIVITIES) {
                    needsYou += card
                    needsYouOnServer++
                }
                for (helper in conv.helpers) {
                    if (helper.activity in NEEDS_YOU_ACTIVITIES) {
                        needsYou += helper.toCard(
                            serverName = serverName,
                            isConnected = machine.connected,
                        )
                        needsYouOnServer++
                    }
                }
                if (conv.activity == "working") {
                    working += card
                }
                if (conv.isPinned) {
                    val pinRank = findPinRank(serverId, conv.target, pins)
                    pinnedCards += pinRank to card
                }
                if (conv.isOpen || conv.snapshotCapturedAtMs != null || !conv.isFinished) {
                    continueWorking += card
                }
            }

            computers += HomeComputerSummary(
                server = machine.server,
                platform = discovery?.platform,
                connected = machine.connected,
                isConnecting = machine.isConnecting,
                openTabCount = openSessions.count { it.serverId == serverId && it.showOnHome },
                liveSessionCount = serverConversations.count { !it.isFinished },
                needsYouCount = needsYouOnServer,
                error = machine.error,
            )
        }

        val sortedNeedsYou = needsYou.sortedWith(
            compareByDescending<HomeSessionCard> { it.updatedAtMs ?: 0L }
                .thenBy { it.title.lowercase() },
        )
        val sortedWorking = working.sortedWith(
            compareByDescending<HomeSessionCard> { it.updatedAtMs ?: 0L }
                .thenBy { it.title.lowercase() },
        )
        val sortedPinned = pinnedCards
            .sortedWith(
                compareBy<Pair<Int, HomeSessionCard>> { it.first }
                    .thenByDescending { it.second.updatedAtMs ?: 0L }
                    .thenBy { it.second.title.lowercase() },
            )
            .map { it.second }
        val sortedContinue = continueWorking
            .distinctBy { "${it.serverId}/${it.id}" }
            .sortedWith(
                compareByDescending<HomeSessionCard> { it.isOpen }
                    .thenByDescending { it.snapshotCapturedAtMs != null }
                    .thenByDescending { it.updatedAtMs ?: 0L }
                    .thenBy { it.title.lowercase() },
            )

        return HomeInventorySnapshot(
            needsYou = sortedNeedsYou,
            working = sortedWorking,
            continueWorking = sortedContinue,
            pinned = sortedPinned,
            computers = computers,
            machines = tree.machines,
        )
    }

    private fun findPinRank(
        serverId: String,
        target: SessionTarget?,
        pins: List<HomePinRecord>,
    ): Int {
        if (target == null) return Int.MAX_VALUE
        val match = pins.firstOrNull { pin ->
            pin.serverId == serverId && (
                pin.targetIdentity == target.canonicalIdentity ||
                    SessionTitleSanitizer.matchesPartialKey(pin.targetIdentity, target)
                )
        }
        return match?.rank ?: Int.MAX_VALUE
    }

    private fun TreeConversation.toCard(
        serverName: String,
        isConnected: Boolean,
    ): HomeSessionCard = HomeSessionCard(
        id = id,
        serverId = serverId,
        serverName = serverName,
        title = title,
        rawTitle = rawTitle,
        target = target,
        openSessionId = openSessionId,
        agent = agent,
        activity = activity,
        message = message,
        directory = target?.directory,
        updatedAtMs = updatedAtMs,
        isOpen = isOpen,
        isPinned = isPinned,
        isConnected = isConnected,
        isConnecting = isConnecting,
        isFinished = isFinished,
        isPushOnly = false,
        snapshotCapturedAtMs = snapshotCapturedAtMs,
        helperCount = helpers.size,
        workingHelperCount = workingHelpers,
        displayQualifier = displayQualifier,
        mux = mux,
        sessionName = sessionName,
        windowName = windowName,
    )
}
