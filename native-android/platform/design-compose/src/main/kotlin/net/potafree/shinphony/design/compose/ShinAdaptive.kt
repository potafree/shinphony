package net.potafree.shinphony.design.compose

import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.clickable
import androidx.compose.foundation.gestures.detectTapGestures
import androidx.compose.foundation.interaction.MutableInteractionSource
import androidx.compose.foundation.interaction.collectIsHoveredAsState
import androidx.compose.foundation.hoverable
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.BoxScope
import androidx.compose.foundation.layout.BoxWithConstraints
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.ColumnScope
import androidx.compose.foundation.layout.WindowInsets
import androidx.compose.foundation.layout.absolutePadding
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.navigationBars
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.statusBars
import androidx.compose.foundation.layout.widthIn
import androidx.compose.foundation.layout.windowInsetsPadding
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberUpdatedState
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.composed
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.RectangleShape
import androidx.compose.ui.graphics.Shape
import androidx.compose.ui.input.pointer.PointerEventPass
import androidx.compose.ui.input.pointer.PointerEventType
import androidx.compose.ui.input.pointer.PointerIcon
import androidx.compose.ui.input.pointer.isSecondaryPressed
import androidx.compose.ui.input.pointer.pointerHoverIcon
import androidx.compose.ui.input.pointer.pointerInput
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.dp

enum class ShinWindowWidthClass { COMPACT, MEDIUM, EXPANDED }

fun shinWindowWidthClass(widthDp: Dp): ShinWindowWidthClass = when {
    widthDp < 600.dp -> ShinWindowWidthClass.COMPACT
    widthDp < 840.dp -> ShinWindowWidthClass.MEDIUM
    else -> ShinWindowWidthClass.EXPANDED
}

data class ShinHingeInsets(
    val bookHingeLeftDp: Dp = 0.dp,
    val bookHingeWidthDp: Dp = 0.dp,
    val tabletopHingeTopDp: Dp = 0.dp,
    val tabletopHingeHeightDp: Dp = 0.dp,
)

val ShinReadableWidth = 640.dp
val ShinModalMaxWidth = 560.dp

fun shinDashboardColumns(widthDp: Dp, fontScale: Float): Int {
    val accessibility = fontScale >= 1.5f
    val stride = if (accessibility) 332f else 208f
    return ((widthDp.value + 12f) / stride).toInt().coerceIn(1, if (accessibility) 3 else 5)
}

/** Restrict content to one physical pane when a separating vertical hinge is present. */
@Composable
fun ShinBookPane(
    modifier: Modifier = Modifier,
    bookHingeLeftDp: Dp = 0.dp,
    bookHingeWidthDp: Dp = 0.dp,
    contentAlignment: Alignment = Alignment.Center,
    content: @Composable BoxScope.() -> Unit,
) {
    BoxWithConstraints(modifier = modifier.fillMaxSize()) {
        val hingeRight = bookHingeLeftDp + bookHingeWidthDp
        val hasHinge = bookHingeLeftDp > 0.dp && bookHingeWidthDp >= 0.dp && hingeRight < maxWidth
        val useLeft = bookHingeLeftDp >= maxWidth - hingeRight
        val clearance = when {
            !hasHinge -> Modifier
            useLeft -> Modifier.absolutePadding(right = maxWidth - bookHingeLeftDp)
            else -> Modifier.absolutePadding(left = hingeRight)
        }
        Box(Modifier.fillMaxSize().then(clearance), contentAlignment = contentAlignment, content = content)
    }
}

/** A single in-window surface, with a compact sheet and a wide floating-card presentation. */
@Composable
fun ShinAdaptiveModalCard(
    maxWidth: Dp = ShinModalMaxWidth,
    cornerRadius: Dp = 20.dp,
    bookHingeLeftDp: Dp = 0.dp,
    bookHingeWidthDp: Dp = 0.dp,
    onDismiss: () -> Unit,
    modifier: Modifier = Modifier,
    cardModifier: Modifier = Modifier,
    maxHeight: Dp = Dp.Unspecified,
    showScrim: Boolean = true,
    content: @Composable ColumnScope.() -> Unit,
) {
    val palette = ShinTheme.palette
    val dark = ShinTheme.dark
    val modalWidth = maxWidth
    BoxWithConstraints(modifier.fillMaxSize()) {
        val wide = shinWindowWidthClass(this.maxWidth) != ShinWindowWidthClass.COMPACT
        val shape = if (wide) RoundedCornerShape(cornerRadius)
            else RoundedCornerShape(topStart = cornerRadius, topEnd = cornerRadius)
        if (showScrim) {
            Box(
                Modifier.fillMaxSize()
                    .background(Color.Black.copy(alpha = if (dark) 0.58f else 0.30f))
                    .clickable(remember { MutableInteractionSource() }, indication = null, onClick = onDismiss),
            )
        }
        ShinBookPane(
            bookHingeLeftDp = bookHingeLeftDp,
            bookHingeWidthDp = bookHingeWidthDp,
            contentAlignment = if (wide) Alignment.Center else Alignment.BottomCenter,
        ) {
            val margins = if (wide) Modifier.padding(16.dp) else Modifier
            val width = if (wide) Modifier.widthIn(max = modalWidth) else Modifier
            val height = if (maxHeight != Dp.Unspecified) Modifier.heightIn(max = maxHeight) else Modifier
            Column(
                modifier = margins
                    .windowInsetsPadding(WindowInsets.statusBars)
                    .windowInsetsPadding(WindowInsets.navigationBars)
                    .then(width)
                    .then(height)
                    .fillMaxWidth()
                    .then(cardModifier)
                    .clip(shape)
                    .background(Color(palette.groupedBackground))
                    .border(0.5.dp, Color(palette.hairline), shape)
                    .pointerInput(Unit) { detectTapGestures {} },
                content = content,
            )
        }
    }
}

fun Modifier.shinPointerHover(
    icon: PointerIcon = PointerIcon.Hand,
    shape: Shape = RectangleShape,
): Modifier = composed {
    val source = remember { MutableInteractionSource() }
    val hovered by source.collectIsHoveredAsState()
    val tint = Color(ShinTheme.palette.text).copy(alpha = if (ShinTheme.dark) 0.06f else 0.04f)
    this.hoverable(source)
        .pointerHoverIcon(icon)
        .background(if (hovered) tint else Color.Transparent, shape)
}

/** Consume the secondary button sequence before the ordinary primary-click recognizer. */
fun Modifier.shinSecondaryClick(onSecondaryClick: () -> Unit): Modifier = composed {
    val callback by rememberUpdatedState(onSecondaryClick)
    pointerInput(Unit) {
        awaitPointerEventScope {
            var secondaryDown = false
            while (true) {
                val event = awaitPointerEvent(PointerEventPass.Initial)
                if (event.type == PointerEventType.Press && event.buttons.isSecondaryPressed && !secondaryDown) {
                    secondaryDown = true
                    event.changes.forEach { it.consume() }
                } else if (secondaryDown) {
                    event.changes.forEach { it.consume() }
                    if (!event.buttons.isSecondaryPressed) {
                        secondaryDown = false
                        if (event.type == PointerEventType.Release) callback()
                    }
                }
            }
        }
    }
}
