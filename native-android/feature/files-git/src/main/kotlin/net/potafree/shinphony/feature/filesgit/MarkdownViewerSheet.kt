package net.potafree.shinphony.feature.filesgit

import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.horizontalScroll
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.widthIn
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.WindowInsets
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.verticalScroll
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.platform.LocalClipboardManager
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.text.AnnotatedString
import androidx.compose.ui.text.font.FontFamily
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import net.potafree.shinphony.core.files.RemotePath
import net.potafree.shinphony.core.markdown.MarkdownBlock
import net.potafree.shinphony.core.markdown.MarkdownParser
import net.potafree.shinphony.core.markdown.MermaidDrawList
import net.potafree.shinphony.core.markdown.MermaidLayout
import net.potafree.shinphony.core.markdown.MermaidResult
import net.potafree.shinphony.design.ShinRadius
import net.potafree.shinphony.design.ShinSpacing
import net.potafree.shinphony.design.compose.ShinActionPill
import net.potafree.shinphony.design.compose.ShinEmptyState
import net.potafree.shinphony.design.compose.ShinIconButton
import net.potafree.shinphony.design.compose.ShinIcons
import net.potafree.shinphony.design.compose.ShinTheme
import net.potafree.shinphony.design.compose.ShinTopBar
import net.potafree.shinphony.l10n.ShinStrings

enum class MarkdownViewerMode {
    PREVIEW,
    SOURCE,
}

/**
 * iOS-parity zero-WebView Markdown & Mermaid Viewer sheet (`Box`/`Column`, zero Popup/Dialog).
 * Renders natively via [NativeMarkdownView] + [MermaidDiagramCard] + [MermaidFullscreenSheet],
 * with `ShinTopBar`, Preview / Source segmented control, Copy action, and inline blocked-link disclosure.
 */
@Composable
fun MarkdownViewerSheet(
    title: String,
    markdown: String,
    initialMode: MarkdownViewerMode = MarkdownViewerMode.PREVIEW,
    initialBlockedLink: String? = null,
    onSafeExternalLink: (String) -> Unit = {},
    onEdit: (() -> Unit)? = null,
    fullscreenMermaidSource: String? = null,
    onOpenMermaidFullscreen: ((String) -> Unit)? = null,
    onDismissMermaidFullscreen: (() -> Unit)? = null,
    onDismiss: () -> Unit,
    modifier: Modifier = Modifier,
) {
    val palette = ShinTheme.palette
    val dark = ShinTheme.dark
    @Suppress("DEPRECATION")
    val clipboard = LocalClipboardManager.current

    var mode by remember(markdown, initialMode) { mutableStateOf(initialMode) }
    var blockedLink by remember(initialBlockedLink) { mutableStateOf(initialBlockedLink) }
    var localFullscreenMermaid by remember(markdown) { mutableStateOf<MermaidDrawList?>(null) }

    val hoistedDrawList = remember(fullscreenMermaidSource) {
        fullscreenMermaidSource?.let { src ->
            (MermaidLayout.layout(src) as? MermaidResult.Success)?.drawList
        }
    }
    val activeFullscreen = hoistedDrawList ?: localFullscreenMermaid
    if (activeFullscreen != null) {
        MermaidFullscreenSheet(
            drawList = activeFullscreen,
            onDismiss = {
                if (onDismissMermaidFullscreen != null) {
                    onDismissMermaidFullscreen()
                } else {
                    localFullscreenMermaid = null
                }
            },
            modifier = modifier,
        )
        return
    }

    val parsedDocument = remember(markdown) { MarkdownParser.parse(markdown) }
    val hasMermaid = remember(parsedDocument) {
        parsedDocument.blocks.any { it is MarkdownBlock.CodeBlock && it.isMermaid }
    }

    val headerTitle = title.ifBlank { stringResource(ShinStrings.MarkdownTitle.resourceId) }
    val sizeText = remember(markdown) {
        RemotePath.formatByteSize(markdown.encodeToByteArray().size.toLong())
    }
    val subtitleLine = if (hasMermaid) {
        "${stringResource(ShinStrings.MarkdownMermaidLabel.resourceId)} · $sizeText"
    } else {
        sizeText
    }

    Column(
        modifier = modifier
            .fillMaxSize()
            .background(Color(palette.groupedBackground))
            .testTag("markdown-viewer-sheet"),
    ) {
        ShinTopBar(
            title = headerTitle,
            subtitle = subtitleLine,
            leadingAction = {
                ShinIconButton(
                    icon = ShinIcons.Close,
                    contentDescription = stringResource(ShinStrings.TerminalClose.resourceId),
                    onClick = onDismiss,
                    elevated = true,
                    iconSize = 16.dp,
                    modifier = Modifier.testTag("markdown-viewer-close"),
                )
            },
            trailingActions = {
                ShinIconButton(
                    icon = ShinIcons.Copy,
                    contentDescription = stringResource(ShinStrings.TerminalReadMessageCopy.resourceId),
                    onClick = { clipboard.setText(AnnotatedString(markdown)) },
                    elevated = true,
                    iconSize = 16.dp,
                    modifier = Modifier.testTag("markdown-viewer-copy"),
                )
                if (onEdit != null) {
                    ShinActionPill(
                        label = stringResource(ShinStrings.FilesEditAction.resourceId),
                        icon = ShinIcons.Edit,
                        onClick = onEdit,
                        modifier = Modifier
                            .padding(end = 4.dp)
                            .testTag("markdown-viewer-edit"),
                    )
                }
            },
            showBottomHairline = false,
            containerColor = Color(palette.groupedBackground),
            windowInsets = WindowInsets(0),
            modifier = Modifier.testTag("markdown-top-bar"),
        )

        FilesGitSegmentedBar(
            options = listOf(
                MarkdownViewerMode.PREVIEW to stringResource(ShinStrings.MarkdownModePreview.resourceId),
                MarkdownViewerMode.SOURCE to stringResource(ShinStrings.MarkdownModeSource.resourceId),
            ),
            selected = mode,
            onSelect = { mode = it },
            tagFor = {
                if (it == MarkdownViewerMode.PREVIEW) "markdown-mode-preview" else "markdown-mode-source"
            },
            modifier = Modifier.padding(horizontal = ShinSpacing.lg.dp, vertical = 6.dp),
        )

        blockedLink?.let { url ->
            val notice = stringResource(ShinStrings.MarkdownLinkBlocked.resourceId)
            val detail = if (url.isNotBlank()) "$notice: $url" else notice
            FilesGitInlineErrorBanner(
                message = detail,
                onDismiss = { blockedLink = null },
                testTag = "markdown-blocked-link-banner",
                modifier = Modifier.padding(horizontal = ShinSpacing.lg.dp, vertical = 4.dp),
            )
        }

        val docCardShape = RoundedCornerShape(ShinRadius.groupedCard.dp)
        val docCardBorder = if (dark) Modifier else Modifier.border(0.5.dp, Color(palette.hairline), docCardShape)

        if (markdown.isBlank()) {
            Box(
                modifier = Modifier
                    .fillMaxWidth()
                    .weight(1f),
                contentAlignment = Alignment.Center,
            ) {
                ShinEmptyState(
                    icon = ShinIcons.FileText,
                    title = stringResource(ShinStrings.MarkdownEmpty.resourceId),
                    subtitle = headerTitle,
                    compact = true,
                )
            }
        } else if (mode == MarkdownViewerMode.SOURCE) {
            Box(
                modifier = Modifier
                    .align(Alignment.CenterHorizontally)
                    .widthIn(max = 640.dp)
                    .fillMaxWidth()
                    .weight(1f)
                    .padding(
                        start = ShinSpacing.lg.dp,
                        end = ShinSpacing.lg.dp,
                        top = 4.dp,
                        bottom = ShinSpacing.lg.dp,
                    )
                    .clip(docCardShape)
                    .background(Color(palette.groupedCard))
                    .then(docCardBorder)
                    .verticalScroll(rememberScrollState())
                    .horizontalScroll(rememberScrollState())
                    .padding(ShinSpacing.lg.dp)
                    .testTag("markdown-source-view"),
            ) {
                Text(
                    text = markdown,
                    color = Color(palette.text),
                    style = ShinTheme.typography.monoMeta.copy(
                        fontSize = 12.5.sp,
                        lineHeight = 19.sp,
                        fontFamily = FontFamily.Monospace,
                    ),
                )
            }
        } else {
            Box(
                modifier = Modifier
                    .align(Alignment.CenterHorizontally)
                    .widthIn(max = 640.dp)
                    .fillMaxWidth()
                    .weight(1f)
                    .padding(
                        start = ShinSpacing.lg.dp,
                        end = ShinSpacing.lg.dp,
                        top = 4.dp,
                        bottom = ShinSpacing.lg.dp,
                    )
                    .clip(docCardShape)
                    .background(Color(palette.groupedCard))
                    .then(docCardBorder),
            ) {
                NativeMarkdownView(
                    document = parsedDocument,
                    onSafeExternalLink = onSafeExternalLink,
                    onBlockedLink = { blockedLink = it },
                    onOpenMermaidFullscreen = { source, drawList ->
                        if (onOpenMermaidFullscreen != null) {
                            onOpenMermaidFullscreen(source)
                        } else {
                            localFullscreenMermaid = drawList
                        }
                    },
                    modifier = Modifier.fillMaxSize(),
                )
            }
        }
    }
}
