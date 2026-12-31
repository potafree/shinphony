package net.potafree.shinphony.core.inventory

import net.potafree.shinphony.core.models.server.ServerProfile
import net.potafree.shinphony.core.models.session.HomePinRecord
import net.potafree.shinphony.core.models.session.OpenSessionRecord
import net.potafree.shinphony.core.models.session.SessionProvider
import net.potafree.shinphony.core.models.session.SessionTarget
import net.potafree.shinphony.core.models.session.SessionTitleSanitizer
import net.potafree.shinphony.core.sessions.DiscoveredSession
import net.potafree.shinphony.core.sessions.TmuxWindowInfo

enum class TreeGroupKind {
    PINNED,
    HC_SPACE,
    TMUX_SESSION,
    OTHER,
    SHELLS,
}

data class TreePane(
    val id: String,
    val title: String,
    val command: String? = null,
    val directory: String? = null,
    val active: Boolean = false,
)

data class TreeConversation(
    val id: String,
    val serverId: String,
    val title: String,
    val rawTitle: String = title,
    val displayQualifier: String? = null,
    val target: SessionTarget? = null,
    val agent: String? = null,
    val activity: String? = null,
    val message: String? = null,
    val updatedAtMs: Long? = null,
    val isOpen: Boolean = false,
    val openSessionId: String? = null,
    val isPinned: Boolean = false,
    val isFinished: Boolean = false,
    val isUnread: Boolean = false,
    val panes: List<TreePane> = emptyList(),
    val helpers: List<TreeConversation> = emptyList(),
    val isHelper: Boolean = false,
    val isCurrent: Boolean = false,
    val isConnecting: Boolean = false,
    val snapshotCapturedAtMs: Long? = null,
    val mux: String? = null,
    val sessionName: String? = null,
    val windowName: String? = null,
) {
    val hasHelpers: Boolean get() = helpers.isNotEmpty()
    val workingHelpers: Int get() = helpers.count { it.activity == "working" }
}

data class TreeGroup(
    val id: String,
    val label: String,
    val kind: TreeGroupKind,
    val conversations: List<TreeConversation>,
    val pinned: Boolean = false,
    val subtitle: String? = null,
)

data class TreeMachine(
    val server: ServerProfile,
    val connected: Boolean,
    val isConnecting: Boolean = false,
    val groups: List<TreeGroup>,
    val history: List<TreeConversation> = emptyList(),
    val error: String? = null,
) {
    val serverId: String get() = server.id
    val serverName: String get() = server.name
    val isEmpty: Boolean get() = groups.all { it.conversations.isEmpty() } && history.isEmpty()

    val conversations: List<TreeConversation>
        get() {
            val seen = HashSet<String>()
            val out = mutableListOf<TreeConversation>()
            for (group in groups) {
                for (conv in group.conversations) {
                    if (seen.add(conv.id)) out += conv
                }
            }
            return out
        }
}

data class TreeConversationLocation(
    val machine: TreeMachine,
    val group: TreeGroup,
    val conversation: TreeConversation,
    val parent: TreeConversation? = null,
)

data class MachineTreeInput(
    val server: ServerProfile,
    val connected: Boolean,
    val isConnecting: Boolean = false,
    val openSessions: List<OpenSessionRecord> = emptyList(),
    val discovered: List<DiscoveredSession> = emptyList(),
    val tmuxWindows: List<TmuxWindowInfo> = emptyList(),
    val pins: List<HomePinRecord> = emptyList(),
    val snapshotTimestampsMs: Map<String, Long> = emptyMap(),
    val error: String? = null,
)

/**
 * Pure-JVM conversation tree builder matching iOS `ConversationTree.swift` invariants:
 * - Preserves `rawTitle = windowTitle` on live `.tmux` window rows while showing custom titles (iOS PR #1064 R3).
 * - Strictly applies Name-First title resolution: never leaks Codex/AGY/Claude `hcTitle` into primary titles.
 * - Nests `.hc` child helpers under their live parent conversation (cycle-safe, max 3 hops).
 */
data class ConversationTree(
    val machines: List<TreeMachine> = emptyList(),
) {
    val isEmpty: Boolean get() = machines.all { it.isEmpty }

    fun location(conversationId: String, serverId: String? = null): TreeConversationLocation? {
        val candidates = if (serverId != null) {
            machines.filter { it.serverId == serverId }
        } else {
            machines
        }
        var byTarget: TreeConversationLocation? = null
        for (machine in candidates) {
            for (group in machine.groups) {
                for (conversation in group.conversations) {
                    if (conversation.id == conversationId || conversation.openSessionId == conversationId) {
                        return TreeConversationLocation(machine, group, conversation)
                    }
                    for (helper in conversation.helpers) {
                        if (helper.id == conversationId || helper.openSessionId == conversationId) {
                            return TreeConversationLocation(machine, group, helper, parent = conversation)
                        }
                    }
                    if (conversation.target?.canonicalIdentity == conversationId &&
                        (byTarget == null || (conversation.isCurrent && !byTarget.conversation.isCurrent))
                    ) {
                        byTarget = TreeConversationLocation(machine, group, conversation)
                    }
                }
            }
        }
        return byTarget
    }

    fun search(query: String): ConversationTree {
        val needle = query.trim().lowercase()
        if (needle.isEmpty()) return this
        fun matches(c: TreeConversation): Boolean =
            c.title.lowercase().contains(needle) ||
                (c.agent?.lowercase()?.contains(needle) == true) ||
                (c.target?.name?.lowercase()?.contains(needle) == true) ||
                (c.message?.lowercase()?.contains(needle) == true) ||
                (c.target?.hcSpace?.lowercase()?.contains(needle) == true) ||
                (c.target?.directory?.lowercase()?.contains(needle) == true)

        fun matchesDeep(c: TreeConversation): Boolean =
            matches(c) || c.helpers.any { matches(it) }

        val out = mutableListOf<TreeMachine>()
        for (machine in machines) {
            if (machine.serverName.lowercase().contains(needle)) {
                out += machine
                continue
            }
            val matchedGroups = mutableListOf<TreeGroup>()
            for (group in machine.groups) {
                if (group.label.lowercase().contains(needle)) {
                    matchedGroups += group
                } else if (group.conversations.any(::matchesDeep)) {
                    val kept = group.conversations.mapNotNull { conv ->
                        when {
                            matches(conv) -> conv
                            conv.helpers.any(::matches) -> conv.copy(helpers = conv.helpers.filter(::matches))
                            else -> null
                        }
                    }
                    matchedGroups += group.copy(conversations = kept)
                }
            }
            val matchedHistory = machine.history.filter(::matches)
            if (matchedGroups.isNotEmpty() || matchedHistory.isNotEmpty()) {
                out += machine.copy(groups = matchedGroups, history = matchedHistory)
            }
        }
        return ConversationTree(machines = out)
    }

    companion object {
        fun build(
            inputs: List<MachineTreeInput>,
            customTitles: Map<String, Map<String, String>> = emptyMap(),
        ): ConversationTree = ConversationTree(
            machines = inputs.map { input ->
                machine(input, customTitles = customTitles[input.server.id].orEmpty())
            },
        )

        fun machine(
            input: MachineTreeInput,
            customTitles: Map<String, String> = emptyMap(),
        ): TreeMachine = TreeBuilder.buildMachine(input, customTitles)
    }
}

private data class TreeEntry(
    val open: OpenSessionRecord? = null,
    val primary: SessionTarget? = null,
    val discovered: DiscoveredSession? = null,
    val customTitle: String? = null,
    val isLocallyPinned: Boolean = false,
) {
    val effectiveTarget: SessionTarget?
        get() = discovered?.target ?: primary ?: open?.target

    val id: String
        get() = effectiveTarget?.canonicalIdentity ?: "tab:${open?.id.orEmpty()}"

    val isPinned: Boolean
        get() = isLocallyPinned || (discovered?.hcPinned == true)

    val tmuxSessionCustomTitle: String?
        get() = when {
            open?.hasCustomTitle == true -> SessionTitleSanitizer.sanitize(open.title)
            else -> SessionTitleSanitizer.sanitize(customTitle)
        }

    fun resolvePrimaryTitle(serverName: String): String = InventoryNameFirstTitle.resolvePrimary(
        openTitle = open?.title,
        hasCustomTitle = open?.hasCustomTitle == true,
        customTitle = customTitle,
        target = open?.target ?: primary ?: discovered?.target,
        liveTarget = discovered?.target,
        liveHcNameKnown = discovered?.hcNameKnown == true,
        serverName = serverName,
    )

    fun toConversation(
        serverId: String,
        serverName: String,
        snapshotTimestampsMs: Map<String, Long>,
        helpers: List<TreeConversation> = emptyList(),
        isHelper: Boolean = false,
    ): TreeConversation {
        val target = effectiveTarget
        val resolvedTitle = resolvePrimaryTitle(serverName)
        val rawTitle = open?.title?.takeIf { it.isNotBlank() } ?: target?.name ?: resolvedTitle
        val snapshotAt = resolveSnapshotTimestamp(serverId, id, open?.id, target, snapshotTimestampsMs)
        return TreeConversation(
            id = id,
            serverId = serverId,
            title = resolvedTitle,
            rawTitle = rawTitle,
            target = target,
            agent = discovered?.agent,
            activity = discovered?.activity,
            message = discovered?.message,
            updatedAtMs = discovered?.observedAtMs,
            isOpen = open != null,
            openSessionId = open?.id,
            isPinned = isPinned,
            isFinished = discovered?.isFinished == true,
            isUnread = discovered?.isUnread == true,
            helpers = helpers,
            isHelper = isHelper,
            snapshotCapturedAtMs = snapshotAt,
            mux = target?.provider?.rawValue,
            sessionName = target?.name,
        )
    }
}

private object TreeBuilder {
    fun buildMachine(input: MachineTreeInput, customTitles: Map<String, String>): TreeMachine {
        val serverId = input.server.id
        val serverName = input.server.name

        fun customTitleFor(target: SessionTarget?): String? =
            target?.let { SessionTitleSanitizer.customTitle(it, customTitles) }

        fun isPinnedLocally(target: SessionTarget?): Boolean {
            if (target == null) return false
            return input.pins.any { pin ->
                pin.serverId == serverId && (
                    pin.targetIdentity == target.canonicalIdentity ||
                        SessionTitleSanitizer.matchesPartialKey(pin.targetIdentity, target)
                    )
            }
        }

        val liveDiscovered = input.discovered.filter { !it.isFinished }
        val finishedDiscovered = input.discovered.filter { it.isFinished }

        val entries = mutableListOf<TreeEntry>()
        val matchedDiscoveredIds = HashSet<String>()

        for (open in input.openSessions) {
            if (open.serverId != serverId) continue
            val live = open.target?.let { openTarget ->
                liveDiscovered.firstOrNull { sameTarget(openTarget, it.target) }
            }
            if (live != null) matchedDiscoveredIds.add(live.target.canonicalIdentity)
            val target = live?.target ?: open.target
            entries += TreeEntry(
                open = open,
                primary = open.target,
                discovered = live,
                customTitle = customTitleFor(target),
                isLocallyPinned = isPinnedLocally(target),
            )
        }

        for (session in liveDiscovered) {
            val cid = session.target.canonicalIdentity
            if (!matchedDiscoveredIds.add(cid)) continue
            entries += TreeEntry(
                primary = session.target,
                discovered = session,
                customTitle = customTitleFor(session.target),
                isLocallyPinned = isPinnedLocally(session.target),
            )
        }

        val seenFinished = HashSet<String>()
        val history = mutableListOf<TreeConversation>()
        for (session in finishedDiscovered) {
            val cid = session.target.canonicalIdentity
            val alreadyOpen = input.openSessions.any {
                it.serverId == serverId && it.target != null && sameTarget(it.target!!, session.target)
            }
            if (alreadyOpen || !seenFinished.add(cid)) continue
            history += TreeEntry(
                primary = session.target,
                discovered = session,
                customTitle = customTitleFor(session.target),
            ).toConversation(serverId, serverName, input.snapshotTimestampsMs)
        }

        val windowsBySession = LinkedHashMap<String, MutableList<TmuxWindowInfo>>()
        for (win in input.tmuxWindows) {
            windowsBySession.getOrPut(win.sessionName) { mutableListOf() }.add(win)
        }

        // Nest `.hc` child helpers under their top-level live parent (cycle-safe, max 3 hops).
        val hcEntries = entries.filter { it.effectiveTarget?.provider == SessionProvider.HC }
        val hcByAddress = LinkedHashMap<String, TreeEntry>()
        for (entry in hcEntries) {
            val addr = entry.effectiveTarget?.name ?: continue
            hcByAddress.putIfAbsent(addr, entry)
        }

        val topLevelHc = mutableListOf<TreeEntry>()
        val helpersByParentAddress = LinkedHashMap<String, MutableList<TreeEntry>>()
        val unresolvedHc = mutableListOf<TreeEntry>()

        for (entry in hcEntries) {
            val address = entry.effectiveTarget?.name
            val parentAddr = entry.discovered?.hcParent
            if (parentAddr == null || parentAddr == address || entry.isPinned) {
                topLevelHc += entry
                continue
            }
            var ancestor: String = parentAddr
            val visited = HashSet<String>().apply { if (address != null) add(address) }
            var ownerAddress: String? = null
            var hops = 0
            while (hops < 3) {
                hops++
                if (!visited.add(ancestor)) break
                val candidate = hcByAddress[ancestor] ?: break
                val nextParent = candidate.discovered?.hcParent
                if (nextParent == null || nextParent == ancestor || candidate.isPinned) {
                    ownerAddress = ancestor
                    break
                }
                ancestor = nextParent
            }
            if (ownerAddress == null) {
                unresolvedHc += entry
            } else {
                helpersByParentAddress.getOrPut(ownerAddress) { mutableListOf() }.add(entry)
            }
        }

        val drafts = LinkedHashMap<String, GroupDraft>()
        fun group(key: String, create: () -> GroupDraft): GroupDraft =
            drafts.getOrPut(key, create)

        val orderedEntries = topLevelHc + unresolvedHc + entries.filter { it.effectiveTarget?.provider != SessionProvider.HC }
        for (entry in orderedEntries) {
            val target = entry.effectiveTarget
            val helpers = target?.name?.let { addr ->
                helpersByParentAddress[addr]?.map { helperEntry ->
                    helperEntry.toConversation(
                        serverId = serverId,
                        serverName = serverName,
                        snapshotTimestampsMs = input.snapshotTimestampsMs,
                        isHelper = true,
                    )
                }?.let(::sortConversations)
            }.orEmpty()

            if (target?.provider == SessionProvider.HC) {
                val conv = entry.toConversation(serverId, serverName, input.snapshotTimestampsMs, helpers = helpers)
                if (entry.isPinned) {
                    group("pinned") {
                        GroupDraft("pinned", "Pinned", TreeGroupKind.PINNED, pinned = true, subtitle = "herdr")
                    }.conversations += conv
                } else {
                    val spaceKey = target.hcSpace ?: "herdr"
                    group("hc:$spaceKey") {
                        GroupDraft("hc:$spaceKey", spaceKey, TreeGroupKind.HC_SPACE, pinned = false, subtitle = "herdr")
                    }.conversations += conv
                }
                continue
            }

            if (target?.provider == SessionProvider.TMUX) {
                val sessionName = target.name
                val groupLabel = entry.tmuxSessionCustomTitle ?: sessionName
                val tmuxGroup = group("tmux:$sessionName") {
                    GroupDraft("tmux:$sessionName", groupLabel, TreeGroupKind.TMUX_SESSION, pinned = false, subtitle = "tmux")
                }
                val sessionWindows = windowsBySession[sessionName].orEmpty()
                if (sessionWindows.isEmpty()) {
                    tmuxGroup.conversations += entry.toConversation(serverId, serverName, input.snapshotTimestampsMs)
                } else {
                    for (window in sessionWindows) {
                        tmuxGroup.conversations += buildTmuxWindowConversation(
                            serverId = serverId,
                            window = window,
                            session = target,
                            entry = entry,
                            windowCount = sessionWindows.size,
                            snapshotTimestampsMs = input.snapshotTimestampsMs,
                        )
                    }
                }
                continue
            }

            if (target?.provider == SessionProvider.REX) {
                val conv = entry.toConversation(serverId, serverName, input.snapshotTimestampsMs)
                val rexSession = entry.discovered?.rexSessionId ?: target.name
                val label = entry.discovered?.rexSessionLabel ?: "Rex $rexSession"
                group("rex:$rexSession") {
                    GroupDraft("rex:$rexSession", label, TreeGroupKind.OTHER, pinned = false, subtitle = "Rex")
                }.conversations += conv
                continue
            }

            if (target != null) {
                val conv = entry.toConversation(serverId, serverName, input.snapshotTimestampsMs)
                val key = "${target.provider.rawValue}:${target.name}"
                group(key) {
                    GroupDraft(key, target.name, TreeGroupKind.OTHER, pinned = false, subtitle = target.provider.rawValue)
                }.conversations += conv
                continue
            }

            val conv = entry.toConversation(serverId, serverName, input.snapshotTimestampsMs)
            group("shells") {
                GroupDraft("shells", "Shells", TreeGroupKind.SHELLS, pinned = false)
            }.conversations += conv
        }

        val sortedGroups = drafts.values.sortedWith(
            compareByDescending<GroupDraft> { it.pinned }
                .thenBy { it.kind == TreeGroupKind.SHELLS }
                .thenByDescending { it.conversations.mapNotNull { c -> c.updatedAtMs }.maxOrNull() ?: 0L }
                .thenBy { it.label.lowercase() },
        )

        // Disambiguate colliding sibling titles across the machine.
        val allConversations = sortedGroups.flatMap { it.conversations }
        val flatAll = allConversations + allConversations.flatMap { it.helpers }
        val qualifiers = disambiguateSiblings(flatAll)

        fun decorate(conv: TreeConversation): TreeConversation = conv.copy(
            displayQualifier = qualifiers[conv.id],
            helpers = conv.helpers.map(::decorate),
        )

        return TreeMachine(
            server = input.server,
            connected = input.connected,
            isConnecting = input.isConnecting,
            groups = sortedGroups.map { g ->
                TreeGroup(
                    id = g.id,
                    label = g.label,
                    kind = g.kind,
                    conversations = sortConversations(g.conversations).map(::decorate),
                    pinned = g.pinned,
                    subtitle = g.subtitle,
                )
            },
            history = sortConversations(history),
            error = input.error,
        )
    }

    /**
     * Exact iOS PR #1064 R3 fix:
     * Preserves `rawTitle = windowTitle` on live `.tmux` window rows while displaying custom title on the row & group.
     */
    private fun buildTmuxWindowConversation(
        serverId: String,
        window: TmuxWindowInfo,
        session: SessionTarget,
        entry: TreeEntry,
        windowCount: Int,
        snapshotTimestampsMs: Map<String, Long>,
    ): TreeConversation {
        val trimmed = window.name.trim()
        val windowTitle = if (trimmed.isEmpty()) "Window ${window.index}" else trimmed
        val custom = entry.tmuxSessionCustomTitle
        val title = when {
            custom == null -> windowTitle
            windowCount == 1 -> custom
            else -> "$custom · $windowTitle"
        }
        val panes = if (window.panes.size > 1) {
            window.panes.map { pane ->
                TreePane(
                    id = "${window.index}.${pane.index}",
                    title = pane.command ?: "Pane ${pane.index}",
                    command = pane.command,
                    directory = pane.directory,
                    active = pane.active,
                )
            }
        } else {
            emptyList()
        }
        val rowId = "${session.canonicalIdentity}:w${window.index}"
        val snapshotAt = resolveSnapshotTimestamp(serverId, rowId, entry.open?.id, session, snapshotTimestampsMs)
        return TreeConversation(
            id = rowId,
            serverId = serverId,
            title = title,
            rawTitle = windowTitle,
            target = session,
            updatedAtMs = entry.discovered?.observedAtMs,
            isOpen = entry.open != null,
            openSessionId = entry.open?.id,
            isPinned = entry.isPinned,
            panes = panes,
            isCurrent = window.active,
            snapshotCapturedAtMs = snapshotAt,
            mux = SessionProvider.TMUX.rawValue,
            sessionName = session.name,
            windowName = windowTitle,
        )
    }

    private fun sortConversations(items: List<TreeConversation>): List<TreeConversation> =
        items.sortedWith(
            compareByDescending<TreeConversation> { it.updatedAtMs ?: 0L }
                .thenBy { it.rawTitle.lowercase() },
        )

    private fun disambiguateSiblings(items: List<TreeConversation>): Map<String, String> {
        val unique = LinkedHashMap<String, TreeConversation>()
        for (item in items) unique.putIfAbsent(item.id, item)
        val out = LinkedHashMap<String, String>()
        val byTitle = unique.values.groupBy { it.title }
        for (group in byTitle.values) {
            for (item in group) {
                val sameAgent = group.filter { it.agent == item.agent }
                if (sameAgent.size <= 1) continue
                val addr = item.target?.name.orEmpty()
                val sameAddr = sameAgent.filter { (it.target?.name ?: "") == addr }.sortedBy { it.id }
                val qualifier = if (sameAddr.size > 1) {
                    val ordinal = sameAddr.indexOfFirst { it.id == item.id } + 1
                    listOf(addr, "#$ordinal").filter { it.isNotEmpty() }.joinToString(" ")
                } else {
                    addr
                }
                if (qualifier.isNotEmpty()) out[item.id] = qualifier
            }
        }
        return out
    }

    private class GroupDraft(
        val id: String,
        val label: String,
        val kind: TreeGroupKind,
        val pinned: Boolean,
        val subtitle: String? = null,
    ) {
        val conversations = mutableListOf<TreeConversation>()
    }
}

internal object InventoryNameFirstTitle {
    fun resolvePrimary(
        openTitle: String?,
        hasCustomTitle: Boolean,
        customTitle: String?,
        target: SessionTarget?,
        liveTarget: SessionTarget?,
        liveHcNameKnown: Boolean,
        serverName: String,
    ): String {
        if (hasCustomTitle) {
            SessionTitleSanitizer.sanitize(openTitle)?.let { return it }
        }
        SessionTitleSanitizer.sanitize(customTitle)?.let { return it }

        if (target == null || target.provider != SessionProvider.HC) {
            return bounded(target?.name)
                ?: folder(target?.directory)
                ?: bounded(openTitle)
                ?: bounded(serverName)
                ?: ""
        }

        val live = liveTarget?.takeIf { sameVerifiedHcBinding(target, it) }
        val facts = live ?: target
        val explicitName = when {
            live != null && liveHcNameKnown -> bounded(live.hcName)
            hasVerifiedHcIdentity(target) -> bounded(target.hcName)
            else -> bounded(facts.hcName)
        }
        // STRICT INVARIANT: Name-First order (hcName -> hcSpace -> folder(directory) -> address).
        // NEVER use `hcTitle` (Codex / AGY / Claude auto-generated prompt titles).
        return explicitName
            ?: bounded(facts.hcSpace)
            ?: folder(facts.directory)
            ?: target.name
    }

    private fun hasVerifiedHcIdentity(target: SessionTarget): Boolean =
        target.provider == SessionProvider.HC &&
            target.hcSession.isNotBlank() &&
            !target.hcSocket.isNullOrBlank() &&
            !target.hcCoreId.isNullOrBlank() &&
            target.name.isNotBlank() &&
            target.hcCreatedMs != null

    private fun sameVerifiedHcBinding(a: SessionTarget, b: SessionTarget): Boolean =
        hasVerifiedHcIdentity(a) && hasVerifiedHcIdentity(b) && a.canonicalIdentity == b.canonicalIdentity

    private fun bounded(raw: String?, max: Int = 512): String? {
        if (raw == null || raw.length > max) return null
        val trimmed = raw.trim()
        if (trimmed.isEmpty()) return null
        for (ch in trimmed) {
            if (ch.code < 32 || ch.code == 127) return null
        }
        return trimmed
    }

    private fun folder(directory: String?): String? {
        if (directory == null) return null
        return directory.split('/', '\\').lastOrNull { it.isNotEmpty() }?.let(::bounded)
    }
}

internal fun sameTarget(a: SessionTarget, b: SessionTarget): Boolean {
    if (a.provider != b.provider) return false
    val idA = a.canonicalIdentity
    val idB = b.canonicalIdentity
    if (idA == idB) return true
    return when (a.provider) {
        SessionProvider.HC, SessionProvider.TMUX ->
            SessionTitleSanitizer.matchesPartialKey(idA, b) ||
                SessionTitleSanitizer.matchesPartialKey(idB, a)
        SessionProvider.REX, SessionProvider.SSH -> false
    }
}

private fun resolveSnapshotTimestamp(
    serverId: String,
    conversationId: String,
    openSessionId: String?,
    target: SessionTarget?,
    snapshotTimestampsMs: Map<String, Long>,
): Long? {
    if (snapshotTimestampsMs.isEmpty()) return null
    if (openSessionId != null) {
        snapshotTimestampsMs[openSessionId]?.let { return it }
    }
    snapshotTimestampsMs[conversationId]?.let { return it }
    if (target != null) {
        snapshotTimestampsMs["$serverId/${target.canonicalIdentity}"]?.let { return it }
        snapshotTimestampsMs[target.canonicalIdentity]?.let { return it }
    }
    return null
}
