package net.potafree.shinphony.feature.screen.ui

/** Unobstructed horizontal span `[startDp, endDp]` in view-local dp coordinates. */
data class ScreenHorizontalSlot(
    val startDp: Float,
    val endDp: Float,
) {
    val widthDp: Float
        get() = (endDp - startDp).coerceAtLeast(0f)
}

/** Vertical folding hinge exclusion band `[leftDp, leftDp + widthDp]` in view-local dp. */
data class ScreenVerticalFold(
    val leftDp: Float,
    val widthDp: Float,
) {
    val rightDp: Float
        get() = leftDp + widthDp
}

/** Resolved physical posture for the remote screen viewer. */
enum class ScreenPosture {
    FLAT,
    BOOK,
    TABLETOP,
}

/** Resolved upper/hinge/lower heights for Tabletop posture in dp. */
data class ScreenTabletopGeometry(
    val upperPaneHeightDp: Float,
    val hingeBandHeightDp: Float,
    val lowerPaneTopDp: Float,
    val lowerPaneHeightDp: Float,
)

/**
 * Pure geometry helpers porting iOS `ScreenHUDPlacement.slot` vertical hinge clearance math
 * plus Android Tabletop split & wide landscape tablet breakpoints.
 */
object ScreenHingePlacement {
    const val MIN_TABLETOP_HINGE_DP = 12f
    const val WIDE_LANDSCAPE_TABLET_MIN_DP = 840f
    const val CENTERED_SHEET_MIN_WIDTH_DP = 600f

    fun widestHorizontalSlot(
        viewWidthDp: Float,
        bookHingeLeftDp: Float,
        bookHingeWidthDp: Float,
    ): ScreenHorizontalSlot {
        if (viewWidthDp <= 0f) return ScreenHorizontalSlot(0f, 0f)
        if (bookHingeWidthDp <= 0f) return ScreenHorizontalSlot(0f, viewWidthDp)
        return widestHorizontalSlot(
            viewWidthDp = viewWidthDp,
            verticalFolds = listOf(ScreenVerticalFold(bookHingeLeftDp, bookHingeWidthDp)),
        )
    }

    /**
     * Exact port of iOS `ScreenHUDPlacement.slot(viewWidth:folds:)`:
     * returns the widest horizontal span beside vertical folds so 0 controls intersect any fold.
     */
    fun widestHorizontalSlot(
        viewWidthDp: Float,
        verticalFolds: List<ScreenVerticalFold>,
    ): ScreenHorizontalSlot {
        if (viewWidthDp <= 0f) return ScreenHorizontalSlot(0f, 0f)
        val blocked = verticalFolds
            .filter { it.widthDp > 0f && it.rightDp > 0f && it.leftDp < viewWidthDp }
            .sortedBy { it.leftDp }
        if (blocked.isEmpty()) return ScreenHorizontalSlot(0f, viewWidthDp)

        var best = ScreenHorizontalSlot(0f, viewWidthDp)
        var cursor = 0f
        var widest = -1f

        fun consider(lower: Float, upper: Float) {
            val clampedLower = lower.coerceIn(0f, viewWidthDp)
            val clampedUpper = upper.coerceIn(0f, viewWidthDp)
            val span = clampedUpper - clampedLower
            if (span > 0f && span > widest) {
                widest = span
                best = ScreenHorizontalSlot(clampedLower, clampedUpper)
            }
        }

        for (fold in blocked) {
            consider(cursor, maxOf(cursor, fold.leftDp))
            cursor = maxOf(cursor, fold.rightDp)
        }
        consider(cursor, viewWidthDp)
        return best
    }

    fun resolvePosture(
        viewWidthDp: Float,
        viewHeightDp: Float,
        bookHingeLeftDp: Float,
        bookHingeWidthDp: Float,
        tabletopHingeTopDp: Float,
        tabletopHingeHeightDp: Float,
    ): ScreenPosture {
        if (tabletopHingeTopDp > 0f && tabletopHingeTopDp < viewHeightDp) {
            return ScreenPosture.TABLETOP
        }
        if (bookHingeWidthDp > 0f && bookHingeLeftDp < viewWidthDp && (bookHingeLeftDp + bookHingeWidthDp) > 0f) {
            return ScreenPosture.BOOK
        }
        return ScreenPosture.FLAT
    }

    fun computeTabletopGeometry(
        viewHeightDp: Float,
        tabletopHingeTopDp: Float,
        tabletopHingeHeightDp: Float,
    ): ScreenTabletopGeometry {
        val safeHeight = viewHeightDp.coerceAtLeast(0f)
        val upper = tabletopHingeTopDp.coerceIn(0f, safeHeight)
        val remaining = (safeHeight - upper).coerceAtLeast(0f)
        val hinge = maxOf(tabletopHingeHeightDp, MIN_TABLETOP_HINGE_DP).coerceAtMost(remaining)
        val lowerTop = upper + hinge
        val lowerHeight = (safeHeight - lowerTop).coerceAtLeast(0f)
        return ScreenTabletopGeometry(
            upperPaneHeightDp = upper,
            hingeBandHeightDp = hinge,
            lowerPaneTopDp = lowerTop,
            lowerPaneHeightDp = lowerHeight,
        )
    }

    fun isWideLandscapeTablet(
        viewWidthDp: Float,
        hasBookHinge: Boolean,
        hasTabletopHinge: Boolean,
    ): Boolean = !hasBookHinge && !hasTabletopHinge && viewWidthDp >= WIDE_LANDSCAPE_TABLET_MIN_DP
}
