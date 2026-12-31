package net.potafree.shinphony.feature.filesgit

import androidx.compose.foundation.background
import androidx.compose.foundation.gestures.detectTapGestures
import androidx.compose.foundation.gestures.detectTransformGestures
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.WindowInsets
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.padding
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableFloatStateOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clipToBounds
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.graphicsLayer
import androidx.compose.ui.input.pointer.pointerInput
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.unit.dp
import java.util.Locale
import net.potafree.shinphony.core.markdown.MermaidDrawList
import net.potafree.shinphony.design.ShinSpacing
import net.potafree.shinphony.design.compose.ShinActionPill
import net.potafree.shinphony.design.compose.ShinIconButton
import net.potafree.shinphony.design.compose.ShinIcons
import net.potafree.shinphony.design.compose.ShinTheme
import net.potafree.shinphony.design.compose.ShinTopBar
import net.potafree.shinphony.l10n.ShinStrings

/**
 * iOS-parity fullscreen interactive Mermaid viewer (`0.5x..4.0x` pinch zoom, pan drag,
 * double-tap toggle, and Reset Zoom control) matching `files-mermaid-fullscreen.png`.
 */
@Composable
fun MermaidFullscreenSheet(
    drawList: MermaidDrawList,
    onDismiss: () -> Unit,
    modifier: Modifier = Modifier,
) {
    val palette = ShinTheme.palette

    var scale by remember(drawList) { mutableFloatStateOf(1f) }
    var offset by remember(drawList) { mutableStateOf(Offset.Zero) }

    val zoomLabel = String.format(Locale.US, "%.1fx", scale)

    Column(
        modifier = modifier
            .fillMaxSize()
            .background(Color(palette.groupedBackground))
            .testTag("mermaid-fullscreen-sheet"),
    ) {
        ShinTopBar(
            title = stringResource(ShinStrings.FilesMermaidFullscreen.resourceId),
            subtitle = zoomLabel,
            trailingActions = {
                ShinIconButton(
                    icon = ShinIcons.Refresh,
                    contentDescription = stringResource(ShinStrings.FilesMermaidResetZoom.resourceId),
                    onClick = {
                        scale = 1f
                        offset = Offset.Zero
                    },
                    elevated = true,
                    iconSize = 16.dp,
                    modifier = Modifier.testTag("mermaid-reset-zoom"),
                )
                ShinActionPill(
                    label = stringResource(ShinStrings.TerminalDone.resourceId),
                    onClick = onDismiss,
                    selected = true,
                    modifier = Modifier
                        .padding(end = 4.dp)
                        .testTag("mermaid-fullscreen-close"),
                )
            },
            showBottomHairline = true,
            containerColor = Color(palette.groupedCard),
            windowInsets = WindowInsets(0),
            modifier = Modifier.testTag("mermaid-fullscreen-top-bar"),
        )

        Box(
            modifier = Modifier
                .fillMaxWidth()
                .weight(1f)
                .background(Color(palette.groupedBackground))
                .clipToBounds()
                .pointerInput(drawList) {
                    detectTransformGestures { _, pan, zoom, _ ->
                        val nextScale = (scale * zoom).coerceIn(0.5f, 4.0f)
                        scale = nextScale
                        offset += pan
                    }
                }
                .pointerInput(drawList) {
                    detectTapGestures(
                        onDoubleTap = {
                            if (scale > 1.05f) {
                                scale = 1f
                                offset = Offset.Zero
                            } else {
                                scale = 2.2f
                            }
                        },
                    )
                }
                .padding(ShinSpacing.lg.dp),
            contentAlignment = Alignment.Center,
        ) {
            MermaidDrawListCanvas(
                drawList = drawList,
                modifier = Modifier
                    .fillMaxSize()
                    .graphicsLayer(
                        scaleX = scale,
                        scaleY = scale,
                        translationX = offset.x,
                        translationY = offset.y,
                    ),
            )
        }
    }
}
