package net.potafree.shinphony.feature.filesgit

import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.clickable
import androidx.compose.foundation.interaction.MutableInteractionSource
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.defaultMinSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.remember
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import net.potafree.shinphony.design.ShinRadius
import net.potafree.shinphony.design.ShinSpacing
import net.potafree.shinphony.design.compose.NoRippleIndication
import net.potafree.shinphony.design.compose.ShinActionPill
import net.potafree.shinphony.design.compose.ShinBadge
import net.potafree.shinphony.design.compose.ShinBadgeTone
import net.potafree.shinphony.design.compose.ShinHairline
import net.potafree.shinphony.design.compose.ShinIcon
import net.potafree.shinphony.design.compose.ShinIcons
import net.potafree.shinphony.design.compose.ShinStatusDot
import net.potafree.shinphony.design.compose.ShinStatusTone
import net.potafree.shinphony.design.compose.ShinTheme
import net.potafree.shinphony.l10n.ShinStrings

enum class HelperTreeNodeStatus {
    WORKING,
    NEEDS_YOU,
    IDLE,
    DONE,
    ERROR,
}

data class HelperTreeNodeUi(
    val id: String,
    val title: String,
    val status: HelperTreeNodeStatus,
    val summary: String? = null,
    val isCurrent: Boolean = false,
)

data class HelperTreePeekState(
    val parentId: String,
    val parentTitle: String,
    val currentNodeId: String,
    val helpers: List<HelperTreeNodeUi> = emptyList(),
    val isExpanded: Boolean = false,
) {
    val workingCount: Int
        get() = helpers.count { it.status == HelperTreeNodeStatus.WORKING }

    val totalHelpers: Int
        get() = helpers.size

    val isViewingHelper: Boolean
        get() = currentNodeId != parentId
}

/**
 * Monochrome Herdr Helper Tree Peek & `[↩ Parent]` quick-return bar.
 * Immutable UI models with zero `:core:models` dependency.
 */
@Composable
fun HelperTreePeekBar(
    state: HelperTreePeekState,
    onBackToParent: () -> Unit,
    onToggleExpanded: () -> Unit,
    onSelectParent: () -> Unit,
    onSelectHelper: (String) -> Unit,
    modifier: Modifier = Modifier,
) {
    val palette = ShinTheme.palette
    val shape = RoundedCornerShape(ShinRadius.groupedCard.dp)

    Column(
        modifier = modifier
            .fillMaxWidth()
            .clip(shape)
            .background(Color(palette.groupedCard))
            .border(0.5.dp, Color(palette.hairline), shape)
            .padding(horizontal = ShinSpacing.md.dp, vertical = ShinSpacing.sm.dp)
            .testTag("helper-tree-peek"),
        verticalArrangement = Arrangement.spacedBy(ShinSpacing.sm.dp),
    ) {
        Row(
            modifier = Modifier.fillMaxWidth(),
            horizontalArrangement = Arrangement.spacedBy(ShinSpacing.sm.dp),
            verticalAlignment = Alignment.CenterVertically,
        ) {
            if (state.isViewingHelper) {
                HelperBackToParentPill(
                    parentTitle = state.parentTitle,
                    onClick = onBackToParent,
                )
            } else {
                Text(
                    text = state.parentTitle,
                    color = Color(palette.text),
                    style = ShinTheme.typography.headline,
                    maxLines = 1,
                    overflow = TextOverflow.Ellipsis,
                    modifier = Modifier.weight(1f),
                )
            }

            if (state.isViewingHelper) {
                Box(modifier = Modifier.weight(1f))
            }

            val badgeText = if (state.workingCount > 0) {
                stringResource(ShinStrings.HelperWorkingCount.resourceId, state.workingCount)
            } else {
                stringResource(ShinStrings.HelperCount.resourceId, state.totalHelpers)
            }
            ShinBadge(
                text = badgeText,
                tone = ShinBadgeTone.Neutral,
                leadingDot = state.workingCount > 0,
                modifier = Modifier.testTag("helper-working-badge"),
            )

            val toggleLabel = if (state.isExpanded) {
                stringResource(ShinStrings.HelperCollapse.resourceId)
            } else {
                stringResource(ShinStrings.HelperExpand.resourceId)
            }
            ShinActionPill(
                label = toggleLabel,
                icon = if (state.isExpanded) ShinIcons.ChevronDown else ShinIcons.ChevronUpDown,
                onClick = onToggleExpanded,
                modifier = Modifier.testTag("helper-tree-toggle"),
            )
        }

        if (state.isExpanded) {
            ShinHairline()
            Column(
                modifier = Modifier
                    .fillMaxWidth()
                    .testTag("helper-tree-list"),
                verticalArrangement = Arrangement.spacedBy(2.dp),
            ) {
                HelperTreeRow(
                    title = state.parentTitle,
                    summary = null,
                    status = HelperTreeNodeStatus.IDLE,
                    isCurrent = state.currentNodeId == state.parentId,
                    indented = false,
                    onClick = onSelectParent,
                    testTag = "helper-tree-parent-row",
                )
                for (helper in state.helpers) {
                    HelperTreeRow(
                        title = helper.title,
                        summary = helper.summary,
                        status = helper.status,
                        isCurrent = helper.isCurrent || helper.id == state.currentNodeId,
                        indented = true,
                        onClick = { onSelectHelper(helper.id) },
                        testTag = "helper-tree-node-${helper.id}",
                    )
                }
            }
        }
    }
}

@Composable
private fun HelperBackToParentPill(
    parentTitle: String,
    onClick: () -> Unit,
) {
    val palette = ShinTheme.palette
    Row(
        modifier = Modifier
            .defaultMinSize(minHeight = 40.dp)
            .clip(CircleShape)
            .background(Color(palette.pillBackground))
            .border(0.5.dp, Color(palette.hairline), CircleShape)
            .clickable(
                interactionSource = remember { MutableInteractionSource() },
                indication = NoRippleIndication(Color(palette.text)),
                role = Role.Button,
                onClick = onClick,
            )
            .padding(horizontal = 10.dp, vertical = 6.dp)
            .testTag("helper-back-to-parent"),
        horizontalArrangement = Arrangement.spacedBy(5.dp),
        verticalAlignment = Alignment.CenterVertically,
    ) {
        ShinIcon(
            imageVector = ShinIcons.Back,
            contentDescription = null,
            tint = Color(palette.text),
            size = 14.dp,
        )
        Text(
            text = stringResource(ShinStrings.HelperBackToParent.resourceId),
            color = Color(palette.text),
            style = ShinTheme.typography.footnote.copy(fontWeight = FontWeight.SemiBold),
            maxLines = 1,
        )
        if (parentTitle.isNotBlank()) {
            Text(
                text = parentTitle,
                color = Color(palette.secondary),
                style = ShinTheme.typography.caption,
                maxLines = 1,
                overflow = TextOverflow.Ellipsis,
            )
        }
    }
}

@Composable
private fun HelperTreeRow(
    title: String,
    summary: String?,
    status: HelperTreeNodeStatus,
    isCurrent: Boolean,
    indented: Boolean,
    onClick: () -> Unit,
    testTag: String,
) {
    val palette = ShinTheme.palette
    val tone = when (status) {
        HelperTreeNodeStatus.WORKING -> ShinStatusTone.Neutral
        HelperTreeNodeStatus.NEEDS_YOU -> ShinStatusTone.NeedsYou
        HelperTreeNodeStatus.DONE -> ShinStatusTone.Live
        HelperTreeNodeStatus.ERROR -> ShinStatusTone.Danger
        HelperTreeNodeStatus.IDLE -> ShinStatusTone.Idle
    }
    val rowBg = if (isCurrent) Color(palette.pillBackground) else Color.Transparent

    Row(
        modifier = Modifier
            .fillMaxWidth()
            .defaultMinSize(minHeight = 44.dp)
            .clip(RoundedCornerShape(10.dp))
            .background(rowBg)
            .clickable(
                interactionSource = remember { MutableInteractionSource() },
                indication = NoRippleIndication(Color(palette.text)),
                role = Role.Button,
                onClick = onClick,
            )
            .padding(
                start = if (indented) 14.dp else 8.dp,
                end = 8.dp,
                top = 6.dp,
                bottom = 6.dp,
            )
            .testTag(testTag),
        horizontalArrangement = Arrangement.spacedBy(8.dp),
        verticalAlignment = Alignment.CenterVertically,
    ) {
        if (indented) {
            Box(
                modifier = Modifier
                    .width(1.dp)
                    .height(14.dp)
                    .background(Color(palette.hairline)),
            )
        }
        ShinStatusDot(tone = tone, size = 7.dp)
        Column(modifier = Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(1.dp)) {
            Text(
                text = title,
                color = Color(palette.text),
                style = ShinTheme.typography.rowTitle.copy(
                    fontWeight = if (isCurrent) FontWeight.SemiBold else FontWeight.Normal,
                ),
                maxLines = 1,
                overflow = TextOverflow.Ellipsis,
            )
            if (!summary.isNullOrBlank()) {
                Text(
                    text = summary,
                    color = Color(palette.secondary),
                    style = ShinTheme.typography.rowSubtitle,
                    maxLines = 1,
                    overflow = TextOverflow.Ellipsis,
                )
            }
        }
    }
}
