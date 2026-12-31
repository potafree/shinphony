package net.potafree.shinphony.feature.filesgit

import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.clickable
import androidx.compose.foundation.gestures.detectHorizontalDragGestures
import androidx.compose.foundation.interaction.MutableInteractionSource
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.ColumnScope
import androidx.compose.foundation.layout.IntrinsicSize
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.defaultMinSize
import androidx.compose.foundation.layout.fillMaxHeight
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.offset
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.widthIn
import androidx.compose.foundation.selection.selectable
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material3.DropdownMenu
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableFloatStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.RectangleShape
import androidx.compose.ui.graphics.Shape
import androidx.compose.ui.graphics.SolidColor
import androidx.compose.ui.graphics.StrokeCap
import androidx.compose.ui.graphics.StrokeJoin
import androidx.compose.ui.graphics.vector.ImageVector
import androidx.compose.ui.graphics.vector.PathBuilder
import androidx.compose.ui.graphics.vector.path
import androidx.compose.ui.input.pointer.pointerInput
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.IntOffset
import androidx.compose.ui.unit.dp
import java.text.SimpleDateFormat
import java.util.Date
import java.util.Locale
import java.util.TimeZone
import kotlin.math.roundToInt
import net.potafree.shinphony.core.files.RemoteEntryKind
import net.potafree.shinphony.core.files.RemoteFileEntry
import net.potafree.shinphony.design.ShinRadius
import net.potafree.shinphony.design.ShinSpacing
import net.potafree.shinphony.design.compose.NoRippleIndication
import net.potafree.shinphony.design.compose.ShinActionPill
import net.potafree.shinphony.design.compose.ShinHairline
import net.potafree.shinphony.design.compose.ShinIcon
import net.potafree.shinphony.design.compose.ShinIconButton
import net.potafree.shinphony.design.compose.ShinIcons
import net.potafree.shinphony.design.compose.ShinTheme
import net.potafree.shinphony.l10n.ShinStrings

/**
 * Wave 8C labels supplementing `:platform:l10n` (kept strictly inside `:feature:files-git`
 * so `:platform:l10n` stays untouched while satisfying `30-l10n-coverage`).
 */
internal object FilesGitLabels {
    const val SELECT_FILE = "Select a file"
    const val SELECT_COMMIT = "Select a commit"
    const val SELECT_CHANGE = "Select a change"
    fun directorySummary(count: Int, folders: Int, path: String): String =
        "$count items · $folders folders, ${count - folders} files · $path"

    const val SORT = "Sort"
    const val SORT_NAME_ASC = "Name (A–Z)"
    const val SORT_NAME_DESC = "Name (Z–A)"
    const val SORT_SIZE_ASC = "Size (smallest first)"
    const val SORT_SIZE_DESC = "Size (largest first)"
    const val SORT_DATE_ASC = "Date (oldest first)"
    const val SORT_DATE_DESC = "Date (newest first)"
    const val SHOW_HIDDEN = "Show hidden"
    const val ADD_ITEM = "Add"
    const val UPLOAD_FROM_FILES = "Upload from Files"
    const val SEARCH_PLACEHOLDER = "Search"
    const val NO_MATCHING_FILES = "No matching files"
    const val COPY_PATH = "Copy path"
    const val RENAME = "Rename"
    const val RENAME_PLACEHOLDER = "New name"

    const val REPOSITORY = "Repository"
    const val REPOSITORY_ACTIONS = "Repository actions"
    const val STAGED = "Staged"
    const val STAGE_ALL = "Stage All"
    const val UNSTAGE_ALL = "Unstage All"
    const val COPY_FILE_DIFF = "Copy file diff"
    const val COPY_HUNK = "Copy hunk"
    const val COPY_HASH = "Copy hash"
    const val MORE_ACTIONS = "More actions"
    const val CLEAR_SEARCH = "Clear search"
    const val CHANGED_FILES_SINGLE = "1 changed file"
    fun changedFilesCount(count: Int): String =
        if (count == 1) CHANGED_FILES_SINGLE else "$count changed files"
    fun commitsLoadedAt(count: Int, root: String): String {
        val noun = if (count == 1) "commit" else "commits"
        return "$count $noun loaded at $root"
    }

    const val MONITOR_ONLINE = "Online"
    const val MONITOR_LIVE_3S = "Live · 3s"
    const val MONITOR_PAUSED = "Paused"
    const val MONITOR_WAITING = "Waiting"
    const val MONITOR_TOP_PROCESSES = "Top Processes"
    const val MONITOR_OPEN_TOP_IN_TERMINAL = "Open top in Terminal"
    const val MONITOR_CPU = "CPU"
    const val MONITOR_MEMORY = "Memory"
    const val MONITOR_NETWORK = "Network"
    const val MONITOR_DISK = "Disk"
    const val MONITOR_SWAP_SHORT = "Sw"
    fun monitorLoad(load: String): String = "Load $load"
    fun monitorOnlineUptime(uptime: String): String = "$MONITOR_ONLINE · up $uptime"
}

/**
 * Monochrome SF-Symbols-proportioned vector icons specific to `:feature:files-git`
 * (`SortArrows` matching `arrow.up.arrow.down`, `Archive` matching `archivebox`).
 */
internal object FilesGitIcons {
    private const val STROKE_WIDTH = 1.75f
    private val STROKE_BRUSH = SolidColor(Color.Black)

    val SortArrows: ImageVector by lazy {
        buildIcon("FilesGit.SortArrows") {
            stroke {
                moveTo(7.5f, 18.5f)
                lineTo(7.5f, 5.5f)
            }
            stroke {
                moveTo(4.25f, 8.75f)
                lineTo(7.5f, 5.5f)
                lineTo(10.75f, 8.75f)
            }
            stroke {
                moveTo(16.5f, 5.5f)
                lineTo(16.5f, 18.5f)
            }
            stroke {
                moveTo(13.25f, 15.25f)
                lineTo(16.5f, 18.5f)
                lineTo(19.75f, 15.25f)
            }
        }
    }

    val Archive: ImageVector by lazy {
        buildIcon("FilesGit.Archive") {
            stroke {
                moveTo(4f, 4.75f)
                lineTo(20f, 4.75f)
                arcTo(1.25f, 1.25f, 0f, false, true, 21.25f, 6f)
                lineTo(21.25f, 8.25f)
                arcTo(1.25f, 1.25f, 0f, false, true, 20f, 9.5f)
                lineTo(4f, 9.5f)
                arcTo(1.25f, 1.25f, 0f, false, true, 2.75f, 8.25f)
                lineTo(2.75f, 6f)
                arcTo(1.25f, 1.25f, 0f, false, true, 4f, 4.75f)
                close()
            }
            stroke {
                moveTo(4.75f, 9.5f)
                lineTo(4.75f, 18f)
                arcTo(1.75f, 1.75f, 0f, false, false, 6.5f, 19.75f)
                lineTo(17.5f, 19.75f)
                arcTo(1.75f, 1.75f, 0f, false, false, 19.25f, 18f)
                lineTo(19.25f, 9.5f)
            }
            stroke {
                moveTo(9.75f, 13.25f)
                lineTo(14.25f, 13.25f)
            }
        }
    }

    private fun buildIcon(name: String, block: ImageVector.Builder.() -> Unit): ImageVector =
        ImageVector.Builder(
            name = name,
            defaultWidth = 24.dp,
            defaultHeight = 24.dp,
            viewportWidth = 24f,
            viewportHeight = 24f,
        ).apply(block).build()

    private fun ImageVector.Builder.stroke(block: PathBuilder.() -> Unit) {
        path(
            stroke = STROKE_BRUSH,
            strokeLineWidth = STROKE_WIDTH,
            strokeLineCap = StrokeCap.Round,
            strokeLineJoin = StrokeJoin.Round,
            pathBuilder = block,
        )
    }
}

@Composable
internal fun FilesGitDropdownMenu(
    expanded: Boolean,
    onDismissRequest: () -> Unit,
    modifier: Modifier = Modifier,
    content: @Composable ColumnScope.() -> Unit,
) {
    val palette = ShinTheme.palette
    val shape = RoundedCornerShape(ShinRadius.groupedCard.dp)
    DropdownMenu(
        expanded = expanded,
        onDismissRequest = onDismissRequest,
        shape = shape,
        containerColor = Color(if (ShinTheme.dark) palette.raised else palette.groupedCard),
        tonalElevation = 0.dp,
        shadowElevation = 6.dp,
        border = androidx.compose.foundation.BorderStroke(0.5.dp, Color(palette.border)),
        modifier = modifier.widthIn(min = 196.dp, max = 264.dp),
        content = content,
    )
}

@Composable
internal fun FilesGitMenuSectionTitle(
    title: String,
    modifier: Modifier = Modifier,
) {
    val palette = ShinTheme.palette
    Text(
        text = title,
        color = Color(palette.tertiary),
        style = ShinTheme.typography.footnote.copy(fontWeight = FontWeight.Medium),
        maxLines = 1,
        overflow = TextOverflow.Ellipsis,
        modifier = modifier
            .fillMaxWidth()
            .padding(horizontal = 14.dp, vertical = 6.dp),
    )
}

@Composable
internal fun FilesGitMenuItem(
    label: String,
    onClick: () -> Unit,
    modifier: Modifier = Modifier,
    subtitle: String? = null,
    icon: ImageVector? = null,
    checked: Boolean = false,
    destructive: Boolean = false,
    enabled: Boolean = true,
) {
    val palette = ShinTheme.palette
    val fgColor = when {
        !enabled -> Color(palette.tertiary)
        destructive -> Color(palette.danger)
        else -> Color(palette.text)
    }
    val iconColor = when {
        !enabled -> Color(palette.tertiary)
        destructive -> Color(palette.danger)
        else -> Color(palette.secondary)
    }
    Row(
        modifier = modifier
            .fillMaxWidth()
            .defaultMinSize(minHeight = 44.dp)
            .clickable(
                enabled = enabled,
                interactionSource = remember { MutableInteractionSource() },
                indication = NoRippleIndication(fgColor),
                role = Role.Button,
                onClick = onClick,
            )
            .padding(horizontal = 14.dp, vertical = 10.dp),
        horizontalArrangement = Arrangement.spacedBy(10.dp),
        verticalAlignment = Alignment.CenterVertically,
    ) {
        if (icon != null) {
            ShinIcon(
                imageVector = icon,
                contentDescription = null,
                tint = iconColor,
                size = 16.dp,
            )
        }
        Column(
            modifier = Modifier.weight(1f),
            verticalArrangement = Arrangement.spacedBy(2.dp),
        ) {
            Text(
                text = label,
                color = fgColor,
                style = ShinTheme.typography.rowTitle,
                maxLines = 1,
                overflow = TextOverflow.Ellipsis,
            )
            if (!subtitle.isNullOrBlank()) {
                Text(
                    text = subtitle,
                    color = Color(palette.tertiary),
                    style = ShinTheme.typography.monoMeta,
                    maxLines = 1,
                    overflow = TextOverflow.Ellipsis,
                )
            }
        }
        if (checked) {
            ShinIcon(
                imageVector = ShinIcons.Check,
                contentDescription = null,
                tint = Color(palette.text),
                size = 15.dp,
            )
        }
    }
}

internal data class SwipeActionItem(
    val label: String,
    val backgroundColor: Color,
    val contentColor: Color,
    val testTag: String,
    val onClick: () -> Unit,
)

/**
 * Trailing swipe-to-reveal row matching iOS `UISwipeActionsConfiguration` without
 * introducing timers or competing with vertical `LazyColumn` scrolling.
 */
@Composable
internal fun SwipeToRevealRow(
    actions: List<SwipeActionItem>,
    modifier: Modifier = Modifier,
    enabled: Boolean = true,
    content: @Composable () -> Unit,
) {
    if (actions.isEmpty() || !enabled) {
        Box(modifier = modifier.fillMaxWidth()) { content() }
        return
    }
    val density = LocalDensity.current
    val actionWidthDp = 76.dp
    val maxRevealPx = with(density) { (actionWidthDp * actions.size).toPx() }
    var offsetPx by remember { mutableFloatStateOf(0f) }

    Box(
        modifier = modifier
            .fillMaxWidth()
            .height(IntrinsicSize.Min),
    ) {
        if (offsetPx < -1f) {
            Row(
                modifier = Modifier
                    .align(Alignment.CenterEnd)
                    .fillMaxHeight(),
                verticalAlignment = Alignment.CenterVertically,
            ) {
                actions.forEach { action ->
                    Box(
                        modifier = Modifier
                            .widthIn(min = actionWidthDp)
                            .fillMaxHeight()
                            .background(action.backgroundColor)
                            .clickable(
                                interactionSource = remember { MutableInteractionSource() },
                                indication = NoRippleIndication(action.contentColor),
                                role = Role.Button,
                                onClick = {
                                    offsetPx = 0f
                                    action.onClick()
                                },
                            )
                            .padding(horizontal = 12.dp)
                            .testTag(action.testTag),
                        contentAlignment = Alignment.Center,
                    ) {
                        Text(
                            text = action.label,
                            color = action.contentColor,
                            style = ShinTheme.typography.footnote.copy(fontWeight = FontWeight.SemiBold),
                            maxLines = 1,
                        )
                    }
                }
            }
        }

        Box(
            modifier = Modifier
                .fillMaxWidth()
                .offset { IntOffset(offsetPx.roundToInt(), 0) }
                .pointerInput(maxRevealPx) {
                    detectHorizontalDragGestures(
                        onHorizontalDrag = { _, dragAmount ->
                            offsetPx = (offsetPx + dragAmount).coerceIn(-maxRevealPx, 0f)
                        },
                        onDragEnd = {
                            offsetPx = if (offsetPx < -maxRevealPx * 0.4f) -maxRevealPx else 0f
                        },
                        onDragCancel = {
                            offsetPx = 0f
                        },
                    )
                },
        ) {
            content()
        }
    }
}

@Composable
internal fun FilesGitHairline(
    modifier: Modifier = Modifier,
    startIndent: Dp = 0.dp,
) {
    ShinHairline(
        modifier = modifier,
        startIndent = startIndent,
    )
}

@Composable
internal fun FilesGitActionChip(
    label: String,
    onClick: () -> Unit,
    modifier: Modifier = Modifier,
    icon: ImageVector? = null,
    enabled: Boolean = true,
    selected: Boolean = false,
    destructive: Boolean = false,
    compact: Boolean = false,
    testTag: String? = null,
) {
    val tagMod = if (testTag != null) Modifier.testTag(testTag) else Modifier
    ShinActionPill(
        label = label,
        onClick = onClick,
        icon = icon,
        enabled = enabled,
        selected = selected,
        destructive = destructive,
        modifier = modifier.then(tagMod),
    )
}

@Composable
internal fun FilesGitCloseButton(
    onClick: () -> Unit,
    testTag: String,
    modifier: Modifier = Modifier,
) {
    ShinIconButton(
        icon = ShinIcons.Close,
        contentDescription = stringResource(ShinStrings.TerminalClose.resourceId),
        onClick = onClick,
        elevated = true,
        iconSize = 16.dp,
        modifier = modifier.testTag(testTag),
    )
}

@Composable
internal fun FilesGitProgressBar(
    fraction: Float,
    modifier: Modifier = Modifier,
    heightDp: Int = 6,
    fillColor: Color = Color(ShinTheme.palette.accent),
) {
    val palette = ShinTheme.palette
    val clamped = fraction.coerceIn(0f, 1f)
    val shape = CircleShape
    Box(
        modifier = modifier
            .fillMaxWidth()
            .height(heightDp.dp)
            .clip(shape)
            .background(Color(palette.segmentTrack)),
    ) {
        if (clamped > 0f) {
            Box(
                modifier = Modifier
                    .fillMaxWidth(clamped)
                    .height(heightDp.dp)
                    .clip(shape)
                    .background(fillColor),
            )
        }
    }
}

@Composable
internal fun FilesGitInlineErrorBanner(
    message: String,
    onDismiss: (() -> Unit)? = null,
    testTag: String = "filesgit-error-banner",
    modifier: Modifier = Modifier,
) {
    val palette = ShinTheme.palette
    val danger = Color(palette.danger)
    val shape = RoundedCornerShape(ShinRadius.groupedCard.dp)
    Row(
        modifier = modifier
            .fillMaxWidth()
            .clip(shape)
            .background(Color(palette.groupedCard))
            .border(0.5.dp, danger.copy(alpha = 0.45f), shape)
            .padding(
                start = ShinSpacing.md.dp,
                end = if (onDismiss != null) 4.dp else ShinSpacing.md.dp,
                top = ShinSpacing.sm.dp,
                bottom = ShinSpacing.sm.dp,
            )
            .testTag(testTag),
        horizontalArrangement = Arrangement.spacedBy(ShinSpacing.sm.dp),
        verticalAlignment = Alignment.CenterVertically,
    ) {
        ShinIcon(
            imageVector = ShinIcons.Warning,
            contentDescription = null,
            tint = danger,
            size = 16.dp,
        )
        Text(
            text = message,
            color = danger,
            style = ShinTheme.typography.footnote,
            modifier = Modifier.weight(1f),
            maxLines = 3,
            overflow = TextOverflow.Ellipsis,
        )
        if (onDismiss != null) {
            ShinIconButton(
                icon = ShinIcons.Close,
                contentDescription = stringResource(ShinStrings.TerminalClose.resourceId),
                onClick = onDismiss,
                tint = Color(palette.secondary),
                elevated = false,
                iconSize = 15.dp,
            )
        }
    }
}

@Composable
internal fun FilesGitInlineConfirmBanner(
    promptText: String,
    confirmLabel: String,
    onCancel: () -> Unit,
    onConfirm: () -> Unit,
    bannerTestTag: String,
    confirmTestTag: String,
    cancelTestTag: String,
    modifier: Modifier = Modifier,
) {
    val palette = ShinTheme.palette
    val danger = Color(palette.danger)
    val shape = RoundedCornerShape(ShinRadius.groupedCard.dp)
    Column(
        modifier = modifier
            .fillMaxWidth()
            .clip(shape)
            .background(Color(palette.groupedCard))
            .border(0.5.dp, danger.copy(alpha = 0.45f), shape)
            .padding(ShinSpacing.md.dp)
            .testTag(bannerTestTag),
        verticalArrangement = Arrangement.spacedBy(ShinSpacing.sm.dp),
    ) {
        Row(
            horizontalArrangement = Arrangement.spacedBy(ShinSpacing.sm.dp),
            verticalAlignment = Alignment.CenterVertically,
        ) {
            ShinIcon(
                imageVector = ShinIcons.Warning,
                contentDescription = null,
                tint = danger,
                size = 16.dp,
            )
            Text(
                text = promptText,
                color = Color(palette.text),
                style = ShinTheme.typography.rowTitle,
                maxLines = 2,
                overflow = TextOverflow.Ellipsis,
                modifier = Modifier.weight(1f),
            )
        }
        Row(
            modifier = Modifier.fillMaxWidth(),
            horizontalArrangement = Arrangement.spacedBy(ShinSpacing.sm.dp, Alignment.End),
            verticalAlignment = Alignment.CenterVertically,
        ) {
            ShinActionPill(
                label = stringResource(ShinStrings.TerminalCancel.resourceId),
                onClick = onCancel,
                modifier = Modifier.testTag(cancelTestTag),
            )
            ShinActionPill(
                label = confirmLabel,
                onClick = onConfirm,
                destructive = true,
                modifier = Modifier.testTag(confirmTestTag),
            )
        }
    }
}

/**
 * Pixel-identical to [net.potafree.shinphony.design.compose.ShinSegmentedControl] while supporting
 * per-segment test tags for deterministic Compose UI interaction tests.
 */
@Composable
internal fun <T> FilesGitSegmentedBar(
    options: List<Pair<T, String>>,
    selected: T,
    onSelect: (T) -> Unit,
    tagFor: (T) -> String,
    modifier: Modifier = Modifier,
) {
    val palette = ShinTheme.palette
    val trackShape = CircleShape
    val pillShape = CircleShape
    Row(
        modifier = modifier
            .fillMaxWidth()
            .defaultMinSize(minHeight = 40.dp)
            .clip(trackShape)
            .background(Color(palette.segmentTrack))
            .border(0.5.dp, Color(palette.hairline), trackShape)
            .padding(3.dp),
        horizontalArrangement = Arrangement.spacedBy(2.dp),
        verticalAlignment = Alignment.CenterVertically,
    ) {
        for ((value, label) in options) {
            val isSelected = value == selected
            val fg = if (isSelected) Color(palette.text) else Color(palette.secondary)
            Box(
                modifier = Modifier
                    .weight(1f)
                    .defaultMinSize(minHeight = 34.dp)
                    .clip(pillShape)
                    .then(
                        if (isSelected) {
                            Modifier
                                .background(Color(palette.segmentActive))
                                .border(0.5.dp, Color(palette.hairline), pillShape)
                        } else {
                            Modifier
                        },
                    )
                    .selectable(
                        selected = isSelected,
                        role = Role.Tab,
                        interactionSource = remember { MutableInteractionSource() },
                        indication = NoRippleIndication(Color(palette.text)),
                        onClick = { onSelect(value) },
                    )
                    .padding(horizontal = 10.dp, vertical = 6.dp)
                    .testTag(tagFor(value)),
                contentAlignment = Alignment.Center,
            ) {
                Text(
                    text = label,
                    color = fg,
                    style = ShinTheme.typography.footnote.copy(
                        fontSize = ShinTheme.typography.subheadline.fontSize,
                        fontWeight = if (isSelected) FontWeight.SemiBold else FontWeight.Normal,
                    ),
                    maxLines = 1,
                    overflow = TextOverflow.Ellipsis,
                    textAlign = TextAlign.Center,
                )
            }
        }
    }
}

internal fun groupedItemShape(index: Int, totalCount: Int): Shape {
    val r = ShinRadius.groupedCard.dp
    return when {
        totalCount <= 1 -> RoundedCornerShape(r)
        index == 0 -> RoundedCornerShape(topStart = r, topEnd = r)
        index == totalCount - 1 -> RoundedCornerShape(bottomStart = r, bottomEnd = r)
        else -> RectangleShape
    }
}

internal fun formatEpochUtc(epochSeconds: Long): String? {
    if (epochSeconds <= 0L) return null
    val fmt = SimpleDateFormat("yyyy-MM-dd HH:mm", Locale.US)
    fmt.timeZone = TimeZone.getTimeZone("UTC")
    return fmt.format(Date(epochSeconds * 1000L))
}

internal data class FileIconBadgeSpec(
    val icon: ImageVector,
    val tagKind: String,
)

private val CODE_EXTENSIONS = setOf(
    "kt", "kts", "swift", "ts", "tsx", "js", "jsx", "mjs", "cjs",
    "py", "rs", "go", "sh", "bash", "zsh", "fish",
    "json", "yaml", "yml", "toml", "xml", "gradle", "properties", "xcconfig",
    "c", "h", "cpp", "cc", "hpp", "java", "rb", "php", "css", "scss", "html", "sql",
    "dockerfile", "makefile", "cmake",
)

private val IMAGE_EXTENSIONS = setOf(
    "png", "jpg", "jpeg", "webp", "gif", "svg", "heic", "heif", "bmp", "ico", "tiff",
)

private val ARCHIVE_EXTENSIONS = setOf(
    "zip", "tar", "gz", "tgz", "bz2", "xz", "7z", "rar", "jar", "apk", "aab",
)

internal fun fileIconBadgeSpec(entry: RemoteFileEntry): FileIconBadgeSpec {
    if (entry.kind == RemoteEntryKind.DIRECTORY) {
        return FileIconBadgeSpec(icon = ShinIcons.Folder, tagKind = "folder")
    }
    if (entry.kind == RemoteEntryKind.SYMLINK) {
        return FileIconBadgeSpec(icon = ShinIcons.Link, tagKind = "link")
    }
    val ext = entry.name.substringAfterLast('.', "").lowercase(Locale.ROOT)
    return when {
        ext in ARCHIVE_EXTENSIONS -> FileIconBadgeSpec(icon = FilesGitIcons.Archive, tagKind = "archive")
        ext in CODE_EXTENSIONS -> FileIconBadgeSpec(icon = ShinIcons.Code, tagKind = "code")
        ext in IMAGE_EXTENSIONS -> FileIconBadgeSpec(icon = ShinIcons.Image, tagKind = "image")
        else -> FileIconBadgeSpec(icon = ShinIcons.FileText, tagKind = "text")
    }
}
