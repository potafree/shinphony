package net.potafree.shinphony.core.models.terminal

import kotlin.math.max
import kotlin.math.min
import kotlin.math.pow
import kotlin.math.roundToLong

private data class RgbaColor(val r: Double, val g: Double, val b: Double, val a: Double = 1.0) {
    val luminance: Double
        get() = 0.2126 * linear(r) + 0.7152 * linear(g) + 0.0722 * linear(b)

    fun contrast(other: RgbaColor): Double {
        val l1 = luminance
        val l2 = other.luminance
        return (max(l1, l2) + 0.05) / (min(l1, l2) + 0.05)
    }

    fun withAlpha(alpha: Double): RgbaColor = copy(a = alpha.coerceIn(0.0, 1.0))

    fun compositedOver(bg: RgbaColor): RgbaColor = RgbaColor(
        r = (r * a + bg.r * (1.0 - a)).coerceIn(0.0, 1.0),
        g = (g * a + bg.g * (1.0 - a)).coerceIn(0.0, 1.0),
        b = (b * a + bg.b * (1.0 - a)).coerceIn(0.0, 1.0),
        a = 1.0,
    )

    fun toArgb(opaque: Boolean): Long {
        val alpha = if (opaque) 0xFFL else byte(a)
        return (alpha shl 24) or (byte(r) shl 16) or (byte(g) shl 8) or byte(b)
    }

    companion object {
        fun fromArgb(argb: Long): RgbaColor = RgbaColor(
            r = ((argb ushr 16) and 0xFFL) / 255.0,
            g = ((argb ushr 8) and 0xFFL) / 255.0,
            b = (argb and 0xFFL) / 255.0,
            a = ((argb ushr 24) and 0xFFL) / 255.0,
        )

        fun fromRgb(rgb: Long): RgbaColor = fromArgb(0xFF000000L or (rgb and 0xFFFFFFL))

        fun fromCss(css: String): RgbaColor {
            val clean = css.trim().removePrefix("#").removePrefix("0x").removePrefix("0X")
            return when (clean.length) {
                6 -> fromRgb(clean.toLong(16))
                8 -> fromArgb(clean.toLong(16))
                else -> error("Invalid CSS color: $css")
            }
        }

        private fun linear(v: Double): Double =
            if (v <= 0.03928) v / 12.92 else ((v + 0.055) / 1.055).pow(2.4)

        private fun byte(v: Double): Long =
            (v.coerceIn(0.0, 1.0) * 255.0).roundToLong() and 0xFFL
    }
}

data class TerminalPalette(
    val background: Long,
    val foreground: Long,
    val cursor: Long,
    val selection: Long,
    val ansi: List<Long>,
    val searchHitBackground: Long = 0xFFFFD33DL,
    val searchHitBackgroundCurrent: Long = 0xFFFB8500L,
    val searchHitForeground: Long = 0xFF101211L,
) {
    init {
        require(ansi.size == 16) { "ANSI palette must have exactly 16 colors" }
    }

    val isDark: Boolean get() = RgbaColor.fromArgb(background).luminance < 0.2

    fun palette256(): List<Long> {
        val out = ArrayList<Long>(256)
        for (i in 0 until 15) out.add(ansi[i])
        out.add(ansi[7])
        val levels = intArrayOf(0, 95, 135, 175, 215, 255)
        for (r in levels) {
            for (g in levels) {
                for (b in levels) {
                    out.add(0xFF000000L or (r.toLong() shl 16) or (g.toLong() shl 8) or b.toLong())
                }
            }
        }
        for (i in 0 until 24) {
            val v = (8 + i * 10).toLong()
            out.add(0xFF000000L or (v shl 16) or (v shl 8) or v)
        }
        return out
    }
}

enum class BuiltInTerminalPaletteId(val rawValue: String, val label: String) {
    SHINPHONY_DARK("shinphonyDark", "Shinphony Dark"),
    NORD("nord", "Nord"),
    SOLARIZED_DARK("solarizedDark", "Solarized Dark"),
    SOLARIZED_LIGHT("solarizedLight", "Solarized Light"),
    DRACULA("dracula", "Dracula"),
    ONE_DARK("oneDark", "One Dark"),
    GRUVBOX_DARK("gruvboxDark", "Gruvbox Dark"),
    TOKYO_NIGHT("tokyoNight", "Tokyo Night"),
    CATPPUCCIN_MOCHA("catppuccinMocha", "Catppuccin Mocha"),
    CATPPUCCIN_LATTE("catppuccinLatte", "Catppuccin Latte"),
    GITHUB_LIGHT("githubLight", "GitHub Light"),
    LIGHT_MODERN("lightModern", "VS Code Light Modern"),
    ;

    val isDark: Boolean get() = palette.isDark
    val isBuiltIn: Boolean get() = this != LIGHT_MODERN
    val palette: TerminalPalette get() = BuiltInTerminalThemes.palette(this)

    companion object {
        val builtIns: List<BuiltInTerminalPaletteId>
            get() = entries.filter { it.isBuiltIn }

        fun byRawValue(raw: String?): BuiltInTerminalPaletteId? =
            raw?.let { name -> entries.firstOrNull { it.rawValue == name } }
    }
}

enum class TerminalPaletteChoice(val rawValue: String, val displayName: String) {
    AUTOMATIC("automatic", "Automatic"),
    SHINPHONY_DARK("shinphonyDark", "Shinphony Dark"),
    NORD("nord", "Nord"),
    SOLARIZED_DARK("solarizedDark", "Solarized Dark"),
    SOLARIZED_LIGHT("solarizedLight", "Solarized Light"),
    DRACULA("dracula", "Dracula"),
    ONE_DARK("oneDark", "One Dark"),
    GRUVBOX_DARK("gruvboxDark", "Gruvbox Dark"),
    TOKYO_NIGHT("tokyoNight", "Tokyo Night"),
    CATPPUCCIN_MOCHA("catppuccinMocha", "Catppuccin Mocha"),
    CATPPUCCIN_LATTE("catppuccinLatte", "Catppuccin Latte"),
    GITHUB_LIGHT("githubLight", "GitHub Light"),
    ;

    companion object {
        fun byName(name: String?): TerminalPaletteChoice =
            name?.let { raw -> entries.firstOrNull { it.rawValue == raw } } ?: AUTOMATIC
    }
}

data class TerminalAutoPalettePair(
    val enabled: Boolean = false,
    val light: BuiltInTerminalPaletteId = BuiltInTerminalPaletteId.SOLARIZED_LIGHT,
    val dark: BuiltInTerminalPaletteId = BuiltInTerminalPaletteId.SHINPHONY_DARK,
) {
    fun normalized(): TerminalAutoPalettePair = TerminalAutoPalettePair(
        enabled = enabled,
        light = if (light.isDark) BuiltInTerminalPaletteId.SOLARIZED_LIGHT else light,
        dark = if (dark.isDark) dark else BuiltInTerminalPaletteId.SHINPHONY_DARK,
    )

    fun resolve(isDark: Boolean): BuiltInTerminalPaletteId {
        val pair = normalized()
        return if (isDark) pair.dark else pair.light
    }
}

object BuiltInTerminalThemes {
    private fun make(
        background: String,
        foreground: String,
        cursor: String,
        ansi: List<String>,
        selectionAccent: String = ansi[4],
    ): TerminalPalette {
        val bg = RgbaColor.fromCss(background)
        val fg = RgbaColor.fromCss(foreground)
        val cur = RgbaColor.fromCss(cursor)
        val accent = RgbaColor.fromCss(selectionAccent)
        val ansiColors = ansi.map { RgbaColor.fromCss(it).toArgb(opaque = true) }
        return TerminalPalette(
            background = bg.toArgb(opaque = true),
            foreground = fg.toArgb(opaque = true),
            cursor = cur.toArgb(opaque = true),
            selection = computeSelectionTint(accent, fg, bg).toArgb(opaque = false),
            ansi = ansiColors,
        )
    }

    private fun computeSelectionTint(accent: RgbaColor, foreground: RgbaColor, background: RgbaColor): RgbaColor {
        var faintestVisible: RgbaColor? = null
        for (step in 28 downTo 10) {
            val tint = accent.withAlpha(step / 100.0)
            val tinted = tint.compositedOver(background)
            if (tinted.contrast(background) < 1.25) continue
            faintestVisible = tint
            if (foreground.contrast(tinted) >= 4.5) return tint
        }
        return faintestVisible ?: accent.withAlpha(0.1)
    }

    // Matches native-ios ShinTheme.swift (workspace themes use ui[6] accent as cursor & selection tint).
    private val shinphonyDarkPalette = make(
        background = "#101211",
        foreground = "#e4e8e5",
        cursor = "#80c69a",
        selectionAccent = "#80c69a",
        ansi = listOf(
            "#171b18", "#e78284", "#a6d189", "#e5c890", "#8caaee", "#ca9ee6", "#81c8be", "#d8e2da",
            "#858d87", "#ea999c", "#b5df9b", "#f1d99b", "#a4bdf5", "#d7b5ef", "#99ded3", "#f4f7f4",
        ),
    )

    private val nordPalette = make(
        background = "#2e3440",
        foreground = "#eceff4",
        cursor = "#88c0d0",
        selectionAccent = "#88c0d0",
        ansi = listOf(
            "#3b4252", "#bf616a", "#a3be8c", "#ebcb8b", "#81a1c1", "#b48ead", "#88c0d0", "#e5e9f0",
            "#708098", "#bf616a", "#a3be8c", "#ebcb8b", "#81a1c1", "#b48ead", "#8fbcbb", "#eceff4",
        ),
    )

    private val solarizedLightPalette = make(
        background = "#fdf6e3",
        foreground = "#4c6168",
        cursor = "#206889",
        selectionAccent = "#206889",
        ansi = listOf(
            "#073642", "#dc322f", "#647500", "#916d00", "#268bd2", "#d33682", "#16877e", "#657b83",
            "#586e75", "#cb4b16", "#647500", "#916d00", "#267ca3", "#6c71c4", "#16877e", "#073642",
        ),
    )

    private val lightModernPalette = make(
        background = "#ffffff",
        foreground = "#3b3b3b",
        cursor = "#005fb8",
        selectionAccent = "#005fb8",
        ansi = listOf(
            "#000000", "#cd3131", "#107c10", "#795e26", "#0451a5", "#bc05bc", "#0598bc", "#555555",
            "#666666", "#a31515", "#107c10", "#795e26", "#0451a5", "#7a3e9d", "#087e8b", "#3b3b3b",
        ),
    )

    // Matches native-ios ShinTerminalPalettes.swift (selection tint derived from ansi[4] blue).
    private val solarizedDarkPalette = make(
        background = "#002b36",
        foreground = "#839496",
        cursor = "#93a1a1",
        ansi = listOf(
            "#073642", "#dc322f", "#859900", "#b58900", "#268bd2", "#d33682", "#2aa198", "#eee8d5",
            "#002b36", "#cb4b16", "#586e75", "#657b83", "#839496", "#6c71c4", "#93a1a1", "#fdf6e3",
        ),
    )

    private val draculaPalette = make(
        background = "#282a36",
        foreground = "#f8f8f2",
        cursor = "#f8f8f2",
        ansi = listOf(
            "#21222c", "#ff5555", "#50fa7b", "#f1fa8c", "#bd93f9", "#ff79c6", "#8be9fd", "#f8f8f2",
            "#6272a4", "#ff6e6e", "#69ff94", "#ffffa5", "#d6acff", "#ff92df", "#a4ffff", "#ffffff",
        ),
    )

    private val oneDarkPalette = make(
        background = "#282c34",
        foreground = "#abb2bf",
        cursor = "#528bff",
        ansi = listOf(
            "#282c34", "#e06c75", "#98c379", "#e5c07b", "#61afef", "#c678dd", "#56b6c2", "#abb2bf",
            "#5c6370", "#e06c75", "#98c379", "#d19a66", "#61afef", "#c678dd", "#56b6c2", "#ffffff",
        ),
    )

    private val gruvboxDarkPalette = make(
        background = "#282828",
        foreground = "#ebdbb2",
        cursor = "#ebdbb2",
        ansi = listOf(
            "#282828", "#cc241d", "#98971a", "#d79921", "#458588", "#b16286", "#689d6a", "#a89984",
            "#928374", "#fb4934", "#b8bb26", "#fabd2f", "#83a598", "#d3869b", "#8ec07c", "#ebdbb2",
        ),
    )

    private val tokyoNightPalette = make(
        background = "#1a1b26",
        foreground = "#c0caf5",
        cursor = "#c0caf5",
        ansi = listOf(
            "#15161e", "#f7768e", "#9ece6a", "#e0af68", "#7aa2f7", "#bb9af7", "#7dcfff", "#a9b1d6",
            "#414868", "#f7768e", "#9ece6a", "#e0af68", "#7aa2f7", "#bb9af7", "#7dcfff", "#c0caf5",
        ),
    )

    private val catppuccinMochaPalette = make(
        background = "#1e1e2e",
        foreground = "#cdd6f4",
        cursor = "#f5e0dc",
        ansi = listOf(
            "#45475a", "#f38ba8", "#a6e3a1", "#f9e2af", "#89b4fa", "#f5c2e7", "#94e2d5", "#bac2de",
            "#585b70", "#f38ba8", "#a6e3a1", "#f9e2af", "#89b4fa", "#f5c2e7", "#94e2d5", "#a6adc8",
        ),
    )

    private val catppuccinLattePalette = make(
        background = "#eff1f5",
        foreground = "#4c4f69",
        cursor = "#dc8a78",
        ansi = listOf(
            "#5c5f77", "#d20f39", "#40a02b", "#df8e1d", "#1e66f5", "#ea76cb", "#179299", "#acb0be",
            "#6c6f85", "#d20f39", "#40a02b", "#df8e1d", "#1e66f5", "#ea76cb", "#179299", "#bcc0cc",
        ),
    )

    private val githubLightPalette = make(
        background = "#ffffff",
        foreground = "#1f2328",
        cursor = "#0969da",
        ansi = listOf(
            "#24292f", "#cf222e", "#116329", "#4d2d00", "#0969da", "#8250df", "#1b7c83", "#6e7781",
            "#57606a", "#a40e26", "#1a7f37", "#633c01", "#218bff", "#a475f9", "#3192aa", "#8c959f",
        ),
    )

    fun palette(id: BuiltInTerminalPaletteId): TerminalPalette = when (id) {
        BuiltInTerminalPaletteId.SHINPHONY_DARK -> shinphonyDarkPalette
        BuiltInTerminalPaletteId.NORD -> nordPalette
        BuiltInTerminalPaletteId.SOLARIZED_DARK -> solarizedDarkPalette
        BuiltInTerminalPaletteId.SOLARIZED_LIGHT -> solarizedLightPalette
        BuiltInTerminalPaletteId.DRACULA -> draculaPalette
        BuiltInTerminalPaletteId.ONE_DARK -> oneDarkPalette
        BuiltInTerminalPaletteId.GRUVBOX_DARK -> gruvboxDarkPalette
        BuiltInTerminalPaletteId.TOKYO_NIGHT -> tokyoNightPalette
        BuiltInTerminalPaletteId.CATPPUCCIN_MOCHA -> catppuccinMochaPalette
        BuiltInTerminalPaletteId.CATPPUCCIN_LATTE -> catppuccinLattePalette
        BuiltInTerminalPaletteId.GITHUB_LIGHT -> githubLightPalette
        BuiltInTerminalPaletteId.LIGHT_MODERN -> lightModernPalette
    }

    fun selectionTint(accent: Long, foreground: Long, background: Long): Long =
        computeSelectionTint(
            RgbaColor.fromArgb(accent),
            RgbaColor.fromArgb(foreground),
            RgbaColor.fromArgb(background),
        ).toArgb(opaque = false)

    fun byChoice(
        choice: TerminalPaletteChoice,
        isDark: Boolean,
        autoPair: TerminalAutoPalettePair = TerminalAutoPalettePair(),
    ): TerminalPalette = when (choice) {
        TerminalPaletteChoice.AUTOMATIC -> palette(autoPair.resolve(isDark))
        TerminalPaletteChoice.SHINPHONY_DARK -> shinphonyDarkPalette
        TerminalPaletteChoice.NORD -> nordPalette
        TerminalPaletteChoice.SOLARIZED_DARK -> solarizedDarkPalette
        TerminalPaletteChoice.SOLARIZED_LIGHT -> solarizedLightPalette
        TerminalPaletteChoice.DRACULA -> draculaPalette
        TerminalPaletteChoice.ONE_DARK -> oneDarkPalette
        TerminalPaletteChoice.GRUVBOX_DARK -> gruvboxDarkPalette
        TerminalPaletteChoice.TOKYO_NIGHT -> tokyoNightPalette
        TerminalPaletteChoice.CATPPUCCIN_MOCHA -> catppuccinMochaPalette
        TerminalPaletteChoice.CATPPUCCIN_LATTE -> catppuccinLattePalette
        TerminalPaletteChoice.GITHUB_LIGHT -> githubLightPalette
    }
}

enum class TerminalBundledFont(val displayName: String, val fileName: String) {
    JET_BRAINS_MONO("JetBrains Mono", "JetBrainsMonoNerdFont-Regular.ttf"),
    HACK("Hack", "HackNerdFont-Regular.ttf"),
    MESLO_LGS("Meslo LGS", "MesloLGSNerdFont-Regular.ttf"),
    FIRA_CODE("Fira Code", "FiraCodeNerdFont-Regular.ttf"),
    ;

    val resourceName: String get() = fileName.removeSuffix(".ttf")

    companion object {
        fun byName(name: String?): TerminalBundledFont =
            name?.let { raw -> entries.firstOrNull { it.displayName == raw } } ?: JET_BRAINS_MONO
    }
}

object TerminalFontCatalog {
    val bundledFonts: List<TerminalBundledFont> = TerminalBundledFont.entries
    fun fileName(font: TerminalBundledFont): String = font.fileName
    fun resourceName(font: TerminalBundledFont): String = font.resourceName
    fun byFileName(fileName: String?): TerminalBundledFont? =
        fileName?.let { target -> TerminalBundledFont.entries.firstOrNull { it.fileName == target } }
}

enum class TerminalCursorStyle(val rawValue: String) {
    BLOCK("block"),
    BAR("bar"),
    UNDERLINE("underline"),
}

enum class TerminalFrameRateMode(val rawValue: String) {
    AUTO("auto"),
    HZ_60("hz60"),
    HZ_120("hz120"),
}

class TerminalAppearance(
    val fontFamily: TerminalBundledFont = DEFAULT_FONT_FAMILY,
    fontSize: Double = DEFAULT_FONT_SIZE,
    val cursorStyle: TerminalCursorStyle = TerminalCursorStyle.BLOCK,
    val cursorBlink: Boolean = true,
    val palette: TerminalPaletteChoice = TerminalPaletteChoice.AUTOMATIC,
    val frameRateMode: TerminalFrameRateMode = TerminalFrameRateMode.AUTO,
    val autoPalettePair: TerminalAutoPalettePair = TerminalAutoPalettePair(),
) {
    val fontSize: Double = clampedFontSize(fontSize)

    fun copy(
        fontFamily: TerminalBundledFont = this.fontFamily,
        fontSize: Double = this.fontSize,
        cursorStyle: TerminalCursorStyle = this.cursorStyle,
        cursorBlink: Boolean = this.cursorBlink,
        palette: TerminalPaletteChoice = this.palette,
        frameRateMode: TerminalFrameRateMode = this.frameRateMode,
        autoPalettePair: TerminalAutoPalettePair = this.autoPalettePair,
    ): TerminalAppearance = TerminalAppearance(
        fontFamily = fontFamily,
        fontSize = fontSize,
        cursorStyle = cursorStyle,
        cursorBlink = cursorBlink,
        palette = palette,
        frameRateMode = frameRateMode,
        autoPalettePair = autoPalettePair,
    )

    fun resolvePalette(isDark: Boolean): TerminalPalette =
        BuiltInTerminalThemes.byChoice(palette, isDark, autoPalettePair)

    override fun equals(other: Any?): Boolean =
        other is TerminalAppearance &&
            fontFamily == other.fontFamily &&
            fontSize == other.fontSize &&
            cursorStyle == other.cursorStyle &&
            cursorBlink == other.cursorBlink &&
            palette == other.palette &&
            frameRateMode == other.frameRateMode &&
            autoPalettePair == other.autoPalettePair

    override fun hashCode(): Int {
        var result = fontFamily.hashCode()
        result = 31 * result + fontSize.hashCode()
        result = 31 * result + cursorStyle.hashCode()
        result = 31 * result + cursorBlink.hashCode()
        result = 31 * result + palette.hashCode()
        result = 31 * result + frameRateMode.hashCode()
        result = 31 * result + autoPalettePair.hashCode()
        return result
    }

    override fun toString(): String =
        "TerminalAppearance(fontFamily=$fontFamily, fontSize=$fontSize, cursorStyle=$cursorStyle, " +
            "cursorBlink=$cursorBlink, palette=$palette, frameRateMode=$frameRateMode, autoPalettePair=$autoPalettePair)"

    companion object {
        val DEFAULT_FONT_FAMILY: TerminalBundledFont = TerminalBundledFont.JET_BRAINS_MONO
        const val DEFAULT_FONT_SIZE: Double = 13.0
        const val MIN_FONT_SIZE: Double = 9.0
        const val MAX_FONT_SIZE: Double = 24.0
        const val FONT_SIZE_STEP: Double = 0.5
        val DEFAULT: TerminalAppearance = TerminalAppearance()

        fun clampedFontSize(value: Double): Double {
            if (!value.isFinite()) return DEFAULT_FONT_SIZE
            val stepped = (value / FONT_SIZE_STEP).roundToLong() * FONT_SIZE_STEP
            return stepped.coerceIn(MIN_FONT_SIZE, MAX_FONT_SIZE)
        }
    }
}
