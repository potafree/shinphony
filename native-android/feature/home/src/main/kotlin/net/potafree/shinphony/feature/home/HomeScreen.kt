package net.potafree.shinphony.feature.home

import androidx.compose.foundation.BorderStroke
import androidx.compose.foundation.ExperimentalFoundationApi
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.clickable
import androidx.compose.foundation.combinedClickable
import androidx.compose.foundation.gestures.detectHorizontalDragGestures
import androidx.compose.foundation.interaction.MutableInteractionSource
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.BoxWithConstraints
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.IntrinsicSize
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.WindowInsets
import androidx.compose.foundation.layout.defaultMinSize
import androidx.compose.foundation.layout.fillMaxHeight
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.navigationBars
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.statusBars
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.layout.widthIn
import androidx.compose.foundation.layout.windowInsetsPadding
import androidx.compose.foundation.lazy.LazyRow
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.verticalScroll
import androidx.compose.material3.DropdownMenu
import androidx.compose.material3.DropdownMenuItem
import androidx.compose.material3.HorizontalDivider
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableFloatStateOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.draw.rotate
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.hapticfeedback.HapticFeedbackType
import androidx.compose.ui.input.pointer.pointerInput
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.platform.LocalHapticFeedback
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.CustomAccessibilityAction
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.customActions
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.dp
import androidx.lifecycle.compose.collectAsStateWithLifecycle
import net.potafree.shinphony.core.inventory.HomeComputerSummary
import net.potafree.shinphony.core.inventory.HomeSessionCard
import net.potafree.shinphony.core.inventory.TreeConversation
import net.potafree.shinphony.core.inventory.TreeMachine
import net.potafree.shinphony.core.routing.SwitcherInteractionMode
import net.potafree.shinphony.design.ShinPalette
import net.potafree.shinphony.design.ShinRadius
import net.potafree.shinphony.design.ShinSpacing
import net.potafree.shinphony.design.compose.NoRippleIndication
import net.potafree.shinphony.design.compose.ShinEmptyState
import net.potafree.shinphony.design.compose.ShinGroupedRow
import net.potafree.shinphony.design.compose.ShinGroupedSection
import net.potafree.shinphony.design.compose.ShinHairline
import net.potafree.shinphony.design.compose.ShinIcon
import net.potafree.shinphony.design.compose.ShinIconButton
import net.potafree.shinphony.design.compose.ShinIcons
import net.potafree.shinphony.design.compose.ShinPrimaryButton
import net.potafree.shinphony.design.compose.ShinSecondaryButton
import net.potafree.shinphony.design.compose.ShinStatusDot
import net.potafree.shinphony.design.compose.ShinStatusTone
import net.potafree.shinphony.design.compose.ShinBookPane
import net.potafree.shinphony.design.compose.ShinReadableWidth
import net.potafree.shinphony.design.compose.ShinWindowWidthClass
import net.potafree.shinphony.design.compose.shinDashboardColumns
import net.potafree.shinphony.design.compose.shinWindowWidthClass
import net.potafree.shinphony.design.compose.shinPointerHover
import net.potafree.shinphony.design.compose.shinSecondaryClick
import net.potafree.shinphony.design.compose.ShinTheme
import net.potafree.shinphony.l10n.ShinStrings

private const val PHONE_CONTINUE_WORKING_CAP = 4

/**
 * Adaptive Home Screen (`DESIGN.md` D3 + D4, aligned 1:1 with iOS HomeUI IA & Interactions):
 * - `< 600.dp`: Single combined `[Settings | +]` pill, large bold `Home` title, `Needs You`
 *   horizontal carousel (zero inline buttons), `Continue Working` 2-column visual card grid
 *   (capped 2x2 + `Show all >` footer, zero inline buttons), compact grouped `Pinned` & `Working`
 *   rows, and compact inset-grouped `Computers` rows (zero inline pills; trailing `+` & chevron;
 *   long-press Context Menu + leading-swipe Host Monitor).
 * - `>= 600.dp`: Wide 2-Pane Tablet/Unfolded layout (left sidebar with Pinned & Computers + right
 *   D4 snapshot dashboard).
 */
@Composable
fun HomeScreen(
    controller: HomeController,
    darkChrome: Boolean,
    modifier: Modifier = Modifier,
    onOpenRemoteScreen: ((String) -> Unit)? = null,
    onOpenFiles: ((String) -> Unit)? = null,
    onOpenGit: ((String) -> Unit)? = null,
    onOpenHostMonitor: ((String) -> Unit)? = null,
    onOpenSettings: (() -> Unit)? = null,
    bookHingeLeftDp: Dp = 0.dp,
    bookHingeWidthDp: Dp = 0.dp,
    onDeleteComputer: ((String) -> Unit)? = null,
) {
    val state by controller.state.collectAsStateWithLifecycle()

    ShinTheme(dark = darkChrome) {
        val palette = ShinTheme.palette
        BoxWithConstraints(
            modifier = modifier
                .fillMaxSize()
                .background(Color(palette.groupedBackground))
                .testTag("home-screen"),
        ) {
            val isCompletelyEmpty = state.snapshot.computers.isEmpty() &&
                state.snapshot.continueWorking.isEmpty() &&
                state.openSessions.isEmpty()
            val widthClass = shinWindowWidthClass(maxWidth)
            val hasBookHinge = bookHingeLeftDp > 0.dp && bookHingeWidthDp > 0.dp &&
                bookHingeLeftDp + bookHingeWidthDp < maxWidth
            val isWide = hasBookHinge || widthClass != ShinWindowWidthClass.COMPACT
            if (isCompletelyEmpty) {
                ShinBookPane(bookHingeLeftDp = bookHingeLeftDp, bookHingeWidthDp = bookHingeWidthDp) {
                    HomeEmptyWelcomeHero(
                        onPairComputer = { controller.requestAddComputer() },
                        onConnectSshManually = { controller.requestConnectSshManually() },
                        onOpenSettings = onOpenSettings,
                    )
                }
            } else if (isWide) {
                HomeWideTwoPaneLayout(
                    state = state,
                    controller = controller,
                    expanded = widthClass == ShinWindowWidthClass.EXPANDED,
                    onOpenRemoteScreen = onOpenRemoteScreen,
                    onOpenFiles = onOpenFiles,
                    onOpenGit = onOpenGit,
                    onOpenHostMonitor = onOpenHostMonitor,
                    onOpenSettings = onOpenSettings,
                    bookHingeLeftDp = if (hasBookHinge) bookHingeLeftDp else 0.dp,
                    bookHingeWidthDp = if (hasBookHinge) bookHingeWidthDp else 0.dp,
                    onDeleteComputer = onDeleteComputer,
                )
            } else {
                HomeCompactLayout(
                    state = state,
                    controller = controller,
                    onOpenRemoteScreen = onOpenRemoteScreen,
                    onOpenFiles = onOpenFiles,
                    onOpenGit = onOpenGit,
                    onOpenHostMonitor = onOpenHostMonitor,
                    onOpenSettings = onOpenSettings,
                    onDeleteComputer = onDeleteComputer,
                )
            }

            if (state.quickSwitcher.isSheetOpen || state.quickSwitcher.mode == SwitcherInteractionMode.SCRUBBING) {
                QuickSwitcherOverlay(
                    state = state.quickSwitcher,
                    thumbnails = state.thumbnails,
                    nowMs = state.nowMs,
                    onSelectPeer = { peerId -> controller.selectSwitcherPeer(peerId, state.nowMs) },
                    onDismiss = { controller.closeQuickSwitcher() },
                    onRenamePeer = { peer -> controller.beginRenamePeer(peer) },
                    onClosePeer = { peer -> controller.closePeer(peer) },
                    bookHingeLeftDp = bookHingeLeftDp,
                    bookHingeWidthDp = bookHingeWidthDp,
                )
            }

            state.activeRename?.let { rename ->
                SessionRenameOverlay(
                    activeRename = rename,
                    onDraftChange = { controller.updateRenameDraft(it) },
                    onConfirm = { controller.commitRename() },
                    onDismiss = { controller.cancelRename() },
                    bookHingeLeftDp = bookHingeLeftDp,
                    bookHingeWidthDp = bookHingeWidthDp,
                )
            }
        }
    }
}

@Composable
private fun HomeCompactLayout(
    state: HomeUiState,
    controller: HomeController,
    onOpenRemoteScreen: ((String) -> Unit)? = null,
    onOpenFiles: ((String) -> Unit)? = null,
    onOpenGit: ((String) -> Unit)? = null,
    onOpenHostMonitor: ((String) -> Unit)? = null,
    onOpenSettings: (() -> Unit)? = null,
    onDeleteComputer: ((String) -> Unit)? = null,
) {
    val snapshot = state.snapshot
    var continueExpanded by rememberSaveable { mutableStateOf(false) }

    val primaryServerId = state.selectedComputerId
        ?: snapshot.computers.firstOrNull { it.connected }?.server?.id
        ?: snapshot.computers.firstOrNull()?.server?.id

    Column(
        modifier = Modifier
            .fillMaxSize()
            .windowInsetsPadding(WindowInsets.statusBars)
            .windowInsetsPadding(WindowInsets.navigationBars)
            .verticalScroll(rememberScrollState())
            .padding(horizontal = ShinSpacing.lg.dp, vertical = ShinSpacing.sm.dp)
            .testTag("home-compact-layout"),
        verticalArrangement = Arrangement.spacedBy(ShinSpacing.lg.dp),
    ) {
        HomeTopHeader(
            hasServers = snapshot.computers.isNotEmpty(),
            primaryServerId = primaryServerId,
            onOpenSettings = onOpenSettings,
            onAddComputer = { controller.requestAddComputer() },
            onConnectSshManually = { controller.requestConnectSshManually() },
            onNewShell = { serverId -> controller.requestNewShell(serverId) },
            onOpenRemoteScreen = onOpenRemoteScreen,
            onOpenSwitcher = { controller.openQuickSwitcher() },
            onEditComputer = { serverId -> controller.requestEditComputer(serverId) },
            onOpenHostMonitor = onOpenHostMonitor,
        )

        if (snapshot.computers.isEmpty() && snapshot.continueWorking.isEmpty()) {
            HomeEmptyState(
                onAddComputer = { controller.requestAddComputer() },
                onConnectSshManually = { controller.requestConnectSshManually() },
            )
        } else {
            val needsYouIds = snapshot.needsYou.map { "${it.serverId}/${it.id}" }.toSet()
            val allContinueCards = snapshot.continueWorking.filterNot { "${it.serverId}/${it.id}" in needsYouIds }
                .ifEmpty { snapshot.continueWorking }
            val visibleContinueCards = if (continueExpanded) {
                allContinueCards
            } else {
                allContinueCards.take(PHONE_CONTINUE_WORKING_CAP)
            }
            val shownIds = needsYouIds + visibleContinueCards.map { "${it.serverId}/${it.id}" }.toSet()
            val workingOnly = snapshot.working.filterNot { "${it.serverId}/${it.id}" in shownIds }
            val pinnedExtra = snapshot.pinned.filterNot { "${it.serverId}/${it.id}" in shownIds }

            if (snapshot.needsYou.isNotEmpty()) {
                Column(verticalArrangement = Arrangement.spacedBy(ShinSpacing.md.dp)) {
                    HomeSectionTitle(title = stringResource(ShinStrings.HomeNeedsYou.resourceId))
                    LazyRow(
                        modifier = Modifier
                            .fillMaxWidth()
                            .testTag("home-needs-you-carousel"),
                        horizontalArrangement = Arrangement.spacedBy(ShinSpacing.md.dp),
                    ) {
                        items(
                            items = snapshot.needsYou,
                            key = { "${it.serverId}/${it.id}" },
                        ) { card ->
                            val itemModifier = if (snapshot.needsYou.size == 1) {
                                Modifier.fillParentMaxWidth()
                            } else {
                                Modifier.width(280.dp)
                            }
                            HomeNeedsYouCard(
                                card = card,
                                nowMs = state.nowMs,
                                canRename = controller.canRename(card),
                                onOpen = { controller.selectCard(card) },
                                onRename = { controller.beginRename(card) },
                                onTogglePin = { controller.togglePin(card) },
                                onCloseTab = { controller.closeTab(card) },
                                modifier = itemModifier,
                            )
                        }
                    }
                }
            }

            if (visibleContinueCards.isNotEmpty()) {
                Column(verticalArrangement = Arrangement.spacedBy(ShinSpacing.md.dp)) {
                    HomeSectionTitle(title = stringResource(ShinStrings.HomeContinueWorking.resourceId))
                    DashboardCardGrid(
                        cards = visibleContinueCards,
                        state = state,
                        controller = controller,
                        modifier = Modifier.testTag("home-continue-working-grid"),
                    )

                    val canToggleExpand = allContinueCards.size > PHONE_CONTINUE_WORKING_CAP
                    val showFooter = canToggleExpand || state.quickSwitcher.peers.isNotEmpty()
                    if (showFooter) {
                        ContinueWorkingFooterRow(
                            expanded = continueExpanded && canToggleExpand,
                            onClick = {
                                if (canToggleExpand) {
                                    continueExpanded = !continueExpanded
                                } else {
                                    controller.openQuickSwitcher()
                                }
                            },
                        )
                    }
                }
            }

            if (pinnedExtra.isNotEmpty()) {
                Column(verticalArrangement = Arrangement.spacedBy(ShinSpacing.sm.dp)) {
                    HomeSectionTitle(title = stringResource(ShinStrings.HomePinned.resourceId))
                    ShinGroupedSection(showBorder = !ShinTheme.dark) {
                        pinnedExtra.forEachIndexed { idx, card ->
                            HomeSessionListRow(
                                card = card,
                                nowMs = state.nowMs,
                                canRename = controller.canRename(card),
                                showDivider = idx < pinnedExtra.lastIndex,
                                onOpen = { controller.selectCard(card) },
                                onRename = { controller.beginRename(card) },
                                onTogglePin = { controller.togglePin(card) },
                                onCloseTab = { controller.closeTab(card) },
                            )
                        }
                    }
                }
            }

            if (workingOnly.isNotEmpty()) {
                Column(verticalArrangement = Arrangement.spacedBy(ShinSpacing.sm.dp)) {
                    HomeSectionTitle(title = stringResource(ShinStrings.HomeWorking.resourceId))
                    ShinGroupedSection(showBorder = !ShinTheme.dark) {
                        workingOnly.forEachIndexed { idx, card ->
                            HomeSessionListRow(
                                card = card,
                                nowMs = state.nowMs,
                                canRename = controller.canRename(card),
                                showDivider = idx < workingOnly.lastIndex,
                                onOpen = { controller.selectCard(card) },
                                onRename = { controller.beginRename(card) },
                                onTogglePin = { controller.togglePin(card) },
                                onCloseTab = { controller.closeTab(card) },
                            )
                        }
                    }
                }
            }

            if (snapshot.computers.isNotEmpty()) {
                Column(
                    modifier = Modifier.testTag("home-computers-section"),
                    verticalArrangement = Arrangement.spacedBy(ShinSpacing.sm.dp),
                ) {
                    HomeSectionTitle(title = stringResource(ShinStrings.HomeComputers.resourceId))
                    snapshot.computers.forEach { summary ->
                        val machine = snapshot.machines.firstOrNull { it.serverId == summary.server.id }
                        ComputerGroupCard(
                            summary = summary,
                            machine = machine,
                            selected = state.selectedComputerId == summary.server.id,
                            onSelect = { controller.selectComputer(summary.server.id) },
                            onNewShell = { controller.requestNewShell(summary.server.id) },
                            onRefresh = { controller.requestRefreshComputer(summary.server.id) },
                            onEdit = { controller.requestEditComputer(summary.server.id) },
                            onDelete = onDeleteComputer?.let { cb -> { cb(summary.server.id) } },
                            onOpenRemoteScreen = onOpenRemoteScreen?.let { cb -> { cb(summary.server.id) } },
                            onOpenFiles = onOpenFiles?.let { cb -> { cb(summary.server.id) } },
                            onOpenGit = onOpenGit?.let { cb -> { cb(summary.server.id) } },
                            onOpenHostMonitor = onOpenHostMonitor?.let { cb -> { cb(summary.server.id) } },
                            onOpenConversation = { conv -> controller.selectConversation(conv) },
                            defaultExpanded = false,
                        )
                    }
                }
            }
        }
        Spacer(modifier = Modifier.height(ShinSpacing.md.dp))
    }
}

@Composable
private fun HomeWideTwoPaneLayout(
    state: HomeUiState,
    controller: HomeController,
    expanded: Boolean,
    onOpenRemoteScreen: ((String) -> Unit)? = null,
    onOpenFiles: ((String) -> Unit)? = null,
    onOpenGit: ((String) -> Unit)? = null,
    onOpenHostMonitor: ((String) -> Unit)? = null,
    onOpenSettings: (() -> Unit)? = null,
    bookHingeLeftDp: Dp = 0.dp,
    bookHingeWidthDp: Dp = 0.dp,
    onDeleteComputer: ((String) -> Unit)? = null,
) {
    val palette = ShinTheme.palette
    val snapshot = state.snapshot
    val filterServerId = state.selectedComputerId
    val hasBookHinge = bookHingeLeftDp > 0.dp && bookHingeWidthDp > 0.dp
    val sidebarWidth = if (hasBookHinge) bookHingeLeftDp else 300.dp

    val primaryServerId = state.selectedComputerId
        ?: snapshot.computers.firstOrNull { it.connected }?.server?.id
        ?: snapshot.computers.firstOrNull()?.server?.id

    fun List<HomeSessionCard>.filtered(): List<HomeSessionCard> =
        if (filterServerId == null) this else filter { it.serverId == filterServerId }

    val needsYou = snapshot.needsYou.filtered()
    val needsYouIds = needsYou.map { "${it.serverId}/${it.id}" }.toSet()
    val continueWorking = snapshot.continueWorking.filtered()
        .filterNot { "${it.serverId}/${it.id}" in needsYouIds }
        .ifEmpty { snapshot.continueWorking.filtered() }
    val shownIds = needsYouIds + continueWorking.map { "${it.serverId}/${it.id}" }.toSet()
    val working = snapshot.working.filtered().filterNot { "${it.serverId}/${it.id}" in shownIds }

    Row(
        modifier = Modifier
            .fillMaxSize()
            .windowInsetsPadding(WindowInsets.statusBars)
            .windowInsetsPadding(WindowInsets.navigationBars)
            .testTag("home-wide-2pane-layout"),
    ) {
        Column(
            modifier = Modifier
                .width(sidebarWidth)
                .fillMaxHeight()
                .background(Color(palette.sidebar))
                .verticalScroll(rememberScrollState())
                .padding(ShinSpacing.lg.dp)
                .testTag("home-sidebar-pane"),
            verticalArrangement = Arrangement.spacedBy(ShinSpacing.md.dp),
        ) {
            HomeTopHeader(
                hasServers = snapshot.computers.isNotEmpty(),
                primaryServerId = primaryServerId,
                onOpenSettings = onOpenSettings,
                onAddComputer = { controller.requestAddComputer() },
                onConnectSshManually = { controller.requestConnectSshManually() },
                onNewShell = { serverId -> controller.requestNewShell(serverId) },
                onOpenRemoteScreen = onOpenRemoteScreen,
                onOpenSwitcher = { controller.openQuickSwitcher() },
                onEditComputer = { serverId -> controller.requestEditComputer(serverId) },
                onOpenHostMonitor = onOpenHostMonitor,
                compact = true,
            )

            if (snapshot.pinned.isNotEmpty()) {
                ShinGroupedSection(
                    header = stringResource(ShinStrings.HomePinned.resourceId),
                    showBorder = !ShinTheme.dark,
                ) {
                    snapshot.pinned.forEachIndexed { idx, card ->
                        HomeSessionListRow(
                            card = card,
                            nowMs = state.nowMs,
                            canRename = controller.canRename(card),
                            showDivider = idx < snapshot.pinned.lastIndex,
                            onOpen = { controller.selectCard(card) },
                            onRename = { controller.beginRename(card) },
                            onTogglePin = { controller.togglePin(card) },
                            onCloseTab = { controller.closeTab(card) },
                        )
                    }
                }
            }

            Text(
                text = stringResource(ShinStrings.HomeComputers.resourceId),
                color = Color(palette.secondary),
                style = ShinTheme.typography.sectionHeader,
                modifier = Modifier.padding(start = ShinSpacing.xs.dp),
            )
            if (snapshot.computers.isEmpty()) {
                HomeEmptyState(
                    onAddComputer = { controller.requestAddComputer() },
                    onConnectSshManually = { controller.requestConnectSshManually() },
                )
            } else {
                Column(
                    modifier = Modifier.testTag("home-computers-section"),
                    verticalArrangement = Arrangement.spacedBy(ShinSpacing.sm.dp),
                ) {
                    snapshot.computers.forEach { summary ->
                        val machine = snapshot.machines.firstOrNull { it.serverId == summary.server.id }
                        ComputerGroupCard(
                            summary = summary,
                            machine = machine,
                            selected = state.selectedComputerId == summary.server.id,
                            onSelect = { controller.selectComputer(summary.server.id) },
                            onNewShell = { controller.requestNewShell(summary.server.id) },
                            onRefresh = { controller.requestRefreshComputer(summary.server.id) },
                            onEdit = { controller.requestEditComputer(summary.server.id) },
                            onDelete = onDeleteComputer?.let { cb -> { cb(summary.server.id) } },
                            onOpenRemoteScreen = onOpenRemoteScreen?.let { cb -> { cb(summary.server.id) } },
                            onOpenFiles = onOpenFiles?.let { cb -> { cb(summary.server.id) } },
                            onOpenGit = onOpenGit?.let { cb -> { cb(summary.server.id) } },
                            onOpenHostMonitor = onOpenHostMonitor?.let { cb -> { cb(summary.server.id) } },
                            onOpenConversation = { conv -> controller.selectConversation(conv) },
                            defaultExpanded = true,
                        )
                    }
                }
            }
        }

        if (hasBookHinge) {
            Box(
                modifier = Modifier
                    .width(bookHingeWidthDp)
                    .fillMaxHeight()
                    .background(Color(palette.sidebar))
                    .border(0.5.dp, Color(palette.hairline))
                    .testTag("home-book-hinge-gap"),
            )
        } else {
            Box(
                modifier = Modifier
                    .width(0.5.dp)
                    .fillMaxHeight()
                    .background(Color(palette.hairline)),
            )
        }

        Column(
            modifier = Modifier
                .weight(1f)
                .fillMaxHeight()
                .background(Color(palette.groupedBackground))
                .verticalScroll(rememberScrollState())
                .padding(ShinSpacing.lg.dp)
                .testTag("home-dashboard-pane"),
            verticalArrangement = Arrangement.spacedBy(ShinSpacing.lg.dp),
        ) {
            if (needsYou.isEmpty() && continueWorking.isEmpty() && working.isEmpty()) {
                HomeEmptyState(
                    onAddComputer = { controller.requestAddComputer() },
                    onConnectSshManually = { controller.requestConnectSshManually() },
                )
            } else {
                if (needsYou.isNotEmpty()) {
                    Column(verticalArrangement = Arrangement.spacedBy(ShinSpacing.md.dp)) {
                        HomeSectionTitle(title = stringResource(ShinStrings.HomeNeedsYou.resourceId))
                        TwoColumnNeedsYouGrid(cards = needsYou, state = state, controller = controller)
                    }
                }

                if (continueWorking.isNotEmpty()) {
                    Column(verticalArrangement = Arrangement.spacedBy(ShinSpacing.md.dp)) {
                        HomeSectionTitle(title = stringResource(ShinStrings.HomeContinueWorking.resourceId))
                        DashboardCardGrid(
                            cards = continueWorking,
                            adaptive = expanded,
                            state = state,
                            controller = controller,
                            modifier = Modifier.testTag("home-continue-working-grid"),
                        )
                    }
                }

                if (working.isNotEmpty()) {
                    Column(verticalArrangement = Arrangement.spacedBy(ShinSpacing.sm.dp)) {
                        HomeSectionTitle(title = stringResource(ShinStrings.HomeWorking.resourceId))
                        ShinGroupedSection(showBorder = !ShinTheme.dark) {
                            working.forEachIndexed { idx, card ->
                                HomeSessionListRow(
                                    card = card,
                                    nowMs = state.nowMs,
                                    canRename = controller.canRename(card),
                                    showDivider = idx < working.lastIndex,
                                    onOpen = { controller.selectCard(card) },
                                    onRename = { controller.beginRename(card) },
                                    onTogglePin = { controller.togglePin(card) },
                                    onCloseTab = { controller.closeTab(card) },
                                )
                            }
                        }
                    }
                }
            }
        }
    }
}

@Composable
private fun TwoColumnNeedsYouGrid(
    cards: List<HomeSessionCard>,
    state: HomeUiState,
    controller: HomeController,
    modifier: Modifier = Modifier,
) {
    Column(
        modifier = modifier.fillMaxWidth(),
        verticalArrangement = Arrangement.spacedBy(ShinSpacing.md.dp),
    ) {
        cards.chunked(2).forEach { rowCards ->
            Row(
                modifier = Modifier
                    .fillMaxWidth()
                    .height(IntrinsicSize.Max),
                horizontalArrangement = Arrangement.spacedBy(ShinSpacing.md.dp),
            ) {
                rowCards.forEach { card ->
                    Box(
                        modifier = Modifier
                            .weight(1f)
                            .fillMaxHeight(),
                    ) {
                        HomeNeedsYouCard(
                            card = card,
                            nowMs = state.nowMs,
                            canRename = controller.canRename(card),
                            onOpen = { controller.selectCard(card) },
                            onRename = { controller.beginRename(card) },
                            onTogglePin = { controller.togglePin(card) },
                            onCloseTab = { controller.closeTab(card) },
                            modifier = Modifier.fillMaxSize(),
                        )
                    }
                }
                if (rowCards.size == 1) {
                    Spacer(modifier = Modifier.weight(1f))
                }
            }
        }
    }
}

@Composable
private fun DashboardCardGrid(
    cards: List<HomeSessionCard>,
    state: HomeUiState,
    controller: HomeController,
    modifier: Modifier = Modifier,
    adaptive: Boolean = false,
) {
    BoxWithConstraints(modifier.fillMaxWidth()) {
        val columns = if (adaptive) shinDashboardColumns(maxWidth, LocalDensity.current.fontScale) else 2
        Column(
            modifier = Modifier.fillMaxWidth(),
            verticalArrangement = Arrangement.spacedBy(ShinSpacing.md.dp),
        ) {
            cards.chunked(columns).forEach { rowCards ->
                Row(
                    modifier = Modifier
                        .fillMaxWidth()
                        .height(IntrinsicSize.Max),
                    horizontalArrangement = Arrangement.spacedBy(ShinSpacing.md.dp),
                ) {
                    rowCards.forEach { card ->
                        Box(
                            modifier = Modifier
                                .weight(1f)
                                .fillMaxHeight(),
                        ) {
                            RenderSessionCard(
                                card = card,
                                state = state,
                                controller = controller,
                                modifier = Modifier.fillMaxSize(),
                            )
                        }
                    }
                    repeat(columns - rowCards.size) {
                        Spacer(modifier = Modifier.weight(1f))
                    }
                }
            }
        }
    }
}

@Composable
private fun RenderSessionCard(
    card: HomeSessionCard,
    state: HomeUiState,
    controller: HomeController,
    modifier: Modifier = Modifier,
) {
    val thumb = card.openSessionId?.let { state.thumbnails[it] } ?: state.thumbnails[card.id]
    HomeSnapshotCard(
        card = card,
        thumbnail = thumb,
        nowMs = state.nowMs,
        canRename = controller.canRename(card),
        onOpen = { controller.selectCard(card) },
        onRename = { controller.beginRename(card) },
        onTogglePin = { controller.togglePin(card) },
        onCloseTab = { controller.closeTab(card) },
        modifier = modifier,
    )
}

@Composable
private fun ContinueWorkingFooterRow(
    expanded: Boolean,
    onClick: () -> Unit,
) {
    val palette = ShinTheme.palette
    Row(
        modifier = Modifier
            .fillMaxWidth()
            .defaultMinSize(minHeight = ShinSpacing.androidTouch.dp)
            .clip(RoundedCornerShape(ShinRadius.control.dp))
            .clickable(
                interactionSource = remember { MutableInteractionSource() },
                indication = NoRippleIndication(Color(palette.text)),
                role = Role.Button,
                onClick = onClick,
            )
            .padding(horizontal = 4.dp, vertical = 8.dp)
            .testTag("home-continue-show-all"),
        horizontalArrangement = Arrangement.SpaceBetween,
        verticalAlignment = Alignment.CenterVertically,
    ) {
        Text(
            text = stringResource(if (expanded) R.string.home_show_less else R.string.home_show_all),
            color = Color(palette.text),
            style = ShinTheme.typography.body,
        )
        ShinIcon(
            imageVector = ShinIcons.ChevronRight,
            contentDescription = null,
            tint = Color(palette.secondary),
            size = 16.dp,
            modifier = Modifier.rotate(if (expanded) -90f else 0f),
        )
    }
}

/**
 * Matches iOS `home-dashboard.png` top chrome 1:1:
 * - Single combined `[Settings | +]` pill on top-right; ZERO standalone Quick Switcher button.
 * - Compact phone places bold large `"Home"` title cleanly below the pill; wide sidebar places
 *   `"Home"` inline left of the pill.
 * - Tapping `+` opens an anchored monochrome `DropdownMenu`.
 */
@Composable
private fun HomeTopHeader(
    hasServers: Boolean,
    primaryServerId: String?,
    onOpenSettings: (() -> Unit)?,
    onAddComputer: () -> Unit,
    onConnectSshManually: () -> Unit,
    onNewShell: (String) -> Unit,
    onOpenRemoteScreen: ((String) -> Unit)?,
    onOpenSwitcher: () -> Unit,
    onEditComputer: (String) -> Unit,
    onOpenHostMonitor: ((String) -> Unit)?,
    compact: Boolean = false,
) {
    val palette = ShinTheme.palette
    var addMenuExpanded by remember { mutableStateOf(false) }

    val actionPill: @Composable () -> Unit = {
        Box {
            Row(
                modifier = Modifier
                    .clip(CircleShape)
                    .background(Color(palette.pillBackground))
                    .border(0.5.dp, Color(palette.hairline), CircleShape)
                    .testTag("home-header-action-pill"),
                verticalAlignment = Alignment.CenterVertically,
            ) {
                if (onOpenSettings != null) {
                    Box(
                        modifier = Modifier
                            .size(ShinSpacing.androidTouch.dp)
                            .clip(CircleShape)
                            .clickable(
                                interactionSource = remember { MutableInteractionSource() },
                                indication = NoRippleIndication(Color(palette.text)),
                                role = Role.Button,
                                onClick = onOpenSettings,
                            )
                            .testTag("home-open-settings"),
                        contentAlignment = Alignment.Center,
                    ) {
                        ShinIcon(
                            imageVector = ShinIcons.Settings,
                            contentDescription = stringResource(ShinStrings.SettingsTitle.resourceId),
                            tint = Color(palette.text),
                            size = 20.dp,
                        )
                    }
                    Box(
                        modifier = Modifier
                            .width(0.5.dp)
                            .height(20.dp)
                            .background(Color(palette.hairline)),
                    )
                }

                Box(
                    modifier = Modifier
                        .size(ShinSpacing.androidTouch.dp)
                        .clip(CircleShape)
                        .clickable(
                            interactionSource = remember { MutableInteractionSource() },
                            indication = NoRippleIndication(Color(palette.text)),
                            role = Role.Button,
                            onClick = { addMenuExpanded = true },
                        )
                        .testTag("home-header-add-computer"),
                    contentAlignment = Alignment.Center,
                ) {
                    ShinIcon(
                        imageVector = ShinIcons.Plus,
                        contentDescription = stringResource(ShinStrings.HomeAddComputer.resourceId),
                        tint = Color(palette.text),
                        size = 20.dp,
                    )
                }
            }

            HomeAddDropdownMenu(
                expanded = addMenuExpanded,
                hasServers = hasServers,
                primaryServerId = primaryServerId,
                onDismiss = { addMenuExpanded = false },
                onAddComputer = {
                    addMenuExpanded = false
                    onAddComputer()
                },
                onConnectSshManually = {
                    addMenuExpanded = false
                    onConnectSshManually()
                },
                onNewShell = { serverId ->
                    addMenuExpanded = false
                    onNewShell(serverId)
                },
                onOpenRemoteScreen = onOpenRemoteScreen?.let { cb ->
                    { serverId ->
                        addMenuExpanded = false
                        cb(serverId)
                    }
                },
                onOpenSwitcher = {
                    addMenuExpanded = false
                    onOpenSwitcher()
                },
                onEditComputer = { serverId ->
                    addMenuExpanded = false
                    onEditComputer(serverId)
                },
                onOpenHostMonitor = onOpenHostMonitor?.let { cb ->
                    { serverId ->
                        addMenuExpanded = false
                        cb(serverId)
                    }
                },
            )
        }
    }

    if (compact) {
        Row(
            modifier = Modifier.fillMaxWidth(),
            horizontalArrangement = Arrangement.spacedBy(ShinSpacing.sm.dp),
            verticalAlignment = Alignment.CenterVertically,
        ) {
            Text(
                text = stringResource(ShinStrings.HomeTitle.resourceId),
                color = Color(palette.text),
                style = ShinTheme.typography.title2,
                maxLines = 1,
                overflow = TextOverflow.Ellipsis,
                modifier = Modifier.weight(1f),
            )
            actionPill()
        }
    } else {
        Column(
            modifier = Modifier.fillMaxWidth(),
            verticalArrangement = Arrangement.spacedBy(ShinSpacing.xs.dp),
        ) {
            Row(
                modifier = Modifier.fillMaxWidth(),
                horizontalArrangement = Arrangement.End,
                verticalAlignment = Alignment.CenterVertically,
            ) {
                actionPill()
            }
            Text(
                text = stringResource(ShinStrings.HomeTitle.resourceId),
                color = Color(palette.text),
                style = ShinTheme.typography.largeTitle,
                maxLines = 1,
                overflow = TextOverflow.Ellipsis,
            )
        }
    }
}

@Composable
private fun HomeAddDropdownMenu(
    expanded: Boolean,
    hasServers: Boolean,
    primaryServerId: String?,
    onDismiss: () -> Unit,
    onAddComputer: () -> Unit,
    onConnectSshManually: () -> Unit,
    onNewShell: (String) -> Unit,
    onOpenRemoteScreen: ((String) -> Unit)?,
    onOpenSwitcher: () -> Unit,
    onEditComputer: (String) -> Unit,
    onOpenHostMonitor: ((String) -> Unit)?,
) {
    val palette = ShinTheme.palette
    DropdownMenu(
        expanded = expanded,
        onDismissRequest = onDismiss,
        containerColor = Color(palette.surface),
        shape = RoundedCornerShape(ShinRadius.groupedCard.dp),
        border = BorderStroke(0.5.dp, Color(palette.hairline)),
        modifier = Modifier.testTag("home-add-dropdown-menu"),
    ) {
        if (hasServers && primaryServerId != null) {
            DropdownMenuItem(
                text = {
                    Text(
                        text = stringResource(ShinStrings.HomeAddComputer.resourceId),
                        color = Color(palette.text),
                        style = ShinTheme.typography.rowTitle,
                    )
                },
                leadingIcon = {
                    ShinIcon(
                        imageVector = ShinIcons.Computer,
                        contentDescription = null,
                        tint = Color(palette.text),
                        size = 18.dp,
                    )
                },
                onClick = onAddComputer,
                modifier = Modifier.testTag("home-add-menu-add-computer"),
            )
            DropdownMenuItem(
                text = {
                    Text(
                        text = stringResource(ShinStrings.HomeNewShell.resourceId),
                        color = Color(palette.text),
                        style = ShinTheme.typography.rowTitle,
                    )
                },
                leadingIcon = {
                    ShinIcon(
                        imageVector = ShinIcons.Terminal,
                        contentDescription = null,
                        tint = Color(palette.text),
                        size = 18.dp,
                    )
                },
                onClick = { onNewShell(primaryServerId) },
                modifier = Modifier.testTag("home-add-menu-new-shell"),
            )
            if (onOpenRemoteScreen != null) {
                DropdownMenuItem(
                    text = {
                        Text(
                            text = stringResource(ShinStrings.ScreenOpenRemoteScreen.resourceId),
                            color = Color(palette.text),
                            style = ShinTheme.typography.rowTitle,
                        )
                    },
                    leadingIcon = {
                        ShinIcon(
                            imageVector = ShinIcons.RemoteScreen,
                            contentDescription = null,
                            tint = Color(palette.text),
                            size = 18.dp,
                        )
                    },
                    onClick = { onOpenRemoteScreen(primaryServerId) },
                    modifier = Modifier.testTag("home-add-menu-remote-screen"),
                )
            }
            DropdownMenuItem(
                text = {
                    Text(
                        text = stringResource(ShinStrings.HomeQuickSwitcher.resourceId),
                        color = Color(palette.text),
                        style = ShinTheme.typography.rowTitle,
                    )
                },
                leadingIcon = {
                    ShinIcon(
                        imageVector = ShinIcons.Layers,
                        contentDescription = null,
                        tint = Color(palette.text),
                        size = 18.dp,
                    )
                },
                onClick = onOpenSwitcher,
                modifier = Modifier.testTag("home-add-menu-quick-switcher"),
            )
            HorizontalDivider(thickness = 0.5.dp, color = Color(palette.hairline))
            DropdownMenuItem(
                text = {
                    Text(
                        text = stringResource(ShinStrings.ServerEdit.resourceId),
                        color = Color(palette.text),
                        style = ShinTheme.typography.rowTitle,
                    )
                },
                leadingIcon = {
                    ShinIcon(
                        imageVector = ShinIcons.Edit,
                        contentDescription = null,
                        tint = Color(palette.text),
                        size = 18.dp,
                    )
                },
                onClick = { onEditComputer(primaryServerId) },
                modifier = Modifier.testTag("home-add-menu-edit-computer"),
            )
            if (onOpenHostMonitor != null) {
                DropdownMenuItem(
                    text = {
                        Text(
                            text = stringResource(ShinStrings.MonitorTitle.resourceId),
                            color = Color(palette.text),
                            style = ShinTheme.typography.rowTitle,
                        )
                    },
                    leadingIcon = {
                        ShinIcon(
                            imageVector = ShinIcons.Activity,
                            contentDescription = null,
                            tint = Color(palette.text),
                            size = 18.dp,
                        )
                    },
                    onClick = { onOpenHostMonitor(primaryServerId) },
                    modifier = Modifier.testTag("home-add-menu-host-monitor"),
                )
            }
        } else {
            DropdownMenuItem(
                text = {
                    Text(
                        text = stringResource(ShinStrings.HomeWelcomePairComputer.resourceId),
                        color = Color(palette.text),
                        style = ShinTheme.typography.rowTitle,
                    )
                },
                leadingIcon = {
                    ShinIcon(
                        imageVector = ShinIcons.QrCode,
                        contentDescription = null,
                        tint = Color(palette.text),
                        size = 18.dp,
                    )
                },
                onClick = onAddComputer,
                modifier = Modifier.testTag("home-add-menu-pair"),
            )
            DropdownMenuItem(
                text = {
                    Text(
                        text = stringResource(ShinStrings.HomeWelcomeConnectSsh.resourceId),
                        color = Color(palette.text),
                        style = ShinTheme.typography.rowTitle,
                    )
                },
                leadingIcon = {
                    ShinIcon(
                        imageVector = ShinIcons.Terminal,
                        contentDescription = null,
                        tint = Color(palette.text),
                        size = 18.dp,
                    )
                },
                onClick = onConnectSshManually,
                modifier = Modifier.testTag("home-add-menu-manual-ssh"),
            )
            DropdownMenuItem(
                text = {
                    Text(
                        text = stringResource(ShinStrings.HomeQuickSwitcher.resourceId),
                        color = Color(palette.text),
                        style = ShinTheme.typography.rowTitle,
                    )
                },
                leadingIcon = {
                    ShinIcon(
                        imageVector = ShinIcons.Layers,
                        contentDescription = null,
                        tint = Color(palette.text),
                        size = 18.dp,
                    )
                },
                onClick = onOpenSwitcher,
                modifier = Modifier.testTag("home-add-menu-quick-switcher"),
            )
        }
    }
}

@Composable
private fun HomeSectionTitle(title: String) {
    val palette = ShinTheme.palette
    Text(
        text = title,
        color = Color(palette.text),
        style = ShinTheme.typography.title2,
        maxLines = 1,
        overflow = TextOverflow.Ellipsis,
    )
}

@OptIn(ExperimentalFoundationApi::class)
@Composable
private fun HomeSessionListRow(
    card: HomeSessionCard,
    nowMs: Long,
    canRename: Boolean,
    showDivider: Boolean,
    onOpen: () -> Unit,
    onRename: () -> Unit,
    onTogglePin: () -> Unit,
    onCloseTab: () -> Unit,
) {
    val palette = ShinTheme.palette
    val haptics = LocalHapticFeedback.current
    val cardKey = card.target?.name ?: card.id
    var menuExpanded by remember(cardKey) { mutableStateOf(false) }

    val tone = sessionStatusTone(card)
    val statusLabel = sessionStatusLabel(card)
    val nowLabel = stringResource(R.string.home_age_now)
    val ageText = card.updatedAtMs?.let { formatCompactAge(nowMs - it, nowLabel) }
    val subtitle = buildList {
        add(statusLabel)
        card.serverName.takeIf { it.isNotBlank() }?.let { add(it) }
    }.joinToString(" · ")
    val monogram = harnessMonogram(card.agent)

    val openLabel = stringResource(R.string.home_open_session)
    val renameLabel = stringResource(ShinStrings.HomeRenameSession.resourceId)
    val pinLabel = stringResource(
        if (card.isPinned) ShinStrings.HomeUnpinSession.resourceId else ShinStrings.HomePinSession.resourceId,
    )
    val closeLabel = stringResource(ShinStrings.HomeCloseTab.resourceId)

    val a11yActions = remember(openLabel, renameLabel, pinLabel, closeLabel, canRename, card.isOpen) {
        buildList {
            add(CustomAccessibilityAction(openLabel) { onOpen(); true })
            if (canRename) {
                add(CustomAccessibilityAction(renameLabel) { onRename(); true })
            }
            add(CustomAccessibilityAction(pinLabel) { onTogglePin(); true })
            if (card.isOpen) {
                add(CustomAccessibilityAction(closeLabel) { onCloseTab(); true })
            }
        }
    }

    Box(modifier = Modifier.fillMaxWidth()) {
        Column(modifier = Modifier.fillMaxWidth()) {
            Row(
                modifier = Modifier
                    .fillMaxWidth()
                    .defaultMinSize(minHeight = 56.dp)
                    .semantics { customActions = a11yActions }
                    .shinPointerHover()
                    .shinSecondaryClick { menuExpanded = true }
                    .combinedClickable(
                        interactionSource = remember { MutableInteractionSource() },
                        indication = NoRippleIndication(Color(palette.text)),
                        role = Role.Button,
                        onClick = onOpen,
                        onLongClick = {
                            haptics.performHapticFeedback(HapticFeedbackType.LongPress)
                            menuExpanded = true
                        },
                    )
                    .padding(horizontal = ShinSpacing.lg.dp, vertical = 10.dp)
                    .testTag("home-row-$cardKey"),
                horizontalArrangement = Arrangement.spacedBy(ShinSpacing.md.dp),
                verticalAlignment = Alignment.CenterVertically,
            ) {
                SessionHarnessBadge(monogram = monogram, size = 24.dp)

                Column(
                    modifier = Modifier.weight(1f),
                    verticalArrangement = Arrangement.spacedBy(2.dp),
                ) {
                    Row(
                        modifier = Modifier.fillMaxWidth(),
                        horizontalArrangement = Arrangement.spacedBy(ShinSpacing.sm.dp),
                        verticalAlignment = Alignment.CenterVertically,
                    ) {
                        Text(
                            text = card.title,
                            color = Color(palette.text),
                            style = ShinTheme.typography.rowTitle,
                            maxLines = 1,
                            overflow = TextOverflow.Ellipsis,
                            modifier = Modifier.weight(1f),
                        )
                        if (ageText != null) {
                            Text(
                                text = ageText,
                                color = Color(palette.tertiary),
                                style = ShinTheme.typography.monoMeta,
                                maxLines = 1,
                            )
                        }
                    }
                    Row(
                        verticalAlignment = Alignment.CenterVertically,
                        horizontalArrangement = Arrangement.spacedBy(6.dp),
                    ) {
                        ShinStatusDot(tone = tone, size = 7.dp)
                        Text(
                            text = subtitle,
                            color = Color(palette.secondary),
                            style = ShinTheme.typography.rowSubtitle,
                            maxLines = 1,
                            overflow = TextOverflow.Ellipsis,
                        )
                    }
                }
            }
            if (showDivider) {
                ShinHairline(startIndent = 52.dp)
            }
        }

        SessionContextMenu(
            expanded = menuExpanded,
            cardKey = cardKey,
            card = card,
            canRename = canRename,
            onDismiss = { menuExpanded = false },
            onOpen = {
                menuExpanded = false
                onOpen()
            },
            onRename = {
                menuExpanded = false
                onRename()
            },
            onTogglePin = {
                menuExpanded = false
                onTogglePin()
            },
            onCloseTab = {
                menuExpanded = false
                onCloseTab()
            },
        )
    }
}

/**
 * Compact iOS `.computerHeader` inset-grouped row:
 * - ZERO inline button-soup pills!
 * - `28dp` initial monogram badge with `8dp` identity-color dot + name + status dot/word +
 *   mono `user@host` subtitle + ONLY TWO compact trailing icons: `+` (New Shell when connected)
 *   and expand/collapse chevron.
 * - Tap row = select / toggle expand; Long-press = monochrome Context Menu with all computer
 *   actions + `semantics { customActions }`; Leading swipe right = Host Monitor (when wired).
 */
@OptIn(ExperimentalFoundationApi::class)
@Composable
private fun ComputerGroupCard(
    summary: HomeComputerSummary,
    machine: TreeMachine?,
    selected: Boolean,
    onSelect: () -> Unit,
    onNewShell: () -> Unit,
    onRefresh: () -> Unit = {},
    onEdit: () -> Unit = {},
    onDelete: (() -> Unit)? = null,
    onOpenRemoteScreen: (() -> Unit)? = null,
    onOpenFiles: (() -> Unit)? = null,
    onOpenGit: (() -> Unit)? = null,
    onOpenHostMonitor: (() -> Unit)? = null,
    onOpenConversation: (TreeConversation) -> Unit = {},
    defaultExpanded: Boolean = false,
) {
    val palette = ShinTheme.palette
    val isDark = ShinTheme.dark
    val haptics = LocalHapticFeedback.current
    val density = LocalDensity.current
    val shape = RoundedCornerShape(ShinRadius.groupedCard.dp)
    val bg = Color(if (selected) palette.raised else palette.groupedCard)
    val border = if (!isDark || selected) {
        Modifier.border(0.5.dp, Color(if (selected) palette.border else palette.hairline), shape)
    } else {
        Modifier.border(0.5.dp, Color(palette.hairline), shape)
    }

    var expanded by rememberSaveable(summary.server.id) { mutableStateOf(defaultExpanded) }
    var menuExpanded by remember(summary.server.id) { mutableStateOf(false) }
    var leadingDragAccumulatedPx by remember(summary.server.id) { mutableFloatStateOf(0f) }
    val swipeTriggerPx = with(density) { 56.dp.toPx() }

    val statusTone = when {
        summary.isConnecting -> ShinStatusTone.NeedsYou
        summary.connected -> ShinStatusTone.Live
        else -> ShinStatusTone.Idle
    }
    val statusLabel = stringResource(
        when {
            summary.isConnecting -> ShinStrings.HomeConnecting.resourceId
            summary.connected -> ShinStrings.HomeConnected.resourceId
            else -> ShinStrings.HomeDisconnected.resourceId
        },
    )
    val statusText = statusLabel
    val hostMeta = buildString {
        if (summary.server.username.isNotBlank()) {
            append(summary.server.username)
            append('@')
        }
        append(summary.server.host)
    }
    val initial = summary.server.name.trim().firstOrNull()?.uppercase() ?: "?"
    val identityColor = Color(ShinPalette.automaticIdentityColor(summary.server.id))

    val newShellLabel = stringResource(ShinStrings.HomeNewShell.resourceId)
    val remoteScreenLabel = stringResource(ShinStrings.ScreenOpenRemoteScreen.resourceId)
    val filesLabel = stringResource(ShinStrings.FilesTitle.resourceId)
    val gitLabel = stringResource(ShinStrings.GitTitle.resourceId)
    val monitorLabel = stringResource(ShinStrings.MonitorTitle.resourceId)
    val refreshLabel = stringResource(ShinStrings.HomeRefreshComputer.resourceId)
    val editLabel = stringResource(ShinStrings.ServerEdit.resourceId)
    val deleteLabel = stringResource(ShinStrings.ServerDelete.resourceId)

    val a11yActions = remember(
        newShellLabel,
        remoteScreenLabel,
        filesLabel,
        gitLabel,
        monitorLabel,
        refreshLabel,
        editLabel,
        deleteLabel,
        onOpenRemoteScreen,
        onOpenFiles,
        onOpenGit,
        onOpenHostMonitor,
        onDelete,
    ) {
        buildList {
            add(CustomAccessibilityAction(newShellLabel) { onNewShell(); true })
            if (onOpenRemoteScreen != null) {
                add(CustomAccessibilityAction(remoteScreenLabel) { onOpenRemoteScreen(); true })
            }
            if (onOpenFiles != null) {
                add(CustomAccessibilityAction(filesLabel) { onOpenFiles(); true })
            }
            if (onOpenGit != null) {
                add(CustomAccessibilityAction(gitLabel) { onOpenGit(); true })
            }
            if (onOpenHostMonitor != null) {
                add(CustomAccessibilityAction(monitorLabel) { onOpenHostMonitor(); true })
            }
            add(CustomAccessibilityAction(refreshLabel) { onRefresh(); true })
            add(CustomAccessibilityAction(editLabel) { onEdit(); true })
            add(CustomAccessibilityAction(deleteLabel) { (onDelete ?: onEdit)(); true })
        }
    }

    val leadingSwipeModifier = if (onOpenHostMonitor != null) {
        Modifier.pointerInput(summary.server.id, onOpenHostMonitor) {
            detectHorizontalDragGestures(
                onDragStart = { leadingDragAccumulatedPx = 0f },
                onDragCancel = { leadingDragAccumulatedPx = 0f },
                onDragEnd = {
                    if (leadingDragAccumulatedPx >= swipeTriggerPx) {
                        onOpenHostMonitor()
                    }
                    leadingDragAccumulatedPx = 0f
                },
                onHorizontalDrag = { _, dragAmount ->
                    if (dragAmount > 0f) {
                        leadingDragAccumulatedPx += dragAmount
                    }
                },
            )
        }
    } else {
        Modifier
    }

    Box(modifier = Modifier.fillMaxWidth()) {
        Column(
            modifier = Modifier
                .fillMaxWidth()
                .clip(shape)
                .background(bg)
                .then(border),
        ) {
            Row(
                modifier = Modifier
                    .fillMaxWidth()
                    .defaultMinSize(minHeight = 56.dp)
                    .semantics { customActions = a11yActions }
                    .then(leadingSwipeModifier)
                    .shinPointerHover()
                    .shinSecondaryClick { menuExpanded = true }
                    .combinedClickable(
                        interactionSource = remember { MutableInteractionSource() },
                        indication = NoRippleIndication(Color(palette.text)),
                        role = Role.Button,
                        onClick = {
                            expanded = !expanded
                            onSelect()
                        },
                        onLongClick = {
                            haptics.performHapticFeedback(HapticFeedbackType.LongPress)
                            menuExpanded = true
                        },
                    )
                    .padding(start = ShinSpacing.lg.dp, end = 4.dp, top = 8.dp, bottom = 8.dp)
                    .testTag("home-computer-${summary.server.id}"),
                horizontalArrangement = Arrangement.spacedBy(ShinSpacing.md.dp),
                verticalAlignment = Alignment.CenterVertically,
            ) {
                Box(
                    modifier = Modifier
                        .size(30.dp)
                        .testTag("computer-monogram-${summary.server.id}"),
                ) {
                    Box(
                        modifier = Modifier
                            .size(28.dp)
                            .clip(RoundedCornerShape(8.dp))
                            .background(Color(palette.pillBackground))
                            .border(0.5.dp, Color(palette.hairline), RoundedCornerShape(8.dp)),
                        contentAlignment = Alignment.Center,
                    ) {
                        Text(
                            text = initial,
                            color = Color(palette.text),
                            style = ShinTheme.typography.subheadline.copy(fontWeight = FontWeight.SemiBold),
                        )
                    }
                    Box(
                        modifier = Modifier
                            .align(Alignment.BottomEnd)
                            .size(10.dp)
                            .clip(CircleShape)
                            .background(bg)
                            .padding(1.5.dp),
                    ) {
                        Box(
                            modifier = Modifier
                                .fillMaxSize()
                                .clip(CircleShape)
                                .background(identityColor),
                        )
                    }
                }

                Column(
                    modifier = Modifier.weight(1f),
                    verticalArrangement = Arrangement.spacedBy(2.dp),
                ) {
                    Text(
                        text = summary.server.name,
                        color = Color(palette.text),
                        style = ShinTheme.typography.cardTitle.copy(
                            fontWeight = if (selected) FontWeight.Bold else FontWeight.SemiBold,
                        ),
                        maxLines = 1,
                        overflow = TextOverflow.Ellipsis,
                    )
                    Row(
                        verticalAlignment = Alignment.CenterVertically,
                        horizontalArrangement = Arrangement.spacedBy(6.dp),
                    ) {
                        ShinStatusDot(tone = statusTone, size = 7.dp)
                        Text(
                            text = statusText,
                            color = Color(palette.secondary),
                            style = ShinTheme.typography.rowSubtitle,
                            maxLines = 1,
                            overflow = TextOverflow.Ellipsis,
                        )
                    }
                    if (hostMeta.isNotBlank()) {
                        Text(
                            text = hostMeta,
                            color = Color(palette.tertiary),
                            style = ShinTheme.typography.monoMeta,
                            maxLines = 1,
                            overflow = TextOverflow.Ellipsis,
                        )
                    }
                }

                Row(verticalAlignment = Alignment.CenterVertically) {
                    if (summary.connected) {
                        ShinIconButton(
                            icon = ShinIcons.Plus,
                            contentDescription = newShellLabel,
                            onClick = onNewShell,
                            elevated = false,
                            iconSize = 18.dp,
                            modifier = Modifier.testTag("computer-add-shell-${summary.server.id}"),
                        )
                    }
                    ShinIconButton(
                        icon = ShinIcons.ChevronRight,
                        contentDescription = stringResource(R.string.home_expand_computer),
                        onClick = { expanded = !expanded },
                        elevated = false,
                        tint = Color(palette.tertiary),
                        iconSize = 16.dp,
                        modifier = Modifier
                            .rotate(if (expanded) 90f else 0f)
                            .testTag("computer-expand-${summary.server.id}"),
                    )
                }
            }

            val conversations = if (expanded) machine?.conversations.orEmpty() else emptyList()
            if (conversations.isNotEmpty()) {
                ShinHairline(startIndent = ShinSpacing.lg.dp)
                conversations.take(6).forEachIndexed { idx, conv ->
                    val convTone = when (conv.activity) {
                        "blocked", "question", "approval" -> ShinStatusTone.NeedsYou
                        "error", "failed" -> ShinStatusTone.Danger
                        "working" -> ShinStatusTone.Live
                        else -> ShinStatusTone.Idle
                    }
                    ShinGroupedRow(
                        title = conv.title,
                        value = conv.mux,
                        leadingContent = {
                            ShinStatusDot(tone = convTone, size = 6.dp)
                        },
                        showChevron = false,
                        showDivider = idx < conversations.take(6).lastIndex,
                        onClick = { onOpenConversation(conv) },
                        modifier = Modifier.testTag("computer-conv-${conv.id}"),
                    )
                }
            }
        }

        DropdownMenu(
            expanded = menuExpanded,
            onDismissRequest = { menuExpanded = false },
            containerColor = Color(palette.surface),
            shape = RoundedCornerShape(ShinRadius.groupedCard.dp),
            border = BorderStroke(0.5.dp, Color(palette.hairline)),
            modifier = Modifier.testTag("computer-context-menu-${summary.server.id}"),
        ) {
            DropdownMenuItem(
                text = {
                    Text(
                        text = newShellLabel,
                        color = Color(palette.text),
                        style = ShinTheme.typography.rowTitle,
                    )
                },
                leadingIcon = {
                    ShinIcon(
                        imageVector = ShinIcons.Terminal,
                        contentDescription = null,
                        tint = Color(palette.text),
                        size = 18.dp,
                    )
                },
                onClick = {
                    menuExpanded = false
                    onNewShell()
                },
                modifier = Modifier.testTag("computer-menu-new-shell-${summary.server.id}"),
            )
            if (onOpenRemoteScreen != null) {
                DropdownMenuItem(
                    text = {
                        Text(
                            text = remoteScreenLabel,
                            color = Color(palette.text),
                            style = ShinTheme.typography.rowTitle,
                        )
                    },
                    leadingIcon = {
                        ShinIcon(
                            imageVector = ShinIcons.RemoteScreen,
                            contentDescription = null,
                            tint = Color(palette.text),
                            size = 18.dp,
                        )
                    },
                    onClick = {
                        menuExpanded = false
                        onOpenRemoteScreen()
                    },
                    modifier = Modifier.testTag("computer-menu-remote-screen-${summary.server.id}"),
                )
            }
            if (onOpenFiles != null) {
                DropdownMenuItem(
                    text = {
                        Text(
                            text = filesLabel,
                            color = Color(palette.text),
                            style = ShinTheme.typography.rowTitle,
                        )
                    },
                    leadingIcon = {
                        ShinIcon(
                            imageVector = ShinIcons.Folder,
                            contentDescription = null,
                            tint = Color(palette.text),
                            size = 18.dp,
                        )
                    },
                    onClick = {
                        menuExpanded = false
                        onOpenFiles()
                    },
                    modifier = Modifier.testTag("computer-menu-files-${summary.server.id}"),
                )
            }
            if (onOpenGit != null) {
                DropdownMenuItem(
                    text = {
                        Text(
                            text = gitLabel,
                            color = Color(palette.text),
                            style = ShinTheme.typography.rowTitle,
                        )
                    },
                    leadingIcon = {
                        ShinIcon(
                            imageVector = ShinIcons.GitBranch,
                            contentDescription = null,
                            tint = Color(palette.text),
                            size = 18.dp,
                        )
                    },
                    onClick = {
                        menuExpanded = false
                        onOpenGit()
                    },
                    modifier = Modifier.testTag("computer-menu-git-${summary.server.id}"),
                )
            }
            if (onOpenHostMonitor != null) {
                DropdownMenuItem(
                    text = {
                        Text(
                            text = monitorLabel,
                            color = Color(palette.text),
                            style = ShinTheme.typography.rowTitle,
                        )
                    },
                    leadingIcon = {
                        ShinIcon(
                            imageVector = ShinIcons.Activity,
                            contentDescription = null,
                            tint = Color(palette.text),
                            size = 18.dp,
                        )
                    },
                    onClick = {
                        menuExpanded = false
                        onOpenHostMonitor()
                    },
                    modifier = Modifier.testTag("computer-menu-monitor-${summary.server.id}"),
                )
            }
            HorizontalDivider(thickness = 0.5.dp, color = Color(palette.hairline))
            DropdownMenuItem(
                text = {
                    Text(
                        text = refreshLabel,
                        color = Color(palette.text),
                        style = ShinTheme.typography.rowTitle,
                    )
                },
                leadingIcon = {
                    ShinIcon(
                        imageVector = ShinIcons.Refresh,
                        contentDescription = null,
                        tint = Color(palette.text),
                        size = 18.dp,
                    )
                },
                onClick = {
                    menuExpanded = false
                    onRefresh()
                },
                modifier = Modifier.testTag("computer-menu-refresh-${summary.server.id}"),
            )
            DropdownMenuItem(
                text = {
                    Text(
                        text = editLabel,
                        color = Color(palette.text),
                        style = ShinTheme.typography.rowTitle,
                    )
                },
                leadingIcon = {
                    ShinIcon(
                        imageVector = ShinIcons.Edit,
                        contentDescription = null,
                        tint = Color(palette.text),
                        size = 18.dp,
                    )
                },
                onClick = {
                    menuExpanded = false
                    onEdit()
                },
                modifier = Modifier.testTag("computer-menu-edit-${summary.server.id}"),
            )
            HorizontalDivider(thickness = 0.5.dp, color = Color(palette.hairline))
            DropdownMenuItem(
                text = {
                    Text(
                        text = deleteLabel,
                        color = Color(palette.danger),
                        style = ShinTheme.typography.rowTitle,
                    )
                },
                leadingIcon = {
                    ShinIcon(
                        imageVector = ShinIcons.Trash,
                        contentDescription = null,
                        tint = Color(palette.danger),
                        size = 18.dp,
                    )
                },
                onClick = {
                    menuExpanded = false
                    (onDelete ?: onEdit)()
                },
                modifier = Modifier.testTag("computer-menu-delete-${summary.server.id}"),
            )
        }
    }
}

@Composable
private fun HomeEmptyWelcomeHero(
    onPairComputer: () -> Unit,
    onConnectSshManually: () -> Unit,
    onOpenSettings: (() -> Unit)? = null,
) {
    val palette = ShinTheme.palette
    Box(
        modifier = Modifier
            .fillMaxSize()
            .background(Color(palette.groupedBackground))
            .windowInsetsPadding(WindowInsets.statusBars)
            .windowInsetsPadding(WindowInsets.navigationBars)
            .padding(horizontal = ShinSpacing.lg.dp, vertical = ShinSpacing.md.dp)
            .testTag("home-empty-welcome"),
        contentAlignment = Alignment.Center,
    ) {
        if (onOpenSettings != null) {
            ShinIconButton(
                icon = ShinIcons.Settings,
                contentDescription = stringResource(ShinStrings.SettingsTitle.resourceId),
                onClick = onOpenSettings,
                elevated = true,
                modifier = Modifier
                    .align(Alignment.TopEnd)
                    .testTag("home-open-settings"),
            )
        }

        ShinEmptyState(
            icon = ShinIcons.Computer,
            title = stringResource(ShinStrings.HomeNoComputersTitle.resourceId),
            subtitle = stringResource(ShinStrings.HomeNoComputersMessage.resourceId),
            modifier = Modifier
                .widthIn(max = ShinReadableWidth)
                .testTag("home-empty-state-hero"),
            extraContent = {
                Spacer(modifier = Modifier.height(4.dp))
                ShinPrimaryButton(
                    text = stringResource(ShinStrings.HomeWelcomePairComputer.resourceId),
                    onClick = onPairComputer,
                    leadingIcon = ShinIcons.QrCode,
                    modifier = Modifier
                        .widthIn(max = 320.dp)
                        .fillMaxWidth()
                        .testTag("home-empty-add-computer"),
                )
                Box(
                    modifier = Modifier
                        .defaultMinSize(minHeight = ShinSpacing.androidTouch.dp)
                        .clip(RoundedCornerShape(ShinRadius.control.dp))
                        .clickable(
                            interactionSource = remember { MutableInteractionSource() },
                            indication = NoRippleIndication(Color(palette.text)),
                            role = Role.Button,
                            onClick = onConnectSshManually,
                        )
                        .padding(horizontal = ShinSpacing.lg.dp, vertical = ShinSpacing.sm.dp)
                        .testTag("home-empty-manual-ssh"),
                    contentAlignment = Alignment.Center,
                ) {
                    Text(
                        text = stringResource(ShinStrings.HomeWelcomeConnectSsh.resourceId),
                        color = Color(palette.text),
                        style = ShinTheme.typography.buttonLabel,
                    )
                }
            },
        )
    }
}

@Composable
private fun HomeEmptyState(
    onAddComputer: () -> Unit,
    onConnectSshManually: () -> Unit,
) {
    Box(Modifier.fillMaxWidth(), contentAlignment = Alignment.Center) {
        ShinGroupedSection(
            showBorder = !ShinTheme.dark,
            modifier = Modifier.widthIn(max = ShinReadableWidth).testTag("home-empty-state"),
        ) {
            ShinEmptyState(
                icon = ShinIcons.Computer,
                title = stringResource(ShinStrings.HomeNoComputersTitle.resourceId),
                subtitle = stringResource(ShinStrings.HomeNoComputersMessage.resourceId),
                extraContent = {
                    Spacer(modifier = Modifier.height(4.dp))
                    ShinPrimaryButton(
                        text = stringResource(ShinStrings.HomeAddComputer.resourceId),
                        onClick = onAddComputer,
                        leadingIcon = ShinIcons.Plus,
                        modifier = Modifier
                            .fillMaxWidth()
                            .testTag("home-empty-add-computer"),
                    )
                    ShinSecondaryButton(
                        text = stringResource(ShinStrings.HomeWelcomeConnectSsh.resourceId),
                        onClick = onConnectSshManually,
                        leadingIcon = ShinIcons.Terminal,
                        modifier = Modifier
                            .fillMaxWidth()
                            .testTag("home-empty-manual-ssh"),
                    )
                },
            )
        }
    }
}
