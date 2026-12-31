package net.potafree.shinphony.design

/** D3 semantic ARGB tokens, independent of the terminal palette and UI toolkit. */
data class ShinPalette(
    val background: Long,
    val sidebar: Long,
    val surface: Long,
    val raised: Long,
    val hairline: Long,
    val text: Long,
    val secondary: Long,
    val tertiary: Long,
    val accent: Long,
    val onAccent: Long,
    val success: Long,
    val warning: Long,
    val danger: Long,
    val border: Long = hairline,
    val cardBorder: Long = hairline,
    val accentSubtle: Long = raised,
    val conflict: Long = warning,
    val groupedBackground: Long = raised,
    val groupedCard: Long = surface,
    val pillBackground: Long = raised,
    val segmentTrack: Long = raised,
    val segmentActive: Long = surface,
    val idle: Long = tertiary,
    val disabledText: Long = tertiary,
    val switchTrackOff: Long = raised,
    val switchThumbOff: Long = surface,
) {
    /** Semantic live indicator token (alias of [success]). */
    val live: Long get() = success

    /** Semantic needs-attention indicator token (alias of [warning]). */
    val needsYou: Long get() = warning

    companion object {
        val Light = ShinPalette(
            background = 0xFFFFFFFFL,
            sidebar = 0xFFF9F9F9L,
            surface = 0xFFFFFFFFL,
            raised = 0xFFF4F4F4L,
            hairline = 0xFFE5E5E5L,
            text = 0xFF0D0D0DL,
            secondary = 0xFF5D5D5DL,
            tertiary = 0xFF6E6E6EL,
            accent = 0xFF0D0D0DL,
            onAccent = 0xFFFFFFFFL,
            success = 0xFF1F7A35L,
            warning = 0xFFA35600L,
            danger = 0xFFC62828L,
            border = 0xFFC9C9C9L,
            cardBorder = 0xFFE5E5E5L,
            accentSubtle = 0xFFF0F0F0L,
            conflict = 0xFF8944ABL,
            groupedBackground = 0xFFF5F5F5L,
            groupedCard = 0xFFFFFFFFL,
            pillBackground = 0xFFEFEFEFL,
            segmentTrack = 0xFFEBEBEBL,
            segmentActive = 0xFFFFFFFFL,
            idle = 0xFF8E8E8EL,
            disabledText = 0x610D0D0DL,
            switchTrackOff = 0xFFDCDCDCL,
            switchThumbOff = 0xFFFFFFFFL,
        )

        val Dark = ShinPalette(
            background = 0xFF212121L,
            sidebar = 0xFF171717L,
            surface = 0xFF2F2F2FL,
            raised = 0xFF3A3A3AL,
            hairline = 0x1AFFFFFFL,
            text = 0xFFECECECL,
            secondary = 0xFFB4B4B4L,
            tertiary = 0xFFA3A3A3L,
            accent = 0xFFFFFFFFL,
            onAccent = 0xFF0D0D0DL,
            success = 0xFF30D158L,
            warning = 0xFFF0B455L,
            danger = 0xFFFF8A80L,
            border = 0xFF4A4A4AL,
            cardBorder = 0x00000000L,
            accentSubtle = 0xFF444444L,
            conflict = 0xFFDA8FFFL,
            groupedBackground = 0xFF141414L,
            groupedCard = 0xFF1F1F1FL,
            pillBackground = 0xFF2B2B2BL,
            segmentTrack = 0xFF262626L,
            segmentActive = 0xFF3A3A3AL,
            idle = 0xFF7A7A7AL,
            disabledText = 0x61ECECECL,
            switchTrackOff = 0xFF383838L,
            switchThumbOff = 0xFFB4B4B4L,
        )

        /** Cool-only server identity colours matching iOS ShinTheme (never status colours). */
        val automaticIdentityColors: List<Long> = listOf(
            0xFF8CAAEEL,
            0xFFCA9EE6L,
            0xFF81C8BEL,
            0xFF99D1DBL,
            0xFFA5ADCEL,
        )

        /** Deterministic FNV-1a server identity colour matching iOS ShinTheme.automaticIdentityColor. */
        fun automaticIdentityColor(seed: String): Long {
            var hash = 0x811C9DC5u
            for (byte in seed.encodeToByteArray()) {
                hash = hash xor (byte.toUInt() and 0xFFu)
                hash = (hash * 0x01000193u) and 0x7FFF_FFFFu
            }
            val index = (hash % automaticIdentityColors.size.toUInt()).toInt()
            return automaticIdentityColors[index]
        }
    }
}
