package net.potafree.shinphony.feature.settings

import android.content.Intent
import android.net.Uri
import androidx.compose.ui.platform.LocalContext
import androidx.compose.foundation.background
import androidx.compose.foundation.horizontalScroll
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.widthIn
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.verticalScroll
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.unit.dp
import net.potafree.shinphony.design.ShinSpacing
import net.potafree.shinphony.design.compose.ShinGroupedRow
import net.potafree.shinphony.design.compose.ShinGroupedSection
import net.potafree.shinphony.design.compose.ShinHairline
import net.potafree.shinphony.design.compose.ShinIcon
import net.potafree.shinphony.design.compose.ShinIcons
import net.potafree.shinphony.design.compose.ShinTheme
import net.potafree.shinphony.l10n.ShinStrings

/**
 * Inline monochrome Support & Diagnostics export sheet matching iOS `SupportDiagnosticsViewController`:
 * inset-grouped monospace diagnostic summary card + 1-tap Copy action row + scrub disclosure footer.
 */
@Composable
fun SupportDiagnosticsSheet(
    reportText: String,
    onCopyReport: (String) -> Unit,
    onBack: () -> Unit,
    modifier: Modifier = Modifier,
    showBackButton: Boolean = true,
) {
    val context = LocalContext.current
    val palette = ShinTheme.palette
    val scrollState = rememberScrollState()
    val scrubbed = remember(reportText) { SupportDiagnosticsBuilder.scrub(reportText) }
    var copied by remember { mutableStateOf(false) }

    Column(
        modifier = modifier
            .fillMaxSize()
            .background(Color(palette.groupedBackground))
            .testTag("settings-diagnostics-sheet"),
    ) {
        SettingsTopHeader(
            title = stringResource(ShinStrings.SettingsDiagnosticsTitle.resourceId),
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
                    ShinGroupedRow(
                        title = stringResource(ShinStrings.SettingsPrivacyPolicy.resourceId),
                        showDivider = true,
                        onClick = {
                            runCatching {
                                context.startActivity(Intent(Intent.ACTION_VIEW, Uri.parse("https://shinphony.app/privacy/")).apply {
                                    addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
                                })
                            }
                        },
                        modifier = Modifier.testTag("settings-privacy-policy"),
                    )
                    ShinGroupedRow(
                        title = stringResource(ShinStrings.SettingsSourceCode.resourceId),
                        onClick = {
                            runCatching {
                                context.startActivity(Intent(Intent.ACTION_VIEW, Uri.parse("https://github.com/potafree/shinphony")).apply {
                                    addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
                                })
                            }
                        },
                        modifier = Modifier.testTag("settings-source-code"),
                    )
                }
                ShinGroupedSection(
                    header = stringResource(ShinStrings.SettingsDiagnosticsTitle.resourceId),
                    footer = stringResource(ShinStrings.SettingsDiagnosticsScrubNote.resourceId),
                    modifier = Modifier.testTag("settings-diagnostics-section"),
                ) {
                    Box(
                        modifier = Modifier
                            .fillMaxWidth()
                            .horizontalScroll(rememberScrollState())
                            .padding(horizontal = ShinSpacing.lg.dp, vertical = 14.dp),
                    ) {
                        Text(
                            text = scrubbed,
                            color = Color(palette.text),
                            softWrap = false,
                            style = ShinTheme.typography.monoMeta,
                            modifier = Modifier.testTag("diagnostics-report-text"),
                        )
                    }

                    ShinHairline(startIndent = ShinSpacing.lg.dp)

                    ShinGroupedRow(
                        title = stringResource(ShinStrings.SettingsDiagnosticsCopy.resourceId),
                        trailingContent = {
                            ShinIcon(
                                imageVector = if (copied) ShinIcons.Check else ShinIcons.Copy,
                                contentDescription = null,
                                tint = Color(if (copied) palette.live else palette.tertiary),
                                size = 18.dp,
                            )
                        },
                        showChevron = false,
                        showDivider = copied,
                        onClick = {
                            onCopyReport(scrubbed)
                            copied = true
                        },
                        modifier = Modifier.testTag("diagnostics-copy-button"),
                    )

                    if (copied) {
                        Text(
                            text = stringResource(ShinStrings.SettingsDiagnosticsCopied.resourceId),
                            color = Color(palette.secondary),
                            style = ShinTheme.typography.footnote,
                            modifier = Modifier
                                .padding(horizontal = ShinSpacing.lg.dp, vertical = 10.dp)
                                .testTag("diagnostics-copied-notice"),
                        )
                    }
                }
            }
        }
    }
}
