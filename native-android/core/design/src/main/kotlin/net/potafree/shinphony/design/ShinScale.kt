package net.potafree.shinphony.design

object ShinSpacing {
    const val xs = 4
    const val sm = 8
    const val md = 12
    const val lg = 16
    const val xl = 24
    const val touch = 44
    const val androidTouch = 48
}

object ShinRadius {
    const val badge = 8
    const val control = 12
    const val canvas = 12
    const val groupedCard = 14
    const val card = 16
    const val sheet = 28
    const val pill = 999
}

data class ShinTextStyle(
    val size: Int,
    val weight: Int = 400,
    val monospace: Boolean = false,
    val lineHeight: Float = size * 1.3f,
    val letterSpacing: Float = 0f,
    val tabularFigures: Boolean = false,
)

object ShinTypography {
    // D1 iOS Dynamic Type roles
    val largeTitle = ShinTextStyle(size = 34, weight = 700, lineHeight = 41f, letterSpacing = -0.4f)
    val title1 = ShinTextStyle(size = 28, weight = 700, lineHeight = 34f, letterSpacing = -0.3f)
    val title2 = ShinTextStyle(size = 22, weight = 700, lineHeight = 28f, letterSpacing = -0.25f)
    val title3 = ShinTextStyle(size = 20, weight = 600, lineHeight = 25f, letterSpacing = -0.2f)
    val headline = ShinTextStyle(size = 17, weight = 600, lineHeight = 22f, letterSpacing = -0.15f)
    val body = ShinTextStyle(size = 17, weight = 400, lineHeight = 23f)
    val callout = ShinTextStyle(size = 16, weight = 400, lineHeight = 21f)
    val subheadline = ShinTextStyle(size = 15, weight = 400, lineHeight = 20f)
    val footnote = ShinTextStyle(size = 13, weight = 400, lineHeight = 18f)
    val caption = ShinTextStyle(size = 12, weight = 400, lineHeight = 16f)
    val monoMeta = ShinTextStyle(
        size = 13,
        weight = 400,
        monospace = true,
        lineHeight = 17f,
        tabularFigures = true,
    )

    // Semantic helper roles for Android screens matching iOS ShinTypography proportions
    val screenTitle = ShinTextStyle(size = 20, weight = 600, lineHeight = 26f, letterSpacing = -0.2f)
    val sectionHeader = ShinTextStyle(size = 13, weight = 600, lineHeight = 18f, letterSpacing = 0.15f)
    val cardTitle = ShinTextStyle(size = 16, weight = 600, lineHeight = 21f, letterSpacing = -0.1f)
    val rowTitle = ShinTextStyle(size = 16, weight = 500, lineHeight = 21f)
    val rowSubtitle = ShinTextStyle(size = 13, weight = 400, lineHeight = 18f)
    val buttonLabel = ShinTextStyle(size = 15, weight = 600, lineHeight = 20f)
    val badgeLabel = ShinTextStyle(
        size = 11,
        weight = 600,
        lineHeight = 14f,
        letterSpacing = 0.15f,
        tabularFigures = true,
    )
}
