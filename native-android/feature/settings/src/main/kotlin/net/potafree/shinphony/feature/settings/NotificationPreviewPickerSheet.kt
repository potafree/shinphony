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
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.unit.dp
import net.potafree.shinphony.core.models.notification.NotificationPreviewMode
import net.potafree.shinphony.design.ShinSpacing
import net.potafree.shinphony.design.compose.ShinGroupedSection
import net.potafree.shinphony.design.compose.ShinTheme
import net.potafree.shinphony.l10n.ShinStrings

/**
 * Inline monochrome 3-tier Notification Preview privacy picker
 * (Full / Generic / Private; zero Dialog/AlertDialog/Popup/ModalBottomSheet).
 */
@Composable
fun NotificationPreviewPickerSheet(
    selectedMode: NotificationPreviewMode,
    onSelectMode: (NotificationPreviewMode) -> Unit,
    onBack: () -> Unit,
    modifier: Modifier = Modifier,
) {
    val palette = ShinTheme.palette
    val scrollState = rememberScrollState()

    Column(
        modifier = modifier
            .fillMaxSize()
            .background(Color(palette.groupedBackground))
            .testTag("settings-push-preview-sheet"),
    ) {
        SettingsTopHeader(
            title = stringResource(ShinStrings.SettingsPushPreviewTitle.resourceId),
            onBack = onBack,
            backTestTag = "settings-subsheet-back",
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
                    NotificationPreviewMode.entries.forEachIndexed { index, mode ->
                        val (titleRes, descRes) = when (mode) {
                            NotificationPreviewMode.FULL ->
                                ShinStrings.SettingsPushPreviewFull.resourceId to
                                    ShinStrings.SettingsPushPreviewFullDesc.resourceId
                            NotificationPreviewMode.GENERIC ->
                                ShinStrings.SettingsPushPreviewGeneric.resourceId to
                                    ShinStrings.SettingsPushPreviewGenericDesc.resourceId
                            NotificationPreviewMode.PRIVATE ->
                                ShinStrings.SettingsPushPreviewPrivate.resourceId to
                                    ShinStrings.SettingsPushPreviewPrivateDesc.resourceId
                        }
                        SettingsOptionRow(
                            title = stringResource(titleRes),
                            subtitle = stringResource(descRes),
                            selected = selectedMode == mode,
                            showDivider = index < NotificationPreviewMode.entries.lastIndex,
                            onClick = { onSelectMode(mode) },
                            testTag = "push-preview-option-${mode.rawValue}",
                        )
                    }
                }
            }
        }
    }
}

internal fun notificationPreviewLabelResId(mode: NotificationPreviewMode): Int = when (mode) {
    NotificationPreviewMode.FULL -> ShinStrings.SettingsPushPreviewFull.resourceId
    NotificationPreviewMode.GENERIC -> ShinStrings.SettingsPushPreviewGeneric.resourceId
    NotificationPreviewMode.PRIVATE -> ShinStrings.SettingsPushPreviewPrivate.resourceId
}
