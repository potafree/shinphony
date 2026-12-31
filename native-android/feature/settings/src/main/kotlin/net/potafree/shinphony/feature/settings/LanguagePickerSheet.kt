package net.potafree.shinphony.feature.settings

import androidx.compose.foundation.background
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.widthIn
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.verticalScroll
import androidx.compose.runtime.Composable
import androidx.compose.runtime.remember
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.unit.dp
import net.potafree.shinphony.design.ShinSpacing
import net.potafree.shinphony.design.compose.ShinGroupedSection
import net.potafree.shinphony.design.compose.ShinTheme
import net.potafree.shinphony.l10n.ShinStrings

internal data class LanguageOption(
    val tag: String,
    val autonymResId: Int,
    val localizedNameResId: Int,
)

internal object LanguageCatalog {
    val options: List<LanguageOption> = listOf(
        LanguageOption("en", ShinStrings.SettingsLanguageNameEn.resourceId, ShinStrings.SettingsLanguageSubEn.resourceId),
        LanguageOption("zh-CN", ShinStrings.SettingsLanguageNameZhCn.resourceId, ShinStrings.SettingsLanguageSubZhCn.resourceId),
        LanguageOption("zh-TW", ShinStrings.SettingsLanguageNameZhTw.resourceId, ShinStrings.SettingsLanguageSubZhTw.resourceId),
        LanguageOption("ja", ShinStrings.SettingsLanguageNameJa.resourceId, ShinStrings.SettingsLanguageSubJa.resourceId),
        LanguageOption("ko", ShinStrings.SettingsLanguageNameKo.resourceId, ShinStrings.SettingsLanguageSubKo.resourceId),
        LanguageOption("de", ShinStrings.SettingsLanguageNameDe.resourceId, ShinStrings.SettingsLanguageSubDe.resourceId),
        LanguageOption("fr", ShinStrings.SettingsLanguageNameFr.resourceId, ShinStrings.SettingsLanguageSubFr.resourceId),
        LanguageOption("es", ShinStrings.SettingsLanguageNameEs.resourceId, ShinStrings.SettingsLanguageSubEs.resourceId),
    )

    fun displayResIdFor(tag: String?): Int {
        val normalized = SupportedAppLanguages.normalize(tag) ?: return ShinStrings.SettingsLanguageSystemDefault.resourceId
        return options.firstOrNull { it.tag == normalized }?.autonymResId
            ?: ShinStrings.SettingsLanguageSystemDefault.resourceId
    }
}

/**
 * Inline monochrome language picker matching iOS `LanguageSettingsViewController` inset-grouped layout.
 */
@Composable
fun LanguagePickerSheet(
    selectedTag: String?,
    onSelectLanguage: (String?) -> Unit,
    onBack: () -> Unit,
    modifier: Modifier = Modifier,
    showBackButton: Boolean = true,
) {
    val normalizedSelected = remember(selectedTag) { SupportedAppLanguages.normalize(selectedTag) }
    val palette = ShinTheme.palette
    val scrollState = rememberScrollState()

    Column(
        modifier = modifier
            .fillMaxSize()
            .background(Color(palette.groupedBackground))
            .testTag("settings-language-picker"),
    ) {
        SettingsTopHeader(
            title = stringResource(ShinStrings.SettingsLanguagePickerTitle.resourceId),
            onBack = onBack,
            backTestTag = "settings-subsheet-back",
            showBackButton = showBackButton,
        )
        Box(
            modifier = Modifier
                .fillMaxSize()
                .verticalScroll(scrollState),
            contentAlignment = Alignment.TopCenter,
        ) {
            Column(
                modifier = Modifier
                    .widthIn(max = SettingsReadableMaxWidth)
                    .fillMaxWidth()
                    .padding(horizontal = ShinSpacing.lg.dp, vertical = ShinSpacing.md.dp),
                verticalArrangement = Arrangement.spacedBy(20.dp),
            ) {
                ShinGroupedSection {
                    SettingsOptionRow(
                        title = stringResource(ShinStrings.SettingsLanguageSystemDefault.resourceId),
                        subtitle = stringResource(ShinStrings.SettingsLanguageSystemDefaultSubtitle.resourceId),
                        selected = normalizedSelected == null,
                        showDivider = true,
                        onClick = { onSelectLanguage(null) },
                        testTag = "settings-lang-option-system",
                    )
                    LanguageCatalog.options.forEachIndexed { index, option ->
                        SettingsOptionRow(
                            title = stringResource(option.autonymResId),
                            subtitle = stringResource(option.localizedNameResId),
                            selected = normalizedSelected == option.tag,
                            showDivider = index < LanguageCatalog.options.lastIndex,
                            onClick = { onSelectLanguage(option.tag) },
                            testTag = "settings-lang-option-${option.tag}",
                        )
                    }
                }
            }
        }
    }
}
