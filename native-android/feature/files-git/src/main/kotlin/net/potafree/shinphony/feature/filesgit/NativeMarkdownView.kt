package net.potafree.shinphony.feature.filesgit

import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.horizontalScroll
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.IntrinsicSize
import androidx.compose.foundation.layout.PaddingValues
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxHeight
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.layout.widthIn
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.itemsIndexed
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.remember
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.platform.LocalClipboardManager
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.text.AnnotatedString
import androidx.compose.ui.text.LinkAnnotation
import androidx.compose.ui.text.SpanStyle
import androidx.compose.ui.text.TextLinkStyles
import androidx.compose.ui.text.buildAnnotatedString
import androidx.compose.ui.text.font.FontFamily
import androidx.compose.ui.text.font.FontStyle
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.text.style.TextDecoration
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import net.potafree.shinphony.core.markdown.CodeSyntaxHighlighter
import net.potafree.shinphony.core.markdown.MarkdownAlignment
import net.potafree.shinphony.core.markdown.MarkdownBlock
import net.potafree.shinphony.core.markdown.MarkdownCalloutKind
import net.potafree.shinphony.core.markdown.MarkdownDocument
import net.potafree.shinphony.core.markdown.MarkdownInline
import net.potafree.shinphony.core.markdown.MermaidDrawList
import net.potafree.shinphony.core.markdown.SyntaxTokenKind
import net.potafree.shinphony.design.ShinPalette
import net.potafree.shinphony.design.ShinRadius
import net.potafree.shinphony.design.ShinSpacing
import net.potafree.shinphony.design.compose.ShinHairline
import net.potafree.shinphony.design.compose.ShinIcon
import net.potafree.shinphony.design.compose.ShinIconButton
import net.potafree.shinphony.design.compose.ShinIcons
import net.potafree.shinphony.design.compose.ShinTheme
import net.potafree.shinphony.l10n.ShinStrings

/**
 * 100% native zero-WebView Markdown & Mermaid renderer built on Compose [LazyColumn].
 * Matches iOS `MarkdownBlockViews` typography, callouts, GFM tables, code blocks, and Mermaid cards.
 */
@Composable
fun NativeMarkdownView(
    document: MarkdownDocument,
    onSafeExternalLink: (String) -> Unit,
    onBlockedLink: (String) -> Unit,
    onOpenMermaidFullscreen: (String, MermaidDrawList) -> Unit,
    modifier: Modifier = Modifier,
) {
    val palette = ShinTheme.palette
    LazyColumn(
        modifier = modifier
            .fillMaxSize()
            .testTag("markdown-native-view"),
        contentPadding = PaddingValues(ShinSpacing.lg.dp),
        verticalArrangement = Arrangement.spacedBy(ShinSpacing.md.dp),
    ) {
        itemsIndexed(document.blocks) { _, block ->
            MarkdownBlockItem(
                block = block,
                palette = palette,
                onSafeExternalLink = onSafeExternalLink,
                onBlockedLink = onBlockedLink,
                onOpenMermaidFullscreen = onOpenMermaidFullscreen,
            )
        }
    }
}

@Composable
private fun MarkdownBlockItem(
    block: MarkdownBlock,
    palette: ShinPalette,
    onSafeExternalLink: (String) -> Unit,
    onBlockedLink: (String) -> Unit,
    onOpenMermaidFullscreen: (String, MermaidDrawList) -> Unit,
) {
    val dark = ShinTheme.dark
    when (block) {
        is MarkdownBlock.Heading -> {
            val style = when (block.level) {
                1 -> ShinTheme.typography.title1
                2 -> ShinTheme.typography.title2
                3 -> ShinTheme.typography.title3
                4 -> ShinTheme.typography.headline
                5 -> ShinTheme.typography.subheadline.copy(fontWeight = FontWeight.SemiBold)
                else -> ShinTheme.typography.footnote.copy(fontWeight = FontWeight.SemiBold)
            }
            val color = Color(if (block.level >= 6) palette.secondary else palette.text)
            val annotated = remember(block.inlines, palette) {
                buildInlineAnnotatedString(block.inlines, palette, onSafeExternalLink, onBlockedLink)
            }
            Column(verticalArrangement = Arrangement.spacedBy(6.dp)) {
                Text(
                    text = annotated,
                    color = color,
                    style = style,
                )
                if (block.level <= 2) ShinHairline()
            }
        }

        is MarkdownBlock.Paragraph -> {
            val annotated = remember(block.inlines, palette) {
                buildInlineAnnotatedString(block.inlines, palette, onSafeExternalLink, onBlockedLink)
            }
            Text(
                text = annotated,
                color = Color(palette.text),
                style = ShinTheme.typography.body,
            )
        }

        is MarkdownBlock.CodeBlock -> {
            if (block.isMermaid) {
                MermaidDiagramCard(
                    source = block.code,
                    onOpenFullscreen = onOpenMermaidFullscreen,
                )
            } else {
                SyntaxHighlightedCodeBlock(
                    code = block.code,
                    language = block.language,
                    palette = palette,
                )
            }
        }

        is MarkdownBlock.Blockquote -> {
            Row(
                modifier = Modifier
                    .fillMaxWidth()
                    .height(IntrinsicSize.Min)
                    .clip(RoundedCornerShape(10.dp))
                    .background(Color(palette.pillBackground))
                    .padding(horizontal = 12.dp, vertical = 10.dp),
                horizontalArrangement = Arrangement.spacedBy(10.dp),
            ) {
                Box(
                    modifier = Modifier
                        .width(3.dp)
                        .fillMaxHeight()
                        .clip(RoundedCornerShape(2.dp))
                        .background(Color(palette.tertiary)),
                )
                Column(
                    modifier = Modifier.weight(1f),
                    verticalArrangement = Arrangement.spacedBy(6.dp),
                ) {
                    for (inner in block.blocks) {
                        MarkdownBlockItem(inner, palette, onSafeExternalLink, onBlockedLink, onOpenMermaidFullscreen)
                    }
                }
            }
        }

        is MarkdownBlock.Callout -> {
            val (accentColor, icon) = when (block.kind) {
                MarkdownCalloutKind.NOTE -> Color(palette.secondary) to ShinIcons.Info
                MarkdownCalloutKind.TIP -> Color(palette.success) to ShinIcons.Sparkle
                MarkdownCalloutKind.IMPORTANT -> Color(palette.conflict) to ShinIcons.Info
                MarkdownCalloutKind.WARNING -> Color(palette.warning) to ShinIcons.Warning
                MarkdownCalloutKind.CAUTION -> Color(palette.danger) to ShinIcons.Warning
            }
            val surfaceBg = accentColor.copy(alpha = if (dark) 0.11f else 0.07f)
            val badge = block.kind.name
            val shape = RoundedCornerShape(ShinRadius.control.dp)
            Row(
                modifier = Modifier
                    .fillMaxWidth()
                    .height(IntrinsicSize.Min)
                    .clip(shape)
                    .background(surfaceBg)
                    .border(0.5.dp, accentColor.copy(alpha = 0.25f), shape)
                    .padding(ShinSpacing.md.dp),
                horizontalArrangement = Arrangement.spacedBy(10.dp),
            ) {
                Box(
                    modifier = Modifier
                        .width(3.dp)
                        .fillMaxHeight()
                        .clip(RoundedCornerShape(2.dp))
                        .background(accentColor),
                )
                Column(
                    modifier = Modifier.weight(1f),
                    verticalArrangement = Arrangement.spacedBy(6.dp),
                ) {
                    Row(
                        horizontalArrangement = Arrangement.spacedBy(6.dp),
                        verticalAlignment = Alignment.CenterVertically,
                    ) {
                        ShinIcon(
                            imageVector = icon,
                            contentDescription = null,
                            tint = accentColor,
                            size = 14.dp,
                        )
                        Text(
                            text = badge,
                            color = accentColor,
                            style = ShinTheme.typography.badgeLabel,
                        )
                    }
                    for (inner in block.blocks) {
                        MarkdownBlockItem(inner, palette, onSafeExternalLink, onBlockedLink, onOpenMermaidFullscreen)
                    }
                }
            }
        }

        is MarkdownBlock.ListBlock -> {
            Column(verticalArrangement = Arrangement.spacedBy(6.dp)) {
                block.items.forEachIndexed { idx, item ->
                    Row(
                        modifier = Modifier.fillMaxWidth(),
                        horizontalArrangement = Arrangement.spacedBy(10.dp),
                        verticalAlignment = Alignment.Top,
                    ) {
                        val taskChecked = item.taskChecked
                        if (taskChecked != null) {
                            val checkShape = RoundedCornerShape(4.dp)
                            Box(
                                modifier = Modifier
                                    .padding(top = 3.dp)
                                    .size(16.dp)
                                    .clip(checkShape)
                                    .background(if (taskChecked) Color(palette.accent) else Color.Transparent)
                                    .border(
                                        width = 1.dp,
                                        color = Color(if (taskChecked) palette.accent else palette.tertiary),
                                        shape = checkShape,
                                    ),
                                contentAlignment = Alignment.Center,
                            ) {
                                if (taskChecked) {
                                    ShinIcon(
                                        imageVector = ShinIcons.Check,
                                        contentDescription = null,
                                        tint = Color(palette.onAccent),
                                        size = 11.dp,
                                    )
                                }
                            }
                        } else {
                            val marker = if (block.ordered) "${block.start + idx}." else "•"
                            Text(
                                text = marker,
                                color = Color(palette.secondary),
                                style = ShinTheme.typography.body.copy(
                                    fontFamily = if (block.ordered) FontFamily.Monospace else FontFamily.Default,
                                    fontWeight = FontWeight.Medium,
                                ),
                            )
                        }
                        Column(
                            modifier = Modifier.weight(1f),
                            verticalArrangement = Arrangement.spacedBy(4.dp),
                        ) {
                            for (inner in item.blocks) {
                                MarkdownBlockItem(
                                    inner, palette, onSafeExternalLink, onBlockedLink, onOpenMermaidFullscreen,
                                )
                            }
                        }
                    }
                }
            }
        }

        is MarkdownBlock.Table -> {
            MarkdownTableCard(
                table = block,
                palette = palette,
                onSafeExternalLink = onSafeExternalLink,
                onBlockedLink = onBlockedLink,
            )
        }

        MarkdownBlock.ThematicBreak -> {
            ShinHairline(modifier = Modifier.padding(vertical = 4.dp))
        }
    }
}

@Composable
private fun SyntaxHighlightedCodeBlock(
    code: String,
    language: String?,
    palette: ShinPalette,
) {
    @Suppress("DEPRECATION")
    val clipboard = LocalClipboardManager.current
    val shape = RoundedCornerShape(ShinRadius.control.dp)
    val highlighted = remember(code, language, palette) {
        buildSyntaxAnnotatedString(code, language, palette)
    }
    Column(
        modifier = Modifier
            .fillMaxWidth()
            .clip(shape)
            .background(Color(palette.pillBackground))
            .border(0.5.dp, Color(palette.hairline), shape),
    ) {
        val langLabel = language?.trim()?.takeIf { it.isNotEmpty() }?.uppercase()
        Row(
            modifier = Modifier
                .fillMaxWidth()
                .padding(start = ShinSpacing.md.dp, end = 4.dp, top = 4.dp, bottom = 2.dp),
            horizontalArrangement = Arrangement.SpaceBetween,
            verticalAlignment = Alignment.CenterVertically,
        ) {
            Text(
                text = langLabel.orEmpty(),
                color = Color(palette.tertiary),
                style = ShinTheme.typography.monoMeta.copy(fontWeight = FontWeight.SemiBold),
            )
            ShinIconButton(
                icon = ShinIcons.Copy,
                contentDescription = stringResource(ShinStrings.TerminalReadMessageCopy.resourceId),
                onClick = { clipboard.setText(AnnotatedString(code)) },
                tint = Color(palette.secondary),
                elevated = false,
                iconSize = 15.dp,
            )
        }
        ShinHairline()
        Box(
            modifier = Modifier
                .fillMaxWidth()
                .horizontalScroll(rememberScrollState())
                .padding(ShinSpacing.md.dp),
        ) {
            Text(
                text = highlighted,
                style = ShinTheme.typography.monoMeta.copy(
                    fontSize = 12.5.sp,
                    lineHeight = 19.sp,
                    fontFamily = FontFamily.Monospace,
                ),
            )
        }
    }
}

@Composable
private fun MarkdownTableCard(
    table: MarkdownBlock.Table,
    palette: ShinPalette,
    onSafeExternalLink: (String) -> Unit,
    onBlockedLink: (String) -> Unit,
) {
    val shape = RoundedCornerShape(ShinRadius.control.dp)
    val columnCount = table.headers.size.coerceAtLeast(1)
    val useFillWidth = columnCount <= 3
    Column(
        modifier = Modifier
            .fillMaxWidth()
            .clip(shape)
            .background(Color(palette.groupedCard))
            .border(0.5.dp, Color(palette.hairline), shape)
            .then(if (useFillWidth) Modifier else Modifier.horizontalScroll(rememberScrollState())),
    ) {
        Row(
            modifier = Modifier
                .fillMaxWidth()
                .background(Color(palette.pillBackground))
                .padding(vertical = 10.dp, horizontal = 12.dp),
            horizontalArrangement = Arrangement.spacedBy(12.dp),
        ) {
            table.headers.forEachIndexed { idx, cellInlines ->
                val align = tableAlignment(table.alignments.getOrNull(idx))
                val annotated = remember(cellInlines, palette) {
                    buildInlineAnnotatedString(cellInlines, palette, onSafeExternalLink, onBlockedLink)
                }
                Text(
                    text = annotated,
                    color = Color(palette.text),
                    style = ShinTheme.typography.subheadline.copy(
                        fontWeight = FontWeight.SemiBold,
                        textAlign = align,
                    ),
                    modifier = if (useFillWidth) Modifier.weight(1f) else Modifier.widthIn(min = 90.dp, max = 220.dp),
                )
            }
        }
        ShinHairline()
        table.rows.forEachIndexed { rowIdx, row ->
            Row(
                modifier = Modifier
                    .fillMaxWidth()
                    .padding(vertical = 9.dp, horizontal = 12.dp),
                horizontalArrangement = Arrangement.spacedBy(12.dp),
            ) {
                row.forEachIndexed { idx, cellInlines ->
                    val align = tableAlignment(table.alignments.getOrNull(idx))
                    val annotated = remember(cellInlines, palette) {
                        buildInlineAnnotatedString(cellInlines, palette, onSafeExternalLink, onBlockedLink)
                    }
                    Text(
                        text = annotated,
                        color = Color(palette.text),
                        style = ShinTheme.typography.footnote.copy(
                            fontSize = ShinTheme.typography.subheadline.fontSize,
                            textAlign = align,
                        ),
                        modifier = if (useFillWidth) Modifier.weight(1f) else Modifier.widthIn(min = 90.dp, max = 220.dp),
                    )
                }
            }
            if (rowIdx < table.rows.lastIndex) {
                ShinHairline()
            }
        }
    }
}

private fun tableAlignment(alignment: MarkdownAlignment?): TextAlign = when (alignment) {
    MarkdownAlignment.CENTER -> TextAlign.Center
    MarkdownAlignment.RIGHT -> TextAlign.End
    MarkdownAlignment.LEFT, MarkdownAlignment.NONE, null -> TextAlign.Start
}

internal fun buildSyntaxAnnotatedString(
    code: String,
    language: String?,
    palette: ShinPalette,
): AnnotatedString = buildAnnotatedString {
    val tokens = CodeSyntaxHighlighter.tokenize(code, language)
    for (token in tokens) {
        val slice = code.substring(token.start, token.end)
        val style = when (token.kind) {
            SyntaxTokenKind.KEYWORD -> SpanStyle(color = Color(palette.text), fontWeight = FontWeight.SemiBold)
            SyntaxTokenKind.STRING -> SpanStyle(color = Color(palette.secondary))
            SyntaxTokenKind.COMMENT -> SpanStyle(color = Color(palette.tertiary), fontStyle = FontStyle.Italic)
            SyntaxTokenKind.NUMBER -> SpanStyle(color = Color(palette.secondary), fontWeight = FontWeight.Medium)
            SyntaxTokenKind.TYPE -> SpanStyle(color = Color(palette.text), fontWeight = FontWeight.Medium)
            SyntaxTokenKind.PLAIN -> SpanStyle(color = Color(palette.text))
        }
        pushStyle(style)
        append(slice)
        pop()
    }
}

private fun buildInlineAnnotatedString(
    inlines: List<MarkdownInline>,
    palette: ShinPalette,
    onSafeExternalLink: (String) -> Unit,
    onBlockedLink: (String) -> Unit,
): AnnotatedString = buildAnnotatedString {
    fun appendInlines(items: List<MarkdownInline>) {
        for (inline in items) {
            when (inline) {
                is MarkdownInline.Text -> append(inline.text)
                is MarkdownInline.Strong -> {
                    pushStyle(SpanStyle(fontWeight = FontWeight.SemiBold))
                    appendInlines(inline.children)
                    pop()
                }
                is MarkdownInline.Emphasis -> {
                    pushStyle(SpanStyle(fontStyle = FontStyle.Italic))
                    appendInlines(inline.children)
                    pop()
                }
                is MarkdownInline.Strikethrough -> {
                    pushStyle(SpanStyle(textDecoration = TextDecoration.LineThrough, color = Color(palette.secondary)))
                    appendInlines(inline.children)
                    pop()
                }
                is MarkdownInline.Code -> {
                    pushStyle(
                        SpanStyle(
                            fontFamily = FontFamily.Monospace,
                            background = Color(palette.pillBackground),
                            color = Color(palette.text),
                        ),
                    )
                    append(" ")
                    append(inline.code)
                    append(" ")
                    pop()
                }
                is MarkdownInline.Link -> {
                    val dest = inline.destination
                    val linkStyle = TextLinkStyles(
                        style = SpanStyle(
                            color = Color(palette.text),
                            textDecoration = TextDecoration.Underline,
                        ),
                    )
                    pushLink(
                        LinkAnnotation.Clickable(
                            tag = dest,
                            styles = linkStyle,
                            linkInteractionListener = {
                                when (val decision = OfflineMarkdownWebViewSecurity.classifyUrl(dest)) {
                                    is OfflineLinkDecision.SafeExternal -> onSafeExternalLink(decision.url)
                                    is OfflineLinkDecision.Blocked -> onBlockedLink(decision.url)
                                    is OfflineLinkDecision.Fragment -> Unit
                                }
                            },
                        ),
                    )
                    appendInlines(inline.children)
                    pop()
                }
                is MarkdownInline.Image -> {
                    pushStyle(SpanStyle(color = Color(palette.secondary), fontStyle = FontStyle.Italic))
                    append(inline.alt.ifEmpty { inline.source })
                    pop()
                }
                MarkdownInline.SoftBreak -> append(' ')
                MarkdownInline.HardBreak -> append('\n')
            }
        }
    }
    appendInlines(inlines)
}
