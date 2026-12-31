package net.potafree.shinphony.feature.settings

internal enum class SettingsLayoutMode {
    SINGLE_PANE,
    TWO_PANE_EXPANDED,
    TWO_PANE_BOOK,
}

internal data class SettingsLayoutSpec(
    val mode: SettingsLayoutMode,
    val leftPaneWidthDp: Float,
    val hingeWidthDp: Float,
) {
    val isTwoPane: Boolean
        get() = mode != SettingsLayoutMode.SINGLE_PANE
}

internal object SettingsTwoPaneLayout {
    const val EXPANDED_MIN_WIDTH_DP = 840f
    const val AX_FONT_SCALE_THRESHOLD = 1.5f
    const val AX_COLLAPSE_MAX_WIDTH_DP = 1000f
    const val DEFAULT_SIDEBAR_WIDTH_DP = 320f

    fun resolve(
        maxWidthDp: Float,
        fontScale: Float = 1.0f,
        bookHingeLeftDp: Float = 0f,
        bookHingeWidthDp: Float = 0f,
    ): SettingsLayoutSpec {
        val hasBookHinge = bookHingeWidthDp > 0f &&
            bookHingeLeftDp > 0f &&
            (bookHingeLeftDp + bookHingeWidthDp) < maxWidthDp
        if (hasBookHinge) {
            return SettingsLayoutSpec(
                mode = SettingsLayoutMode.TWO_PANE_BOOK,
                leftPaneWidthDp = bookHingeLeftDp,
                hingeWidthDp = bookHingeWidthDp,
            )
        }
        val blockedByAx = fontScale >= AX_FONT_SCALE_THRESHOLD && maxWidthDp < AX_COLLAPSE_MAX_WIDTH_DP
        if (maxWidthDp >= EXPANDED_MIN_WIDTH_DP && !blockedByAx) {
            return SettingsLayoutSpec(
                mode = SettingsLayoutMode.TWO_PANE_EXPANDED,
                leftPaneWidthDp = DEFAULT_SIDEBAR_WIDTH_DP,
                hingeWidthDp = 0f,
            )
        }
        return SettingsLayoutSpec(
            mode = SettingsLayoutMode.SINGLE_PANE,
            leftPaneWidthDp = maxWidthDp,
            hingeWidthDp = 0f,
        )
    }
}

internal enum class SettingsTwoPaneCategory {
    LANGUAGE,
    TERMINAL,
    VOICE,
    NOTIFICATIONS,
    SECURITY,
    SSH_KEYS,
    DIAGNOSTICS,
    LICENSES,
}

internal object SettingsTwoPaneNavigation {
    val DEFAULT_CATEGORY: SettingsTwoPaneCategory = SettingsTwoPaneCategory.LANGUAGE

    fun isNestedDetail(subSheet: SettingsSubSheet): Boolean = when (subSheet) {
        SettingsSubSheet.PUSH_SETUP,
        SettingsSubSheet.NOTIFICATION_PREVIEW,
        SettingsSubSheet.KNOWN_HOSTS,
        SettingsSubSheet.KEY_DETAIL,
        SettingsSubSheet.KEY_IMPORT,
        -> true
        else -> false
    }

    fun categoryForSubSheet(subSheet: SettingsSubSheet): SettingsTwoPaneCategory? = when (subSheet) {
        SettingsSubSheet.NONE -> null
        SettingsSubSheet.LANGUAGE_PICKER -> SettingsTwoPaneCategory.LANGUAGE
        SettingsSubSheet.VOICE_SETTINGS -> SettingsTwoPaneCategory.VOICE
        SettingsSubSheet.PUSH_SETUP,
        SettingsSubSheet.NOTIFICATION_PREVIEW,
        -> SettingsTwoPaneCategory.NOTIFICATIONS
        SettingsSubSheet.KNOWN_HOSTS -> SettingsTwoPaneCategory.SECURITY
        SettingsSubSheet.SSH_KEYS,
        SettingsSubSheet.KEY_DETAIL,
        SettingsSubSheet.KEY_IMPORT,
        -> SettingsTwoPaneCategory.SSH_KEYS
        SettingsSubSheet.DIAGNOSTICS -> SettingsTwoPaneCategory.DIAGNOSTICS
        SettingsSubSheet.LICENSES -> SettingsTwoPaneCategory.LICENSES
    }
}
