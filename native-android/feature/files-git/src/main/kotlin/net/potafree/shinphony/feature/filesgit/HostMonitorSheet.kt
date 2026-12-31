package net.potafree.shinphony.feature.filesgit

import androidx.compose.foundation.layout.BoxWithConstraints
import androidx.compose.foundation.layout.widthIn
import androidx.compose.ui.draw.clipToBounds
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.unit.Dp
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.clickable
import androidx.compose.foundation.interaction.MutableInteractionSource
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.ColumnScope
import androidx.compose.foundation.layout.IntrinsicSize
import androidx.compose.foundation.layout.PaddingValues
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.defaultMinSize
import androidx.compose.foundation.layout.fillMaxHeight
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.DisposableEffect
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableIntStateOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.hapticfeedback.HapticFeedbackType
import androidx.compose.ui.platform.LocalClipboardManager
import androidx.compose.ui.platform.LocalHapticFeedback
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.text.AnnotatedString
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import androidx.lifecycle.Lifecycle
import androidx.lifecycle.LifecycleEventObserver
import androidx.lifecycle.compose.LocalLifecycleOwner
import androidx.lifecycle.compose.collectAsStateWithLifecycle
import java.util.Locale
import kotlin.math.roundToInt
import kotlin.math.roundToLong
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.delay
import kotlinx.coroutines.launch
import net.potafree.shinphony.core.files.RemotePath
import net.potafree.shinphony.core.git.HostMonitorDisk
import net.potafree.shinphony.core.git.HostMonitorLifecyclePhase
import net.potafree.shinphony.core.git.HostMonitorLoad
import net.potafree.shinphony.core.git.HostMonitorMemory
import net.potafree.shinphony.core.git.HostMonitorNetwork
import net.potafree.shinphony.core.git.HostMonitorPauseReason
import net.potafree.shinphony.core.git.HostMonitorPollerState
import net.potafree.shinphony.core.git.HostMonitorProcess
import net.potafree.shinphony.core.git.HostMonitorProcessSort
import net.potafree.shinphony.core.git.HostMonitorSnapshot
import net.potafree.shinphony.design.ShinRadius
import net.potafree.shinphony.design.ShinSpacing
import net.potafree.shinphony.design.compose.NoRippleIndication
import net.potafree.shinphony.design.compose.ShinActionPill
import net.potafree.shinphony.design.compose.ShinEmptyState
import net.potafree.shinphony.design.compose.ShinGroupedSection
import net.potafree.shinphony.design.compose.ShinHairline
import net.potafree.shinphony.design.compose.ShinIcon
import net.potafree.shinphony.design.compose.ShinIcons
import net.potafree.shinphony.design.compose.ShinStatusDot
import net.potafree.shinphony.design.compose.ShinStatusTone
import net.potafree.shinphony.design.compose.ShinTheme
import net.potafree.shinphony.l10n.ShinStrings

private const val COPIED_NOTICE_RESET_MS = 1_500L

@Composable
fun HostMonitorSheet(
    controller: HostMonitorController,
    onDismiss: () -> Unit,
    modifier: Modifier = Modifier,
    onOpenTopInTerminal: () -> Unit = {},
    hostAddress: String? = null,
    bookHingeLeftDp: Dp = 0.dp,
    bookHingeWidthDp: Dp = 0.dp,
) {
    val state by controller.state.collectAsStateWithLifecycle()
    val scope = rememberCoroutineScope()
    val lifecycleOwner = LocalLifecycleOwner.current

    DisposableEffect(controller, lifecycleOwner) {
        val currentState = lifecycleOwner.lifecycle.currentState
        val initialPhase = when {
            currentState.isAtLeast(Lifecycle.State.RESUMED) -> HostMonitorLifecyclePhase.ACTIVE
            currentState.isAtLeast(Lifecycle.State.STARTED) -> HostMonitorLifecyclePhase.PAUSED
            else -> HostMonitorLifecyclePhase.BACKGROUND
        }
        controller.startLive(
            scope = scope,
            initialLifecycle = initialPhase,
            probeContext = Dispatchers.IO,
        )
        val observer = LifecycleEventObserver { _, event ->
            when (event) {
                Lifecycle.Event.ON_RESUME -> controller.onLifecycleChanged(HostMonitorLifecyclePhase.ACTIVE)
                Lifecycle.Event.ON_PAUSE -> controller.onLifecycleChanged(HostMonitorLifecyclePhase.PAUSED)
                Lifecycle.Event.ON_STOP -> controller.onLifecycleChanged(HostMonitorLifecyclePhase.BACKGROUND)
                else -> Unit
            }
        }
        lifecycleOwner.lifecycle.addObserver(observer)
        onDispose {
            lifecycleOwner.lifecycle.removeObserver(observer)
            controller.stopLive()
        }
    }

    HostMonitorSheet(
        state = state,
        onRefresh = { scope.launch { controller.refresh() } },
        onResumeLive = { controller.resumeLive() },
        onSelectProcessSort = { controller.setProcessSort(it) },
        onRequestKill = { controller.requestKillProcess(it) },
        onCancelKill = { controller.cancelKillProcess() },
        onConfirmKill = { scope.launch { controller.confirmKillProcess() } },
        onClearError = { controller.clearError() },
        onOpenTopInTerminal = onOpenTopInTerminal,
        hostAddress = hostAddress,
        onDismiss = onDismiss,
        modifier = modifier,
        bookHingeLeftDp = bookHingeLeftDp,
        bookHingeWidthDp = bookHingeWidthDp,
    )
}

/**
 * True 1:1 iOS-parity monochrome Host Monitor sheet matching `settings-host-monitor.png`
 * and `HostMonitorViewController.swift`:
 * - Top bar: `[● Live · 3s | Hostname | ✓ Done]`.
 * - Tappable Identity card copies host address with `"Copied"` feedback.
 * - 2x2 Bento metric grid (CPU sparkline, Memory bar, Network ↓/↑, Disk bar).
 * - Top Processes + `[CPU | Memory]` segmented control with strictly read-only process rows
 *   (ZERO inline trash/kill icons!) and `Open top in Terminal >` footer row.
 * - Keeps PL-A02 `HostMonitorPoller` intact (zero new repeating timers).
 */
@Composable
fun HostMonitorSheet(
    state: HostMonitorUiState,
    onRefresh: () -> Unit,
    onSelectProcessSort: (HostMonitorProcessSort) -> Unit,
    onRequestKill: (HostMonitorProcess) -> Unit,
    onCancelKill: () -> Unit,
    onConfirmKill: () -> Unit,
    onDismiss: () -> Unit,
    onClearError: () -> Unit = {},
    onResumeLive: () -> Unit = {},
    onOpenTopInTerminal: () -> Unit = {},
    hostAddress: String? = null,
    modifier: Modifier = Modifier,
    bookHingeLeftDp: Dp = 0.dp,
    bookHingeWidthDp: Dp = 0.dp,
) {
    val palette = ShinTheme.palette
    val snapshot = state.snapshot
    val headerTitle = snapshot?.hostname?.takeIf { it.isNotBlank() }
        ?: stringResource(ShinStrings.MonitorTitle.resourceId)
    @Suppress("DEPRECATION")
    val clipboard = LocalClipboardManager.current
    val haptics = LocalHapticFeedback.current
    var copiedNotice by remember { mutableStateOf(false) }
    var copiedEpoch by remember { mutableIntStateOf(0) }

    LaunchedEffect(copiedEpoch) {
        if (copiedEpoch > 0) {
            delay(COPIED_NOTICE_RESET_MS)
            copiedNotice = false
        }
    }

    BoxWithConstraints(modifier.fillMaxSize().background(Color(palette.groupedBackground))) {
        val book = hasBookHinge(maxWidth, bookHingeLeftDp, bookHingeWidthDp)
        val columns = if (LocalDensity.current.fontScale >= 1.5f) 1 else if (maxWidth >= 840.dp) 4 else 2
        val maxContentWidth = if (maxWidth >= 840.dp) 1120.dp else 640.dp
        Column(
            modifier = Modifier
                .fillMaxSize()
                .background(Color(palette.groupedBackground))
                .testTag("host-monitor-sheet"),
        ) {
            if (book) {
                Row(Modifier.fillMaxWidth().testTag("monitor-top-bar"), verticalAlignment = Alignment.CenterVertically) {
                    Row(
                        Modifier.width(bookHingeLeftDp).padding(12.dp),
                        horizontalArrangement = Arrangement.spacedBy(8.dp),
                        verticalAlignment = Alignment.CenterVertically,
                    ) {
                        HostMonitorLivePill(pollerState = state.pollerState)
                        Text(headerTitle, color = Color(palette.text), style = ShinTheme.typography.headline,
                            maxLines = 1, overflow = TextOverflow.Ellipsis)
                    }
                    androidx.compose.foundation.layout.Spacer(Modifier.width(bookHingeWidthDp))
                    Box(Modifier.weight(1f).padding(12.dp), contentAlignment = Alignment.CenterEnd) {
                        HostMonitorDoneButton(onClick = onDismiss, modifier = Modifier.testTag("monitor-close-button"))
                    }
                }
            } else Box(
                modifier = Modifier
                    .fillMaxWidth()
                    .defaultMinSize(minHeight = 56.dp)
                    .padding(horizontal = ShinSpacing.md.dp, vertical = 8.dp)
                    .testTag("monitor-top-bar"),
            ) {
                Box(modifier = Modifier.align(Alignment.CenterStart)) {
                    HostMonitorLivePill(pollerState = state.pollerState)
                }
                Text(
                    text = headerTitle,
                    color = Color(palette.text),
                    style = ShinTheme.typography.headline,
                    maxLines = 1,
                    overflow = TextOverflow.Ellipsis,
                    modifier = Modifier
                        .align(Alignment.Center)
                        .padding(horizontal = 104.dp),
                )
                Box(modifier = Modifier.align(Alignment.CenterEnd)) {
                    HostMonitorDoneButton(
                        onClick = onDismiss,
                        modifier = Modifier.testTag("monitor-close-button"),
                    )
                }
            }

            // Programmatic pendingKillProcess banner retained only for legacy state compatibility;
            // normal UI has ZERO kill buttons on process rows.
            state.pendingKillProcess?.let { proc ->
                FilesGitInlineConfirmBanner(
                    promptText = stringResource(ShinStrings.MonitorKillConfirm.resourceId, proc.command, proc.pid),
                    confirmLabel = stringResource(ShinStrings.MonitorKillProcess.resourceId),
                    onCancel = onCancelKill,
                    onConfirm = onConfirmKill,
                    bannerTestTag = "monitor-kill-inline-banner",
                    confirmTestTag = "monitor-kill-confirm-button",
                    cancelTestTag = "monitor-kill-cancel-button",
                    modifier = (if (book) Modifier.width(bookHingeLeftDp) else Modifier).padding(horizontal = ShinSpacing.lg.dp, vertical = 4.dp),
                )
            }

            state.errorMessage?.let { err ->
                FilesGitInlineErrorBanner(
                    message = err,
                    onDismiss = onClearError,
                    testTag = "monitor-error-banner",
                    modifier = (if (book) Modifier.width(bookHingeLeftDp) else Modifier).padding(horizontal = ShinSpacing.lg.dp, vertical = 4.dp),
                )
            }

            if (snapshot == null) {
                Box(
                    modifier = Modifier
                        .then(if (book) Modifier.width(bookHingeLeftDp) else Modifier.fillMaxWidth())
                        .weight(1f),
                    contentAlignment = Alignment.Center,
                ) {
                    ShinEmptyState(
                        icon = ShinIcons.Activity,
                        title = stringResource(ShinStrings.MonitorTitle.resourceId),
                        subtitle = stringResource(ShinStrings.MonitorEmpty.resourceId),
                        primaryActionLabel = stringResource(ShinStrings.MonitorRefresh.resourceId),
                        onPrimaryAction = onRefresh,
                        primaryActionIcon = ShinIcons.Refresh,
                        compact = true,
                    )
                }
            } else {
                val addressToCopy = hostAddress?.takeIf { it.isNotBlank() } ?: snapshot.hostname
                val identity: @Composable () -> Unit = {
                    HostIdentityCard(
                        snapshot = snapshot,
                        pollerState = state.pollerState,
                        copied = copiedNotice,
                        onCopyAddress = {
                            clipboard.setText(AnnotatedString(addressToCopy))
                            haptics.performHapticFeedback(HapticFeedbackType.TextHandleMove)
                            copiedNotice = true
                            copiedEpoch += 1
                        },
                    )
                }
                val resume: @Composable () -> Unit = {
                    Row(Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.Center) {
                        ShinActionPill(
                            label = stringResource(ShinStrings.MonitorLiveResume.resourceId),
                            onClick = onResumeLive,
                            selected = true,
                            modifier = Modifier.testTag("monitor-resume-button"),
                        )
                    }
                }
                val paused = state.pollerState == HostMonitorPollerState.Paused(HostMonitorPauseReason.IDLE_TIMEOUT)
                val cpu: @Composable (Modifier) -> Unit = {
                    CpuBentoCard(snapshot.cpuPercent, snapshot.load, state.history.cpuPercent, it.testTag("monitor-cpu-card"))
                }
                val memory: @Composable (Modifier) -> Unit = {
                    MemoryBentoCard(snapshot.memory, it.testTag("monitor-memory-card"))
                }
                val network: @Composable (Modifier) -> Unit = {
                    NetworkBentoCard(snapshot.network, it.testTag("monitor-network-card"))
                }
                val disk: @Composable (Modifier) -> Unit = {
                    DiskBentoCard(snapshot.disks, it.testTag("monitor-disk-card"))
                }
                val processes: @Composable () -> Unit = {
                    ProcessesSection(
                        processes = state.displayedProcesses,
                        sort = state.processSort,
                        onSelectSort = onSelectProcessSort,
                        onOpenTopInTerminal = onOpenTopInTerminal,
                        modifier = Modifier.testTag("monitor-processes-section"),
                    )
                }
                val padding = PaddingValues(start = ShinSpacing.lg.dp, end = ShinSpacing.lg.dp,
                    top = ShinSpacing.xs.dp, bottom = ShinSpacing.xl.dp)
                val spacing = Arrangement.spacedBy(ShinSpacing.md.dp)
                if (book) {
                    Row(Modifier.weight(1f).fillMaxWidth()) {
                        LazyColumn(
                            Modifier.width(bookHingeLeftDp).fillMaxHeight().clipToBounds().testTag("monitor-cards-list"),
                            contentPadding = padding, verticalArrangement = spacing,
                        ) {
                            item("host-summary") { identity() }
                            if (paused) item("resume-live") { resume() }
                            item("cpu") { cpu(Modifier.fillMaxWidth()) }
                            item("memory") { memory(Modifier.fillMaxWidth()) }
                        }
                        FilesGitPaneDivider(true, bookHingeWidthDp)
                        LazyColumn(
                            Modifier.weight(1f).fillMaxHeight().clipToBounds().testTag("monitor-right-pane"),
                            contentPadding = padding, verticalArrangement = spacing,
                        ) {
                            item("network") { network(Modifier.fillMaxWidth()) }
                            item("disk") { disk(Modifier.fillMaxWidth()) }
                            item("processes") { processes() }
                        }
                    }
                } else {
                    val rows = listOf(cpu, memory, network, disk).chunked(columns)
                    LazyColumn(
                        modifier = Modifier.align(Alignment.CenterHorizontally)
                            .widthIn(max = maxContentWidth).fillMaxWidth().weight(1f).testTag("monitor-cards-list"),
                        contentPadding = padding,
                        verticalArrangement = spacing,
                    ) {
                        item("host-summary") { identity() }
                        if (paused) item("resume-live") { resume() }
                        rows.forEachIndexed { index, cards ->
                            item("bento-$index") {
                                Row(Modifier.fillMaxWidth().height(IntrinsicSize.Min),
                                    horizontalArrangement = spacing) {
                                    cards.forEach { card -> card(Modifier.weight(1f).fillMaxHeight()) }
                                }
                            }
                        }
                        item("processes") { processes() }
                    }
                }
            }
        }
    }
}

@Composable
private fun HostMonitorDoneButton(
    onClick: () -> Unit,
    modifier: Modifier = Modifier,
) {
    val palette = ShinTheme.palette
    val fill = Color(palette.accent)
    val iconColor = Color(palette.onAccent)
    val doneDesc = stringResource(ShinStrings.TerminalDone.resourceId)
    Box(
        modifier = modifier
            .padding(end = 4.dp)
            .size(38.dp)
            .clip(CircleShape)
            .background(fill)
            .clickable(
                interactionSource = remember { MutableInteractionSource() },
                indication = NoRippleIndication(iconColor),
                role = Role.Button,
                onClick = onClick,
            ),
        contentAlignment = Alignment.Center,
    ) {
        ShinIcon(
            imageVector = ShinIcons.Check,
            contentDescription = doneDesc,
            tint = iconColor,
            size = 18.dp,
        )
    }
}

@Composable
private fun HostMonitorLivePill(
    pollerState: HostMonitorPollerState,
) {
    val palette = ShinTheme.palette
    val (label, tone) = when (pollerState) {
        HostMonitorPollerState.Running -> FilesGitLabels.MONITOR_LIVE_3S to ShinStatusTone.Live
        is HostMonitorPollerState.Paused -> FilesGitLabels.MONITOR_PAUSED to ShinStatusTone.NeedsYou
        else -> FilesGitLabels.MONITOR_WAITING to ShinStatusTone.Neutral
    }

    val isLive = pollerState == HostMonitorPollerState.Running
    Row(
        modifier = Modifier
            .padding(start = 4.dp)
            .clip(CircleShape)
            .background(Color(palette.pillBackground))
            .border(0.5.dp, Color(palette.hairline), CircleShape)
            .padding(horizontal = 10.dp, vertical = 6.dp)
            .testTag("monitor-live-pill"),
        horizontalArrangement = Arrangement.spacedBy(6.dp),
        verticalAlignment = Alignment.CenterVertically,
    ) {
        ShinStatusDot(
            tone = tone,
            size = 7.dp,
        )
        Text(
            text = label,
            color = Color(if (isLive) palette.text else palette.secondary),
            style = ShinTheme.typography.monoMeta.copy(fontWeight = FontWeight.Medium),
            maxLines = 1,
            overflow = TextOverflow.Ellipsis,
        )
    }
}

@Composable
private fun BentoMetricCard(
    modifier: Modifier = Modifier,
    content: @Composable ColumnScope.() -> Unit,
) {
    val palette = ShinTheme.palette
    val shape = RoundedCornerShape(ShinRadius.groupedCard.dp)
    val borderMod = if (ShinTheme.dark) Modifier else Modifier.border(0.5.dp, Color(palette.hairline), shape)
    Column(
        modifier = modifier
            .clip(shape)
            .background(Color(palette.groupedCard))
            .then(borderMod)
            .padding(ShinSpacing.lg.dp),
        verticalArrangement = Arrangement.spacedBy(10.dp),
        content = content,
    )
}

@Composable
private fun HostIdentityCard(
    snapshot: HostMonitorSnapshot,
    pollerState: HostMonitorPollerState,
    copied: Boolean,
    onCopyAddress: () -> Unit,
) {
    val palette = ShinTheme.palette
    val isLive = pollerState == HostMonitorPollerState.Running
    val statusHeadline = if (copied) {
        stringResource(ShinStrings.SettingsSshKeysCopied.resourceId)
    } else {
        snapshot.uptimeSeconds?.let { sec ->
            FilesGitLabels.monitorOnlineUptime(formatUptime(sec))
        } ?: FilesGitLabels.MONITOR_ONLINE
    }
    val detailsParts = buildList {
        if (snapshot.platformDescription.isNotBlank()) add(snapshot.platformDescription)
        if (snapshot.cores > 0) add(stringResource(ShinStrings.MonitorCoresCount.resourceId, snapshot.cores))
    }.joinToString(" · ")

    val shape = RoundedCornerShape(ShinRadius.groupedCard.dp)
    val borderMod = if (ShinTheme.dark) Modifier else Modifier.border(0.5.dp, Color(palette.hairline), shape)

    Column(
        modifier = Modifier
            .fillMaxWidth()
            .clip(shape)
            .background(Color(palette.groupedCard))
            .then(borderMod)
            .clickable(
                interactionSource = remember { MutableInteractionSource() },
                indication = NoRippleIndication(Color(palette.text)),
                role = Role.Button,
                onClick = onCopyAddress,
            )
            .padding(ShinSpacing.lg.dp)
            .testTag("monitor-identity-card"),
        verticalArrangement = Arrangement.spacedBy(8.dp),
    ) {
        Row(
            modifier = Modifier.fillMaxWidth(),
            horizontalArrangement = Arrangement.spacedBy(8.dp),
            verticalAlignment = Alignment.CenterVertically,
        ) {
            ShinStatusDot(
                tone = if (isLive) ShinStatusTone.Live else ShinStatusTone.Neutral,
                size = 8.dp,
            )
            Text(
                text = statusHeadline,
                color = Color(palette.text),
                style = ShinTheme.typography.headline,
                maxLines = 1,
                overflow = TextOverflow.Ellipsis,
                modifier = Modifier.weight(1f),
            )
        }
        if (detailsParts.isNotEmpty()) {
            Text(
                text = detailsParts,
                color = Color(palette.secondary),
                style = ShinTheme.typography.monoMeta,
                maxLines = 2,
                overflow = TextOverflow.Ellipsis,
            )
        }
    }
}

@Composable
private fun CpuBentoCard(
    cpuPercent: Double?,
    load: HostMonitorLoad?,
    samples: List<Double>,
    modifier: Modifier = Modifier,
) {
    val palette = ShinTheme.palette
    val pct = cpuPercent?.coerceIn(0.0, 100.0)
    val valueText = pct?.let { "${it.roundToInt()}%" } ?: "--"
    val fraction = ((pct ?: 0.0) / 100.0).toFloat().coerceIn(0f, 1f)
    val ink = usageSeverityColor(pct, high = 75.0, critical = 90.0)
    val cpuLabel = FilesGitLabels.MONITOR_CPU

    BentoMetricCard(modifier = modifier) {
        Row(
            modifier = Modifier.fillMaxWidth(),
            horizontalArrangement = Arrangement.spacedBy(6.dp),
            verticalAlignment = Alignment.Bottom,
        ) {
            Text(
                text = cpuLabel,
                color = Color(palette.secondary),
                style = ShinTheme.typography.footnote.copy(fontSize = 13.5.sp),
                maxLines = 1,
                overflow = TextOverflow.Ellipsis,
                modifier = Modifier.weight(1f),
            )
            Text(
                text = valueText,
                color = ink,
                style = ShinTheme.typography.title2.copy(
                    fontWeight = FontWeight.Bold,
                    fontFeatureSettings = "tnum",
                ),
                maxLines = 1,
            )
        }
        if (samples.isNotEmpty()) {
            HostMonitorSparkline(
                samples = samples,
                fixedMax = 100.0,
                height = 30.dp,
                lineColor = ink,
                modifier = Modifier.testTag("monitor-cpu-sparkline"),
            )
        } else {
            FilesGitProgressBar(fraction = fraction, heightDp = 6, fillColor = ink)
        }
        load?.let { l ->
            val loadStr = String.format(Locale.US, "%.2f · %.2f · %.2f", l.one, l.five, l.fifteen)
            val loadText = FilesGitLabels.monitorLoad(loadStr)
            Text(
                text = loadText,
                color = Color(palette.secondary),
                style = ShinTheme.typography.monoMeta,
                maxLines = 2,
                overflow = TextOverflow.Ellipsis,
            )
        }
    }
}

@Composable
private fun MemoryBentoCard(
    memory: HostMonitorMemory?,
    modifier: Modifier = Modifier,
) {
    val palette = ShinTheme.palette
    val pct = memory?.let { it.usedFraction * 100.0 }
    val valueText = pct?.let { "${it.roundToInt()}%" } ?: "--"
    val ink = usageSeverityColor(pct, high = 75.0, critical = 90.0)
    val memLabel = FilesGitLabels.MONITOR_MEMORY

    BentoMetricCard(modifier = modifier) {
        Row(
            modifier = Modifier.fillMaxWidth(),
            horizontalArrangement = Arrangement.spacedBy(6.dp),
            verticalAlignment = Alignment.Bottom,
        ) {
            Text(
                text = memLabel,
                color = Color(palette.secondary),
                style = ShinTheme.typography.footnote.copy(fontSize = 13.5.sp),
                maxLines = 1,
                overflow = TextOverflow.Ellipsis,
                modifier = Modifier.weight(1f),
            )
            Text(
                text = valueText,
                color = ink,
                style = ShinTheme.typography.title2.copy(
                    fontWeight = FontWeight.Bold,
                    fontFeatureSettings = "tnum",
                ),
                maxLines = 1,
            )
        }
        if (memory != null) {
            FilesGitProgressBar(fraction = memory.usedFraction.toFloat(), heightDp = 6, fillColor = ink)
            val swapTotal = memory.swapTotalBytes ?: 0L
            val swapUsed = memory.swapUsedBytes ?: 0L
            val baseUsage = "${RemotePath.formatByteSize(memory.usedBytes)} / ${RemotePath.formatByteSize(memory.totalBytes)}"
            val detail = if (swapTotal > 0L) {
                val swVal = if (swapUsed == 0L) "0" else RemotePath.formatByteSize(swapUsed)
                "$baseUsage · ${FilesGitLabels.MONITOR_SWAP_SHORT} $swVal"
            } else {
                baseUsage
            }
            Text(
                text = detail,
                color = Color(palette.secondary),
                style = ShinTheme.typography.monoMeta,
                maxLines = 2,
                overflow = TextOverflow.Ellipsis,
            )
        } else {
            FilesGitProgressBar(fraction = 0f, heightDp = 6)
        }
    }
}

@Composable
private fun NetworkBentoCard(
    network: HostMonitorNetwork,
    modifier: Modifier = Modifier,
) {
    val palette = ShinTheme.palette
    val rxLine = "↓ ${formatThroughput(network.rxBytesPerSecond)}"
    val txLine = "↑ ${formatThroughput(network.txBytesPerSecond)}"
    val netLabel = FilesGitLabels.MONITOR_NETWORK

    BentoMetricCard(modifier = modifier) {
        Row(
            modifier = Modifier.fillMaxWidth(),
            horizontalArrangement = Arrangement.spacedBy(6.dp),
            verticalAlignment = Alignment.CenterVertically,
        ) {
            Text(
                text = netLabel,
                color = Color(palette.secondary),
                style = ShinTheme.typography.footnote.copy(fontSize = 13.5.sp),
                maxLines = 1,
                overflow = TextOverflow.Ellipsis,
                modifier = Modifier.weight(1f),
            )
            network.interfaceName?.let { iface ->
                Text(
                    text = iface,
                    color = Color(palette.text),
                    style = ShinTheme.typography.monoMeta.copy(fontWeight = FontWeight.Medium),
                    maxLines = 1,
                )
            }
        }
        Column(verticalArrangement = Arrangement.spacedBy(4.dp)) {
            Text(
                text = rxLine,
                color = Color(palette.secondary),
                style = ShinTheme.typography.monoMeta.copy(fontSize = 13.sp),
                maxLines = 1,
            )
            Text(
                text = txLine,
                color = Color(palette.secondary),
                style = ShinTheme.typography.monoMeta.copy(fontSize = 13.sp),
                maxLines = 1,
            )
        }
    }
}

@Composable
private fun DiskBentoCard(
    disks: List<HostMonitorDisk>,
    modifier: Modifier = Modifier,
) {
    val palette = ShinTheme.palette
    val primary = disks.firstOrNull()
    val pct = primary?.let { it.usedFraction * 100.0 }
    val valueText = pct?.let { "${it.roundToInt()}%" } ?: "--"
    val ink = usageSeverityColor(pct, high = 85.0, critical = 95.0)
    val titleText = if (primary != null) {
        "${FilesGitLabels.MONITOR_DISK} · ${primary.mount}"
    } else {
        FilesGitLabels.MONITOR_DISK
    }

    BentoMetricCard(modifier = modifier) {
        Row(
            modifier = Modifier.fillMaxWidth(),
            horizontalArrangement = Arrangement.spacedBy(6.dp),
            verticalAlignment = Alignment.Bottom,
        ) {
            Text(
                text = titleText,
                color = Color(palette.secondary),
                style = ShinTheme.typography.footnote.copy(fontSize = 13.5.sp),
                maxLines = 1,
                overflow = TextOverflow.Ellipsis,
                modifier = Modifier.weight(1f),
            )
            Text(
                text = valueText,
                color = ink,
                style = ShinTheme.typography.title2.copy(
                    fontWeight = FontWeight.Bold,
                    fontFeatureSettings = "tnum",
                ),
                maxLines = 1,
            )
        }
        if (primary != null) {
            FilesGitProgressBar(fraction = primary.usedFraction.toFloat(), heightDp = 6, fillColor = ink)
            val detail = "${RemotePath.formatByteSize(primary.usedBytes)} / ${RemotePath.formatByteSize(primary.totalBytes)} (${RemotePath.formatByteSize(primary.availableBytes)} free)"
            Text(
                text = detail,
                color = Color(palette.secondary),
                style = ShinTheme.typography.monoMeta,
                maxLines = 3,
                overflow = TextOverflow.Ellipsis,
            )
            disks.drop(1).take(1).forEach { secondary ->
                val secPct = (secondary.usedFraction * 100.0).roundToInt()
                val secLine = "${secondary.mount} · $secPct% of ${RemotePath.formatByteSize(secondary.totalBytes)}"
                Text(
                    text = secLine,
                    color = Color(palette.secondary),
                    style = ShinTheme.typography.monoMeta,
                    maxLines = 2,
                    overflow = TextOverflow.Ellipsis,
                )
            }
        } else {
            FilesGitProgressBar(fraction = 0f, heightDp = 6)
        }
    }
}

@Composable
private fun ProcessesSection(
    processes: List<HostMonitorProcess>,
    sort: HostMonitorProcessSort,
    onSelectSort: (HostMonitorProcessSort) -> Unit,
    onOpenTopInTerminal: () -> Unit,
    modifier: Modifier = Modifier,
) {
    val palette = ShinTheme.palette
    val topProcessesLabel = FilesGitLabels.MONITOR_TOP_PROCESSES
    val openTopLabel = FilesGitLabels.MONITOR_OPEN_TOP_IN_TERMINAL

    Column(
        modifier = modifier.fillMaxWidth(),
        verticalArrangement = Arrangement.spacedBy(10.dp),
    ) {
        Row(
            modifier = Modifier
                .fillMaxWidth()
                .padding(horizontal = 4.dp),
            horizontalArrangement = Arrangement.SpaceBetween,
            verticalAlignment = Alignment.CenterVertically,
        ) {
            Text(
                text = topProcessesLabel,
                color = Color(palette.secondary),
                style = ShinTheme.typography.subheadline,
                modifier = Modifier.weight(1f),
            )
            FilesGitSegmentedBar(
                options = listOf(
                    HostMonitorProcessSort.CPU to stringResource(ShinStrings.MonitorSortCpu.resourceId),
                    HostMonitorProcessSort.MEMORY to stringResource(ShinStrings.MonitorSortMemory.resourceId),
                ),
                selected = sort,
                onSelect = onSelectSort,
                tagFor = {
                    if (it == HostMonitorProcessSort.CPU) "monitor-sort-cpu" else "monitor-sort-memory"
                },
                modifier = Modifier.width(168.dp),
            )
        }

        ShinGroupedSection(showBorder = !ShinTheme.dark) {
            // Strictly read-only process rows (ZERO trash/kill buttons — matches iOS HostMonitorProcessRow)
            processes.forEach { proc ->
                val cpuText = proc.cpuPercent?.let { String.format(Locale.US, "%.1f%%", it) } ?: "--"
                val rssText = RemotePath.formatByteSize(proc.residentBytes)
                val subLine = "PID ${proc.pid} · ${proc.user}"

                Row(
                    modifier = Modifier
                        .fillMaxWidth()
                        .padding(horizontal = ShinSpacing.lg.dp, vertical = 12.dp)
                        .testTag("monitor-process-row-${proc.pid}"),
                    horizontalArrangement = Arrangement.spacedBy(10.dp),
                    verticalAlignment = Alignment.CenterVertically,
                ) {
                    Column(
                        modifier = Modifier.weight(1f),
                        verticalArrangement = Arrangement.spacedBy(3.dp),
                    ) {
                        Text(
                            text = proc.command,
                            color = Color(palette.text),
                            style = ShinTheme.typography.headline,
                            maxLines = 1,
                            overflow = TextOverflow.Ellipsis,
                        )
                        Text(
                            text = subLine,
                            color = Color(palette.secondary),
                            style = ShinTheme.typography.monoMeta,
                            maxLines = 1,
                            overflow = TextOverflow.Ellipsis,
                        )
                    }

                    Text(
                        text = cpuText,
                        color = Color(palette.text),
                        style = ShinTheme.typography.subheadline.copy(
                            fontWeight = FontWeight.Normal,
                            fontFeatureSettings = "tnum",
                        ),
                        textAlign = TextAlign.End,
                        maxLines = 1,
                    )

                    Text(
                        text = rssText,
                        color = Color(palette.secondary),
                        style = ShinTheme.typography.subheadline.copy(
                            fontFeatureSettings = "tnum",
                        ),
                        textAlign = TextAlign.End,
                        maxLines = 1,
                        modifier = Modifier.width(74.dp),
                    )
                }

                ShinHairline(startIndent = ShinSpacing.lg.dp)
            }

            // Footer row inside Top Processes card matching settings-host-monitor.png
            Row(
                modifier = Modifier
                    .fillMaxWidth()
                    .defaultMinSize(minHeight = 52.dp)
                    .clickable(
                        interactionSource = remember { MutableInteractionSource() },
                        indication = NoRippleIndication(Color(palette.text)),
                        role = Role.Button,
                        onClick = onOpenTopInTerminal,
                    )
                    .padding(horizontal = ShinSpacing.lg.dp, vertical = 12.dp)
                    .testTag("monitor-open-top-row"),
                horizontalArrangement = Arrangement.spacedBy(12.dp),
                verticalAlignment = Alignment.CenterVertically,
            ) {
                ShinIcon(
                    imageVector = ShinIcons.Terminal,
                    contentDescription = null,
                    tint = Color(palette.secondary),
                    size = 19.dp,
                )
                Text(
                    text = openTopLabel,
                    color = Color(palette.text),
                    style = ShinTheme.typography.rowTitle,
                    maxLines = 1,
                    overflow = TextOverflow.Ellipsis,
                    modifier = Modifier.weight(1f),
                )
                ShinIcon(
                    imageVector = ShinIcons.ChevronRight,
                    contentDescription = null,
                    tint = Color(palette.tertiary),
                    size = 15.dp,
                )
            }
        }
    }
}

@Composable
private fun usageSeverityColor(percent: Double?, high: Double, critical: Double): Color {
    val palette = ShinTheme.palette
    val value = percent ?: return Color(palette.text)
    return when {
        value >= critical -> Color(palette.danger)
        value >= high -> Color(palette.warning)
        else -> Color(palette.text)
    }
}

internal fun formatUptime(seconds: Double): String {
    val total = seconds.roundToLong().coerceAtLeast(0L)
    val days = total / 86_400L
    val hours = (total % 86_400L) / 3_600L
    val minutes = (total % 3_600L) / 60L
    return when {
        days > 0L -> String.format(Locale.US, "%dd %02d:%02d", days, hours, minutes)
        hours > 0L -> String.format(Locale.US, "%dh %02dm", hours, minutes)
        else -> "${minutes}m"
    }
}

internal fun formatThroughput(bytesPerSecond: Double?): String {
    if (bytesPerSecond == null || !bytesPerSecond.isFinite() || bytesPerSecond < 0.0) return "--"
    return when {
        bytesPerSecond >= 1_000_000_000.0 -> String.format(Locale.US, "%.1f GB/s", bytesPerSecond / 1_000_000_000.0)
        bytesPerSecond >= 1_000_000.0 -> String.format(Locale.US, "%.1f MB/s", bytesPerSecond / 1_000_000.0)
        bytesPerSecond >= 1_000.0 -> String.format(Locale.US, "%.1f KB/s", bytesPerSecond / 1_000.0)
        else -> "${bytesPerSecond.roundToInt()} B/s"
    }
}
