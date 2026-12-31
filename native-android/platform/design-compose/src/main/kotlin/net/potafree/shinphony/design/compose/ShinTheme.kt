package net.potafree.shinphony.design.compose

import androidx.compose.foundation.LocalIndication
import androidx.compose.foundation.isSystemInDarkTheme
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Typography
import androidx.compose.material3.darkColorScheme
import androidx.compose.material3.lightColorScheme
import androidx.compose.runtime.Composable
import androidx.compose.runtime.CompositionLocalProvider
import androidx.compose.runtime.Immutable
import androidx.compose.runtime.staticCompositionLocalOf
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.text.TextStyle
import androidx.compose.ui.text.font.FontFamily
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.sp
import net.potafree.shinphony.design.ShinPalette
import net.potafree.shinphony.design.ShinTextStyle
import net.potafree.shinphony.design.ShinTypography

object ShinThemePolicy {
    const val dynamicColor = false
    const val pressAlpha = 0.04f
}

@Immutable
data class ShinComposeTypography(
    val largeTitle: TextStyle,
    val title1: TextStyle,
    val title2: TextStyle,
    val title3: TextStyle,
    val headline: TextStyle,
    val body: TextStyle,
    val callout: TextStyle,
    val subheadline: TextStyle,
    val footnote: TextStyle,
    val caption: TextStyle,
    val monoMeta: TextStyle,
    val screenTitle: TextStyle,
    val sectionHeader: TextStyle,
    val cardTitle: TextStyle,
    val rowTitle: TextStyle,
    val rowSubtitle: TextStyle,
    val buttonLabel: TextStyle,
    val badgeLabel: TextStyle,
)

private val LocalShinPalette = staticCompositionLocalOf { ShinPalette.Light }
private val LocalShinDark = staticCompositionLocalOf { false }
private val LocalShinTypography = staticCompositionLocalOf { defaultShinComposeTypography }

object ShinTheme {
    val palette: ShinPalette
        @Composable get() = LocalShinPalette.current
    val dark: Boolean
        @Composable get() = LocalShinDark.current
    val typography: ShinComposeTypography
        @Composable get() = LocalShinTypography.current
}

@Composable
fun ShinTheme(dark: Boolean = isSystemInDarkTheme(), content: @Composable () -> Unit) {
    val p = if (dark) ShinPalette.Dark else ShinPalette.Light
    val base = if (dark) darkColorScheme() else lightColorScheme()
    val colors = base.copy(
        primary = Color(p.accent), onPrimary = Color(p.onAccent),
        primaryContainer = Color(p.raised), onPrimaryContainer = Color(p.text),
        secondary = Color(p.text), onSecondary = Color(p.onAccent),
        secondaryContainer = Color(p.raised), onSecondaryContainer = Color(p.text),
        tertiary = Color(p.secondary), onTertiary = Color(p.background),
        tertiaryContainer = Color(p.raised), onTertiaryContainer = Color(p.text),
        background = Color(p.background), onBackground = Color(p.text),
        surface = Color(p.surface), onSurface = Color(p.text),
        surfaceVariant = Color(p.raised), onSurfaceVariant = Color(p.secondary),
        surfaceTint = Color.Transparent, outline = Color(p.border), outlineVariant = Color(p.hairline),
        error = Color(p.danger), onError = Color(p.background),
        errorContainer = Color(p.raised), onErrorContainer = Color(p.danger),
        inverseSurface = Color(p.accent), inverseOnSurface = Color(p.onAccent),
        inversePrimary = Color(p.onAccent),
        surfaceBright = Color(p.raised), surfaceDim = Color(p.sidebar),
        surfaceContainer = Color(p.surface), surfaceContainerHigh = Color(p.raised),
        surfaceContainerHighest = Color(p.raised), surfaceContainerLow = Color(p.surface),
        surfaceContainerLowest = Color(p.background),
    )
    MaterialTheme(colorScheme = colors, typography = shinTypography) {
        CompositionLocalProvider(
            LocalShinPalette provides p,
            LocalShinDark provides dark,
            LocalShinTypography provides defaultShinComposeTypography,
            LocalIndication provides NoRippleIndication(Color(p.text)),
            content = content,
        )
    }
}

fun ShinTextStyle.toComposeTextStyle(): TextStyle = TextStyle(
    fontSize = size.sp,
    fontWeight = FontWeight(weight),
    fontFamily = if (monospace) FontFamily.Monospace else FontFamily.Default,
    lineHeight = lineHeight.sp,
    letterSpacing = letterSpacing.sp,
    fontFeatureSettings = if (tabularFigures) "tnum" else null,
)

private val defaultShinComposeTypography = ShinComposeTypography(
    largeTitle = ShinTypography.largeTitle.toComposeTextStyle(),
    title1 = ShinTypography.title1.toComposeTextStyle(),
    title2 = ShinTypography.title2.toComposeTextStyle(),
    title3 = ShinTypography.title3.toComposeTextStyle(),
    headline = ShinTypography.headline.toComposeTextStyle(),
    body = ShinTypography.body.toComposeTextStyle(),
    callout = ShinTypography.callout.toComposeTextStyle(),
    subheadline = ShinTypography.subheadline.toComposeTextStyle(),
    footnote = ShinTypography.footnote.toComposeTextStyle(),
    caption = ShinTypography.caption.toComposeTextStyle(),
    monoMeta = ShinTypography.monoMeta.toComposeTextStyle(),
    screenTitle = ShinTypography.screenTitle.toComposeTextStyle(),
    sectionHeader = ShinTypography.sectionHeader.toComposeTextStyle(),
    cardTitle = ShinTypography.cardTitle.toComposeTextStyle(),
    rowTitle = ShinTypography.rowTitle.toComposeTextStyle(),
    rowSubtitle = ShinTypography.rowSubtitle.toComposeTextStyle(),
    buttonLabel = ShinTypography.buttonLabel.toComposeTextStyle(),
    badgeLabel = ShinTypography.badgeLabel.toComposeTextStyle(),
)

private val shinTypography = Typography(
    displayLarge = defaultShinComposeTypography.largeTitle,
    displayMedium = defaultShinComposeTypography.title1,
    displaySmall = defaultShinComposeTypography.title2,
    headlineLarge = defaultShinComposeTypography.title1,
    headlineMedium = defaultShinComposeTypography.title2,
    headlineSmall = defaultShinComposeTypography.title3,
    titleLarge = defaultShinComposeTypography.title2,
    titleMedium = defaultShinComposeTypography.headline,
    titleSmall = defaultShinComposeTypography.subheadline,
    bodyLarge = defaultShinComposeTypography.body,
    bodyMedium = defaultShinComposeTypography.callout,
    bodySmall = defaultShinComposeTypography.subheadline,
    labelLarge = defaultShinComposeTypography.buttonLabel,
    labelMedium = defaultShinComposeTypography.footnote,
    labelSmall = defaultShinComposeTypography.caption,
)
