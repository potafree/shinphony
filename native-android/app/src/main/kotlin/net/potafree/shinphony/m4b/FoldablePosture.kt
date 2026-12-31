package net.potafree.shinphony.m4b

import androidx.compose.foundation.background
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.BoxScope
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.ColumnScope
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.dp
import androidx.window.layout.FoldingFeature
import androidx.window.layout.WindowLayoutInfo
import net.potafree.shinphony.design.ShinSpacing
import net.potafree.shinphony.design.compose.ShinTheme
import net.potafree.shinphony.l10n.ShinStrings

enum class FoldablePosture {
    FLAT,
    BOOK,
    TABLETOP,
}

data class HingeBoundsPx(
    val left: Int,
    val top: Int,
    val right: Int,
    val bottom: Int,
) {
    val width: Int get() = (right - left).coerceAtLeast(0)
    val height: Int get() = (bottom - top).coerceAtLeast(0)
}

data class FoldingFeatureSpec(
    val isVertical: Boolean,
    val isHalfOpened: Boolean,
    val isSeparating: Boolean,
    val bounds: HingeBoundsPx,
)

data class FoldablePostureState(
    val posture: FoldablePosture = FoldablePosture.FLAT,
    val hingeLeftPx: Int = 0,
    val hingeRightPx: Int = 0,
    val hingeWidthPx: Int = 0,
    val hingeTopPx: Int = 0,
    val hingeBottomPx: Int = 0,
    val hingeHeightPx: Int = 0,
    val windowWidthPx: Int = 0,
    val windowHeightPx: Int = 0,
) {
    val isBook: Boolean get() = posture == FoldablePosture.BOOK
    val isTabletop: Boolean get() = posture == FoldablePosture.TABLETOP
    val upperViewportHeightPx: Int
        get() = if (isTabletop) hingeTopPx.coerceAtLeast(0) else windowHeightPx
    val lowerDeckHeightPx: Int
        get() = if (isTabletop) (windowHeightPx - hingeBottomPx).coerceAtLeast(0) else 0
}

/**
 * Pure geometry calculator mapping AndroidX WindowManager [WindowLayoutInfo] / [FoldingFeature]
 * bounds into deterministic [FoldablePostureState] (`FLAT`, `BOOK`, `TABLETOP`).
 */
object FoldablePostureCalculator {

    fun calculate(
        features: List<FoldingFeatureSpec>,
        windowWidthPx: Int,
        windowHeightPx: Int,
        contentOriginX: Int = 0,
        contentOriginY: Int = 0,
    ): FoldablePostureState {
        val safeWidth = windowWidthPx.coerceAtLeast(0)
        val safeHeight = windowHeightPx.coerceAtLeast(0)
        if (safeWidth == 0 || safeHeight == 0 || features.isEmpty()) {
            return FoldablePostureState(
                posture = FoldablePosture.FLAT,
                windowWidthPx = safeWidth,
                windowHeightPx = safeHeight,
            )
        }

        // TABLETOP: horizontal HALF_OPENED hinge splitting upper terminal viewport & lower control deck.
        val tabletopFeature = features.firstOrNull { !it.isVertical && it.isHalfOpened }
        if (tabletopFeature != null) {
            val top = (tabletopFeature.bounds.top - contentOriginY).coerceIn(0, safeHeight)
            val bottom = (tabletopFeature.bounds.bottom - contentOriginY).coerceIn(top, safeHeight)
            if (top > 0 && bottom < safeHeight) {
                return FoldablePostureState(
                    posture = FoldablePosture.TABLETOP,
                    hingeTopPx = top,
                    hingeBottomPx = bottom,
                    hingeHeightPx = bottom - top,
                    windowWidthPx = safeWidth,
                    windowHeightPx = safeHeight,
                )
            }
        }

        // BOOK: vertical separating or half-opened hinge for wide 2-pane Home crease avoidance.
        val bookFeature = features.firstOrNull { it.isVertical && (it.isSeparating || it.isHalfOpened) }
        if (bookFeature != null) {
            val left = (bookFeature.bounds.left - contentOriginX).coerceIn(0, safeWidth)
            val right = (bookFeature.bounds.right - contentOriginX).coerceIn(left, safeWidth)
            if (left > 0 && right < safeWidth) {
                return FoldablePostureState(
                    posture = FoldablePosture.BOOK,
                    hingeLeftPx = left,
                    hingeRightPx = right,
                    hingeWidthPx = right - left,
                    windowWidthPx = safeWidth,
                    windowHeightPx = safeHeight,
                )
            }
        }

        return FoldablePostureState(
            posture = FoldablePosture.FLAT,
            windowWidthPx = safeWidth,
            windowHeightPx = safeHeight,
        )
    }

    fun calculate(
        windowLayoutInfo: WindowLayoutInfo,
        windowWidthPx: Int,
        windowHeightPx: Int,
        contentOriginX: Int = 0,
        contentOriginY: Int = 0,
    ): FoldablePostureState {
        val specs = windowLayoutInfo.displayFeatures
            .filterIsInstance<FoldingFeature>()
            .map { feature ->
                val rect = feature.bounds
                FoldingFeatureSpec(
                    isVertical = feature.orientation == FoldingFeature.Orientation.VERTICAL,
                    isHalfOpened = feature.state == FoldingFeature.State.HALF_OPENED,
                    isSeparating = feature.isSeparating,
                    bounds = HingeBoundsPx(
                        left = rect.left,
                        top = rect.top,
                        right = rect.right,
                        bottom = rect.bottom,
                    ),
                )
            }
        return calculate(
            features = specs,
            windowWidthPx = windowWidthPx,
            windowHeightPx = windowHeightPx,
            contentOriginX = contentOriginX,
            contentOriginY = contentOriginY,
        )
    }

    /**
     * Pure geometric overlap helper for Tabletop IME handling:
     * returns `(terminalBottomWindowPx - imeTopWindowPx).coerceAtLeast(0)` so when the IME
     * stays strictly below the hinge in the lower deck, the upper terminal suffers 0 px resize.
     */
    fun computeTerminalImeOverlapPx(
        terminalBottomWindowPx: Int,
        windowHeightPx: Int,
        rawImeBottomPx: Int,
    ): Int {
        if (rawImeBottomPx <= 0 || windowHeightPx <= 0) return 0
        val imeTopWindowPx = (windowHeightPx - rawImeBottomPx).coerceAtLeast(0)
        return (terminalBottomWindowPx - imeTopWindowPx).coerceAtLeast(0)
    }
}

/**
 * Monochrome foldable tabletop host frame:
 * - In [FoldablePosture.TABLETOP], renders [upperTerminalContent] strictly above `hingeTopPx`,
 *   reserves an explicit non-interactive monochrome hinge clearance band across
 *   `[hingeTopPx, hingeBottomPx]`, and places [lowerControlsContent] cleanly below `hingeBottomPx`.
 * - In [FoldablePosture.FLAT] / [FoldablePosture.BOOK], renders standard stacked layout with 0 hinge padding.
 */
@Composable
fun FoldableTabletopTerminalFrame(
    posture: FoldablePostureState,
    darkChrome: Boolean,
    modifier: Modifier = Modifier,
    upperTerminalContent: @Composable BoxScope.() -> Unit,
    lowerControlsContent: @Composable ColumnScope.() -> Unit,
) {
    ShinTheme(dark = darkChrome) {
        val palette = ShinTheme.palette
        if (!posture.isTabletop) {
            Column(
                modifier = modifier
                    .fillMaxSize()
                    .background(Color(palette.background)),
            ) {
                Box(
                    modifier = Modifier
                        .weight(1f)
                        .fillMaxWidth(),
                    content = upperTerminalContent,
                )
                Column(
                    modifier = Modifier.fillMaxWidth(),
                    content = lowerControlsContent,
                )
            }
            return@ShinTheme
        }

        val density = LocalDensity.current
        val upperHeightDp = with(density) { posture.hingeTopPx.toDp() }
        val rawHingeDp = with(density) { posture.hingeHeightPx.toDp() }
        val effectiveHingeDp = if (rawHingeDp >= 8.dp) rawHingeDp else 12.dp

        Column(
            modifier = modifier
                .fillMaxSize()
                .background(Color(palette.background))
                .testTag("foldable-tabletop-frame"),
        ) {
            // Strictly above hingeTopPx: terminal viewport only.
            Box(
                modifier = Modifier
                    .fillMaxWidth()
                    .height(upperHeightDp)
                    .testTag("foldable-tabletop-upper"),
                content = upperTerminalContent,
            )

            // Explicit hinge clearance band: zero interactive content hidden in the crease.
            Box(
                modifier = Modifier
                    .fillMaxWidth()
                    .height(effectiveHingeDp)
                    .background(Color(palette.sidebar))
                    .testTag("foldable-tabletop-hinge"),
                contentAlignment = Alignment.Center,
            ) {
                Box(
                    modifier = Modifier
                        .align(Alignment.TopCenter)
                        .fillMaxWidth()
                        .height(0.5.dp)
                        .background(Color(palette.hairline)),
                )
                Box(
                    modifier = Modifier
                        .width(44.dp)
                        .height(3.dp)
                        .background(
                            color = Color(palette.tertiary).copy(alpha = 0.45f),
                            shape = RoundedCornerShape(2.dp),
                        ),
                )
                Box(
                    modifier = Modifier
                        .align(Alignment.BottomCenter)
                        .fillMaxWidth()
                        .height(0.5.dp)
                        .background(Color(palette.hairline)),
                )
            }

            // Strictly below hingeBottomPx: posture strip + lower controls / KeyBar deck.
            Column(
                modifier = Modifier
                    .fillMaxWidth()
                    .weight(1f)
                    .background(Color(palette.background))
                    .testTag("foldable-tabletop-lower"),
            ) {
                Row(
                    modifier = Modifier
                        .fillMaxWidth()
                        .padding(horizontal = ShinSpacing.lg.dp, vertical = ShinSpacing.xs.dp),
                    horizontalArrangement = Arrangement.SpaceBetween,
                    verticalAlignment = Alignment.CenterVertically,
                ) {
                    Text(
                        text = stringResource(ShinStrings.SettingsFoldableTabletop.resourceId),
                        color = Color(palette.secondary),
                        style = MaterialTheme.typography.labelMedium.copy(fontWeight = FontWeight.Medium),
                    )
                }
                lowerControlsContent()
            }
        }
    }
}
