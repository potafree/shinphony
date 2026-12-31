package net.potafree.shinphony.feature.settings

import androidx.compose.foundation.background
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.widthIn
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.text.KeyboardOptions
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
import androidx.compose.ui.text.input.ImeAction
import androidx.compose.ui.text.input.KeyboardType
import androidx.compose.ui.unit.dp
import net.potafree.shinphony.design.ShinSpacing
import net.potafree.shinphony.design.compose.ShinGroupedSection
import net.potafree.shinphony.design.compose.ShinIcon
import net.potafree.shinphony.design.compose.ShinIcons
import net.potafree.shinphony.design.compose.ShinPrimaryButton
import net.potafree.shinphony.design.compose.ShinSecondaryButton
import net.potafree.shinphony.design.compose.ShinTheme
import net.potafree.shinphony.l10n.ShinStrings

/**
 * Inline monochrome SSH private key import sheet supporting Android SAF document selection
 * (via caller-wired `onPickDocument`, zero external storage permissions) OR direct paste.
 */
@Composable
fun KeyImportSheet(
    onPickDocument: () -> Unit,
    onImport: (label: String, pemText: String, passphrase: String?) -> Unit,
    onBack: () -> Unit,
    modifier: Modifier = Modifier,
    initialLabel: String = "",
    initialPemText: String = "",
    externalError: SshKeyImportError? = null,
) {
    val palette = ShinTheme.palette
    val scrollState = rememberScrollState()
    var label by remember(initialLabel) { mutableStateOf(initialLabel) }
    var pemText by remember(initialPemText) { mutableStateOf(initialPemText) }
    var passphrase by remember { mutableStateOf("") }
    var validationError by remember(externalError, initialPemText) { mutableStateOf(externalError) }

    Column(
        modifier = modifier
            .fillMaxSize()
            .background(Color(palette.groupedBackground))
            .testTag("settings-key-import-sheet"),
    ) {
        SettingsTopHeader(
            title = stringResource(ShinStrings.SettingsSshKeyImport.resourceId),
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
                    Column(
                        modifier = Modifier
                            .fillMaxWidth()
                            .padding(ShinSpacing.lg.dp),
                        verticalArrangement = Arrangement.spacedBy(ShinSpacing.md.dp),
                    ) {
                        ShinSecondaryButton(
                            text = stringResource(ShinStrings.SettingsSshKeyImport.resourceId),
                            leadingIcon = ShinIcons.Folder,
                            onClick = onPickDocument,
                            modifier = Modifier
                                .fillMaxWidth()
                                .testTag("key-import-pick-file"),
                        )

                        SettingsHairline()

                        SettingsTextField(
                            label = stringResource(ShinStrings.ServerName.resourceId),
                            value = label,
                            onValueChange = { label = it },
                            leadingIcon = ShinIcons.Edit,
                            keyboardOptions = KeyboardOptions(
                                keyboardType = KeyboardType.Ascii,
                                autoCorrectEnabled = false,
                                imeAction = ImeAction.Next,
                            ),
                            testTag = "key-import-label-input",
                        )

                        SettingsTextField(
                            label = stringResource(ShinStrings.ServerAuthPrivateKey.resourceId),
                            value = pemText,
                            onValueChange = {
                                pemText = it
                                validationError = null
                            },
                            placeholder = stringResource(ShinStrings.ServerPrivateKeyHint.resourceId),
                            monospace = true,
                            singleLine = false,
                            isError = validationError != null && validationError != SshKeyImportError.PASSPHRASE_REQUIRED,
                            keyboardOptions = KeyboardOptions(
                                keyboardType = KeyboardType.Ascii,
                                autoCorrectEnabled = false,
                            ),
                            testTag = "key-import-pem-input",
                        )

                        SettingsTextField(
                            label = stringResource(ShinStrings.ServerPassphraseHint.resourceId),
                            value = passphrase,
                            onValueChange = {
                                passphrase = it
                                if (validationError == SshKeyImportError.PASSPHRASE_REQUIRED) {
                                    validationError = null
                                }
                            },
                            isPassword = true,
                            leadingIcon = ShinIcons.Lock,
                            isError = validationError == SshKeyImportError.PASSPHRASE_REQUIRED,
                            keyboardOptions = KeyboardOptions(
                                keyboardType = KeyboardType.Password,
                                autoCorrectEnabled = false,
                                imeAction = ImeAction.Done,
                            ),
                            testTag = "key-import-passphrase-input",
                        )

                        if (validationError != null) {
                            Row(
                                horizontalArrangement = Arrangement.spacedBy(6.dp),
                                verticalAlignment = Alignment.CenterVertically,
                                modifier = Modifier.testTag("key-import-error"),
                            ) {
                                ShinIcon(
                                    imageVector = ShinIcons.Warning,
                                    contentDescription = null,
                                    tint = Color(palette.danger),
                                    size = 14.dp,
                                )
                                Text(
                                    text = stringResource(ShinStrings.SettingsSshKeyImportError.resourceId),
                                    color = Color(palette.danger),
                                    style = ShinTheme.typography.footnote,
                                )
                            }
                        }

                        ShinPrimaryButton(
                            text = stringResource(ShinStrings.CommonSave.resourceId),
                            leadingIcon = ShinIcons.Key,
                            onClick = {
                                when (val result = SshKeyImportValidator.validate(pemText, passphrase.ifBlank { null })) {
                                    is SshKeyImportValidation.Valid -> {
                                        validationError = null
                                        onImport(label.trim(), pemText.trim(), passphrase.ifBlank { null })
                                    }
                                    is SshKeyImportValidation.Invalid -> {
                                        validationError = result.reason
                                    }
                                }
                            },
                            modifier = Modifier
                                .fillMaxWidth()
                                .testTag("key-import-submit"),
                        )
                    }
                }
            }
        }
    }
}
