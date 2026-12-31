package net.potafree.shinphony.feature.filesgit

import android.graphics.Bitmap
import android.graphics.pdf.PdfRenderer
import android.os.ParcelFileDescriptor
import androidx.compose.foundation.Image
import androidx.compose.foundation.background
import androidx.compose.foundation.border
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
import androidx.compose.runtime.mutableIntStateOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.asImageBitmap
import androidx.compose.ui.layout.ContentScale
import androidx.compose.ui.platform.LocalConfiguration
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.unit.dp
import java.io.File
import net.potafree.shinphony.design.ShinRadius
import net.potafree.shinphony.design.ShinSpacing
import net.potafree.shinphony.design.compose.ShinIconButton
import net.potafree.shinphony.design.compose.ShinIcons
import net.potafree.shinphony.design.compose.ShinTheme
import net.potafree.shinphony.design.compose.ShinTopBar
import net.potafree.shinphony.l10n.ShinStrings

/**
 * Native on-demand PDF preview backed by Android's built-in [PdfRenderer] (zero third-party libs).
 * Writes bytes to a temp file under `cacheDir`, renders one page at a time capped to screen width
 * (`<= 1440px`), recycles bitmaps deterministically, and closes + deletes the temp file in `finally`.
 */
@Composable
fun NativePdfPreviewSheet(
    title: String,
    bytes: ByteArray,
    onDismiss: () -> Unit,
    modifier: Modifier = Modifier,
) {
    val palette = ShinTheme.palette
    val cardShape = RoundedCornerShape(ShinRadius.groupedCard.dp)
    val context = LocalContext.current
    val density = LocalDensity.current
    val config = LocalConfiguration.current
    val targetWidthPx = remember(config.screenWidthDp, density.density) {
        (config.screenWidthDp * density.density).toInt().coerceIn(320, 1440)
    }

    var pageCount by remember(bytes) { mutableIntStateOf(0) }
    var currentPage by remember(bytes) { mutableIntStateOf(0) }
    var pageBitmap by remember(bytes) { mutableStateOf<Bitmap?>(null) }
    var rendererError by remember(bytes) { mutableStateOf<String?>(null) }
    var activeRenderer by remember(bytes) { mutableStateOf<PdfRenderer?>(null) }

    DisposableEffect(bytes) {
        var tempFile: File? = null
        var pfd: ParcelFileDescriptor? = null
        var renderer: PdfRenderer? = null
        try {
            val file = File.createTempFile("shin_pdf_", ".pdf", context.cacheDir)
            tempFile = file
            file.writeBytes(bytes)
            val descriptor = ParcelFileDescriptor.open(file, ParcelFileDescriptor.MODE_READ_ONLY)
            pfd = descriptor
            val pdf = PdfRenderer(descriptor)
            renderer = pdf
            activeRenderer = pdf
            pageCount = pdf.pageCount
            currentPage = 0
            rendererError = null
        } catch (t: Throwable) {
            rendererError = t.message ?: t.javaClass.simpleName
            runCatching { renderer?.close() }
            runCatching { pfd?.close() }
            tempFile?.let { runCatching { it.delete() } }
            activeRenderer = null
            pageCount = 0
        }

        onDispose {
            activeRenderer = null
            try {
                pageBitmap?.let { if (!it.isRecycled) it.recycle() }
                pageBitmap = null
                runCatching { renderer?.close() }
                runCatching { pfd?.close() }
            } finally {
                tempFile?.let { runCatching { it.delete() } }
            }
        }
    }

    DisposableEffect(activeRenderer, currentPage, targetWidthPx) {
        val pdf = activeRenderer
        if (pdf != null && pageCount > 0 && currentPage in 0 until pageCount) {
            var rendered: Bitmap? = null
            try {
                pdf.openPage(currentPage).use { page ->
                    val width = targetWidthPx
                    val aspect = if (page.width > 0) page.height.toFloat() / page.width.toFloat() else 1.414f
                    val height = (width * aspect).toInt().coerceIn(1, 2400)
                    val bmp = Bitmap.createBitmap(width, height, Bitmap.Config.ARGB_8888)
                    bmp.eraseColor(android.graphics.Color.WHITE)
                    page.render(bmp, null, null, PdfRenderer.Page.RENDER_MODE_FOR_DISPLAY)
                    rendered = bmp
                }
                val previous = pageBitmap
                pageBitmap = rendered
                if (previous != null && previous !== rendered && !previous.isRecycled) {
                    previous.recycle()
                }
            } catch (t: Throwable) {
                rendered?.let { if (!it.isRecycled) it.recycle() }
                rendererError = t.message ?: t.javaClass.simpleName
            }
        }
        onDispose {}
    }

    val pageSubtitle = if (pageCount > 0) {
        stringResource(ShinStrings.FilesPreviewPdfPage.resourceId, currentPage + 1, pageCount)
    } else {
        null
    }

    Column(
        modifier = modifier
            .fillMaxSize()
            .background(Color(palette.groupedBackground))
            .testTag("native-pdf-preview-sheet"),
    ) {
        ShinTopBar(
            title = title,
            subtitle = pageSubtitle,
            leadingAction = {
                ShinIconButton(
                    icon = ShinIcons.Close,
                    contentDescription = stringResource(ShinStrings.TerminalClose.resourceId),
                    onClick = onDismiss,
                    elevated = true,
                    iconSize = 16.dp,
                    modifier = Modifier.testTag("pdf-preview-close"),
                )
            },
            trailingActions = {
                if (pageCount > 1) {
                    ShinIconButton(
                        icon = ShinIcons.Back,
                        contentDescription = null,
                        onClick = { if (currentPage > 0) currentPage -= 1 },
                        enabled = currentPage > 0,
                        elevated = true,
                        iconSize = 16.dp,
                        modifier = Modifier.testTag("pdf-prev-page"),
                    )
                    ShinIconButton(
                        icon = ShinIcons.ChevronRight,
                        contentDescription = null,
                        onClick = { if (currentPage < pageCount - 1) currentPage += 1 },
                        enabled = currentPage < pageCount - 1,
                        elevated = true,
                        iconSize = 16.dp,
                        modifier = Modifier.testTag("pdf-next-page"),
                    )
                }
            },
            showBottomHairline = false,
            containerColor = Color(palette.groupedBackground),
            windowInsets = WindowInsets(0),
        )

        rendererError?.let { err ->
            FilesGitInlineErrorBanner(
                message = err,
                onDismiss = { rendererError = null },
                testTag = "pdf-error-banner",
                modifier = Modifier.padding(horizontal = ShinSpacing.lg.dp, vertical = 4.dp),
            )
        }

        Box(
            modifier = Modifier
                .fillMaxWidth()
                .weight(1f)
                .padding(ShinSpacing.lg.dp)
                .clip(cardShape)
                .background(Color(palette.groupedCard))
                .border(0.5.dp, Color(palette.hairline), cardShape)
                .padding(ShinSpacing.sm.dp),
            contentAlignment = Alignment.Center,
        ) {
            val bmp = pageBitmap
            if (bmp != null && !bmp.isRecycled) {
                Image(
                    bitmap = bmp.asImageBitmap(),
                    contentDescription = title,
                    contentScale = ContentScale.Fit,
                    modifier = Modifier.fillMaxSize(),
                )
            } else if (rendererError == null) {
                Text(
                    text = stringResource(ShinStrings.FilesPreviewPdfPage.resourceId, if (pageCount > 0) currentPage + 1 else 0, pageCount),
                    color = Color(palette.secondary),
                    style = ShinTheme.typography.subheadline,
                )
            }
        }
    }
}
