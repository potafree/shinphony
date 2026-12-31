package net.potafree.shinphony.feature.settings

import android.content.Context
import androidx.compose.foundation.background
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.widthIn
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.text.BasicText
import androidx.compose.foundation.text.selection.SelectionContainer
import androidx.compose.foundation.verticalScroll
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.text.TextStyle
import androidx.compose.ui.text.font.FontFamily
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import net.potafree.shinphony.design.ShinSpacing
import net.potafree.shinphony.design.compose.ShinGroupedRow
import net.potafree.shinphony.design.compose.ShinGroupedSection
import net.potafree.shinphony.design.compose.ShinIcons
import net.potafree.shinphony.design.compose.ShinTheme
import net.potafree.shinphony.l10n.ShinStrings

internal data class LicenseEntry(
    val id: String,
    val titleResId: Int,
    val descriptionResId: Int,
    val assetFileName: String,
)

internal object LicenseNoticeCatalog {
    val entries: List<LicenseEntry> = listOf(
        LicenseEntry(
            id = "shinphony",
            titleResId = ShinStrings.SettingsLicenseShinphony.resourceId,
            descriptionResId = ShinStrings.SettingsLicenseShinphonyDesc.resourceId,
            assetFileName = "shinphony.txt",
        ),
        LicenseEntry(
            id = "ghostty-vt",
            titleResId = ShinStrings.SettingsLicenseGhostty.resourceId,
            descriptionResId = ShinStrings.SettingsLicenseGhosttyDesc.resourceId,
            assetFileName = "ghostty-vt.txt",
        ),
        LicenseEntry(
            id = "libssh2",
            titleResId = ShinStrings.SettingsLicenseLibssh2.resourceId,
            descriptionResId = ShinStrings.SettingsLicenseLibssh2Desc.resourceId,
            assetFileName = "libssh2.txt",
        ),
        LicenseEntry(
            id = "openssl",
            titleResId = ShinStrings.SettingsLicenseOpenssl.resourceId,
            descriptionResId = ShinStrings.SettingsLicenseOpensslDesc.resourceId,
            assetFileName = "openssl.txt",
        ),
        LicenseEntry(
            id = "md4c",
            titleResId = ShinStrings.SettingsLicenseMd4c.resourceId,
            descriptionResId = ShinStrings.SettingsLicenseMd4cDesc.resourceId,
            assetFileName = "md4c.txt",
        ),
        LicenseEntry(
            id = "cmermaid",
            titleResId = ShinStrings.SettingsLicenseCmermaid.resourceId,
            descriptionResId = ShinStrings.SettingsLicenseCmermaidDesc.resourceId,
            assetFileName = "cmermaid.txt",
        ),
        LicenseEntry(
            id = "tink",
            titleResId = ShinStrings.SettingsLicenseTink.resourceId,
            descriptionResId = ShinStrings.SettingsLicenseTinkDesc.resourceId,
            assetFileName = "tink.txt",
        ),
        LicenseEntry(
            id = "zxing",
            titleResId = ShinStrings.SettingsLicenseZxing.resourceId,
            descriptionResId = ShinStrings.SettingsLicenseZxingDesc.resourceId,
            assetFileName = "zxing.txt",
        ),
        LicenseEntry(
            id = "firacode-nerd-font",
            titleResId = ShinStrings.SettingsLicenseFiracode.resourceId,
            descriptionResId = ShinStrings.SettingsLicenseFiracodeDesc.resourceId,
            assetFileName = "firacode-nerd-font.txt",
        ),
        LicenseEntry(
            id = "hack-nerd-font",
            titleResId = ShinStrings.SettingsLicenseHack.resourceId,
            descriptionResId = ShinStrings.SettingsLicenseHackDesc.resourceId,
            assetFileName = "hack-nerd-font.txt",
        ),
        LicenseEntry(
            id = "jetbrainsmono-nerd-font",
            titleResId = ShinStrings.SettingsLicenseJetbrainsmono.resourceId,
            descriptionResId = ShinStrings.SettingsLicenseJetbrainsmonoDesc.resourceId,
            assetFileName = "jetbrainsmono-nerd-font.txt",
        ),
        LicenseEntry(
            id = "meslolgs-nerd-font",
            titleResId = ShinStrings.SettingsLicenseMeslolgs.resourceId,
            descriptionResId = ShinStrings.SettingsLicenseMeslolgsDesc.resourceId,
            assetFileName = "meslolgs-nerd-font.txt",
        ),
    )

    fun loadNoticeText(context: Context, entry: LicenseEntry): String =
        context.assets.open("licenses/${entry.assetFileName}").bufferedReader(Charsets.UTF_8).use {
            it.readText()
        }
}

/**
 * Inline monochrome open-source licenses view (zero Dialog/AlertDialog/Popup/ModalBottomSheet).
 * Tapping any entry expands or displays its full required copyright and license notice text.
 */
@Composable
fun LicensesSheet(
    onBack: () -> Unit,
    modifier: Modifier = Modifier,
    showBackButton: Boolean = true,
) {
    val palette = ShinTheme.palette
    val context = LocalContext.current
    var selectedId by rememberSaveable { mutableStateOf<String?>(null) }
    val selectedEntry = remember(selectedId) {
        LicenseNoticeCatalog.entries.firstOrNull { it.id == selectedId }
    }

    if (selectedEntry != null) {
        val noticeText = remember(selectedEntry.id) {
            runCatching { LicenseNoticeCatalog.loadNoticeText(context, selectedEntry) }.getOrDefault("")
        }
        val detailScroll = rememberScrollState()
        Column(
            modifier = modifier
                .fillMaxSize()
                .background(Color(palette.groupedBackground))
                .testTag("settings-licenses-detail"),
        ) {
            SettingsTopHeader(
                title = stringResource(selectedEntry.titleResId),
                onBack = { selectedId = null },
                backTestTag = "settings-license-detail-back",
                showBackButton = true,
            )
            Box(
                modifier = Modifier
                    .fillMaxSize()
                    .verticalScroll(detailScroll),
                contentAlignment = Alignment.TopCenter,
            ) {
                Column(
                    modifier = Modifier
                        .widthIn(max = SettingsReadableMaxWidth)
                        .fillMaxWidth()
                        .padding(horizontal = ShinSpacing.lg.dp, vertical = ShinSpacing.md.dp),
                ) {
                    ShinGroupedSection {
                        SelectionContainer {
                            BasicText(
                                text = noticeText,
                                modifier = Modifier
                                    .fillMaxWidth()
                                    .padding(ShinSpacing.md.dp)
                                    .testTag("settings-license-detail-text"),
                                style = TextStyle(
                                    color = Color(palette.text),
                                    fontFamily = FontFamily.Monospace,
                                    fontSize = 12.sp,
                                    lineHeight = 17.sp,
                                ),
                            )
                        }
                    }
                }
            }
        }
        return
    }

    val scrollState = rememberScrollState()
    Column(
        modifier = modifier
            .fillMaxSize()
            .background(Color(palette.groupedBackground))
            .testTag("settings-licenses-sheet"),
    ) {
        SettingsTopHeader(
            title = stringResource(ShinStrings.SettingsLicensesTitle.resourceId),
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
                    LicenseNoticeCatalog.entries.forEachIndexed { index, entry ->
                        ShinGroupedRow(
                            title = stringResource(entry.titleResId),
                            subtitle = stringResource(entry.descriptionResId),
                            leadingIcon = ShinIcons.FileText,
                            leadingIconInBadge = true,
                            showChevron = true,
                            showDivider = index < LicenseNoticeCatalog.entries.lastIndex,
                            modifier = Modifier.testTag("settings-license-row-${entry.id}"),
                            onClick = { selectedId = entry.id },
                        )
                    }
                }
            }
        }
    }
}
