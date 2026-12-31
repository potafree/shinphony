package net.potafree.shinphony.feature.filesgit

import android.graphics.Bitmap
import android.graphics.BitmapFactory
import androidx.compose.foundation.Image
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.gestures.detectTapGestures
import androidx.compose.foundation.gestures.detectTransformGestures
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.WindowInsets
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.DisposableEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableFloatStateOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.draw.clipToBounds
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.asImageBitmap
import androidx.compose.ui.graphics.graphicsLayer
import androidx.compose.ui.input.pointer.pointerInput
import androidx.compose.ui.layout.ContentScale
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.unit.dp
import net.potafree.shinphony.design.ShinRadius
import net.potafree.shinphony.design.ShinSpacing
import net.potafree.shinphony.design.compose.ShinIconButton
import net.potafree.shinphony.design.compose.ShinIcons
import net.potafree.shinphony.design.compose.ShinTheme
import net.potafree.shinphony.design.compose.ShinTopBar
import net.potafree.shinphony.l10n.ShinStrings

/**
 * Low-RAM OOM-safe native image decoder using `inJustDecodeBounds` + power-of-two `inSampleSize`
 * capped to [DEFAULT_MAX_DIMENSION_PX] (2048 px) with zero third-party image libraries.
 */
object NativeImageDecoder {
    const val DEFAULT_MAX_DIMENSION_PX: Int = 2048

    fun computeSampleSize(
        rawWidth: Int,
        rawHeight: Int,
        maxDimensionPx: Int = DEFAULT_MAX_DIMENSION_PX,
    ): Int {
        if (rawWidth <= 0 || rawHeight <= 0 || maxDimensionPx <= 0) return 1
        var sample = 1
        while ((rawWidth / sample) > maxDimensionPx || (rawHeight / sample) > maxDimensionPx) {
            sample *= 2
        }
        return sample
    }

    fun decodeSampledBitmap(
        bytes: ByteArray,
        maxDimensionPx: Int = DEFAULT_MAX_DIMENSION_PX,
    ): Bitmap? {
        if (bytes.isEmpty()) return null
        val boundsOpts = BitmapFactory.Options().apply {
            inJustDecodeBounds = true
        }
        BitmapFactory.decodeByteArray(bytes, 0, bytes.size, boundsOpts)
        if (boundsOpts.outWidth <= 0 || boundsOpts.outHeight <= 0) return null
        val sampleSize = computeSampleSize(boundsOpts.outWidth, boundsOpts.outHeight, maxDimensionPx)
        val decodeOpts = BitmapFactory.Options().apply {
            inSampleSize = sampleSize
            inPreferredConfig = Bitmap.Config.ARGB_8888
        }
        return runCatching {
            BitmapFactory.decodeByteArray(bytes, 0, bytes.size, decodeOpts)
        }.getOrNull()
    }
}

@Composable
fun NativeImagePreviewSheet(
    title: String,
    bytes: ByteArray,
    onDismiss: () -> Unit,
    modifier: Modifier = Modifier,
) {
    val palette = ShinTheme.palette
    val cardShape = RoundedCornerShape(ShinRadius.groupedCard.dp)

    val bitmap = remember(bytes) { NativeImageDecoder.decodeSampledBitmap(bytes) }
    DisposableEffect(bitmap) {
        onDispose {
            if (bitmap != null && !bitmap.isRecycled) {
                bitmap.recycle()
            }
        }
    }

    var scale by remember(bytes) { mutableFloatStateOf(1f) }
    var offset by remember(bytes) { mutableStateOf(Offset.Zero) }

    val dimText = if (bitmap != null) {
        "${bitmap.width}×${bitmap.height}"
    } else {
        stringResource(ShinStrings.FilesPreviewImageZoomHint.resourceId)
    }

    Column(
        modifier = modifier
            .fillMaxSize()
            .background(Color(palette.groupedBackground))
            .testTag("native-image-preview-sheet"),
    ) {
        ShinTopBar(
            title = title,
            subtitle = dimText,
            leadingAction = {
                ShinIconButton(
                    icon = ShinIcons.Close,
                    contentDescription = stringResource(ShinStrings.TerminalClose.resourceId),
                    onClick = onDismiss,
                    elevated = true,
                    iconSize = 16.dp,
                    modifier = Modifier.testTag("image-preview-close"),
                )
            },
            trailingActions = {
                if (scale != 1f || offset != Offset.Zero) {
                    ShinIconButton(
                        icon = ShinIcons.Refresh,
                        contentDescription = stringResource(ShinStrings.FilesMermaidResetZoom.resourceId),
                        onClick = {
                            scale = 1f
                            offset = Offset.Zero
                        },
                        elevated = true,
                        iconSize = 16.dp,
                        modifier = Modifier.testTag("image-reset-zoom"),
                    )
                }
            },
            showBottomHairline = false,
            containerColor = Color(palette.groupedBackground),
            windowInsets = WindowInsets(0),
        )

        Box(
            modifier = Modifier
                .fillMaxWidth()
                .weight(1f)
                .padding(ShinSpacing.lg.dp)
                .clip(cardShape)
                .background(Color(palette.groupedCard))
                .border(0.5.dp, Color(palette.hairline), cardShape)
                .clipToBounds()
                .pointerInput(bytes) {
                    detectTransformGestures { _, pan, zoom, _ ->
                        scale = (scale * zoom).coerceIn(0.5f, 4.0f)
                        offset += pan
                    }
                }
                .pointerInput(bytes) {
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
                },
            contentAlignment = Alignment.Center,
        ) {
            if (bitmap != null) {
                Image(
                    bitmap = bitmap.asImageBitmap(),
                    contentDescription = title,
                    contentScale = ContentScale.Fit,
                    modifier = Modifier
                        .fillMaxSize()
                        .graphicsLayer(
                            scaleX = scale,
                            scaleY = scale,
                            translationX = offset.x,
                            translationY = offset.y,
                        ),
                )
            } else {
                Text(
                    text = stringResource(ShinStrings.FilesPreviewImageZoomHint.resourceId),
                    color = Color(palette.secondary),
                    style = ShinTheme.typography.body,
                )
            }
        }
    }
}
