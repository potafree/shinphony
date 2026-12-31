package net.potafree.shinphony.feature.filesgit

import androidx.compose.foundation.background
import androidx.compose.foundation.hoverable
import androidx.compose.foundation.interaction.MutableInteractionSource
import androidx.compose.foundation.interaction.collectIsHoveredAsState
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxHeight
import androidx.compose.foundation.layout.width
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberUpdatedState
import androidx.compose.ui.Modifier
import androidx.compose.ui.composed
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.input.pointer.PointerEventPass
import androidx.compose.ui.input.pointer.PointerEventType
import androidx.compose.ui.input.pointer.PointerIcon
import androidx.compose.ui.input.pointer.isSecondaryPressed
import androidx.compose.ui.input.pointer.pointerHoverIcon
import androidx.compose.ui.input.pointer.pointerInput
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.dp
import net.potafree.shinphony.design.compose.ShinTheme

internal fun hasBookHinge(width: Dp, left: Dp, gap: Dp): Boolean =
    left > 0.dp && gap > 0.dp && left + gap < width

internal fun usesTwoPanes(width: Dp, fontScale: Float, book: Boolean): Boolean =
    book || (width >= 700.dp && !(fontScale >= 1.5f && width < 1000.dp))

@Composable
internal fun FilesGitPaneDivider(book: Boolean, gap: Dp) {
    val palette = ShinTheme.palette
    Spacer(
        Modifier.fillMaxHeight()
            .width(if (book) gap else 0.5.dp)
            .background(Color(if (book) palette.sidebar else palette.hairline))
            .testTag("files-git-pane-divider"),
    )
}

/** The same menu state is used by the row's touch long-press and mouse secondary click. */
internal fun Modifier.filesGitPointer(onContextMenu: () -> Unit): Modifier = composed {
    val interaction = remember { MutableInteractionSource() }
    val hovered by interaction.collectIsHoveredAsState()
    val openMenu by rememberUpdatedState(onContextMenu)
    val palette = ShinTheme.palette
    val tint = Color(palette.text).copy(alpha = if (ShinTheme.dark) 0.06f else 0.04f)
    pointerHoverIcon(PointerIcon.Hand)
        .hoverable(interaction)
        .background(if (hovered) tint else Color.Transparent)
        .pointerInput(Unit) {
            awaitPointerEventScope {
                while (true) {
                    val event = awaitPointerEvent(PointerEventPass.Initial)
                    if (event.type == PointerEventType.Press && event.buttons.isSecondaryPressed) {
                        event.changes.forEach { it.consume() }
                        openMenu()
                    }
                }
            }
        }
}
