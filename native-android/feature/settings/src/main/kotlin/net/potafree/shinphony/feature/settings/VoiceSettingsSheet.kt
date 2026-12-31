package net.potafree.shinphony.feature.settings

import android.content.Context
import android.os.Build
import android.speech.SpeechRecognizer
import androidx.compose.foundation.background
import androidx.compose.ui.platform.LocalContext
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.widthIn
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.text.KeyboardOptions
import androidx.compose.foundation.verticalScroll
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
import net.potafree.shinphony.core.models.voice.VoiceCloudConfig
import net.potafree.shinphony.core.models.voice.VoiceProviderMode
import net.potafree.shinphony.design.ShinSpacing
import net.potafree.shinphony.design.compose.ShinBadge
import net.potafree.shinphony.design.compose.ShinBadgeTone
import net.potafree.shinphony.design.compose.ShinDestructiveButton
import net.potafree.shinphony.design.compose.ShinGroupedSection
import net.potafree.shinphony.design.compose.ShinIcons
import net.potafree.shinphony.design.compose.ShinPrimaryButton
import net.potafree.shinphony.design.compose.ShinTheme
import net.potafree.shinphony.l10n.ShinStrings

fun isOnDeviceSpeechAvailable(context: Context): Boolean =
    isOnDeviceSpeechAvailable(Build.VERSION.SDK_INT) {
        SpeechRecognizer.isOnDeviceRecognitionAvailable(context)
    }

internal fun isOnDeviceSpeechAvailable(sdkInt: Int, probe: () -> Boolean): Boolean =
    sdkInt >= Build.VERSION_CODES.S && runCatching(probe).getOrDefault(false)

fun effectiveVoiceProviderLabelRes(provider: VoiceProviderMode, onDeviceSpeechAvailable: Boolean): Int =
    when {
        provider == VoiceProviderMode.CLOUD_WHISPER -> ShinStrings.SettingsVoiceProviderCloud.resourceId
        onDeviceSpeechAvailable -> ShinStrings.SettingsVoiceProviderDevice.resourceId
        else -> ShinStrings.SettingsVoiceProviderSystem.resourceId
    }

@Composable
internal fun rememberOnDeviceSpeechAvailable(): Boolean {
    val context = LocalContext.current
    return remember(context) { isOnDeviceSpeechAvailable(context) }
}

/**
 * Inline monochrome Voice Dictation settings sheet matching iOS `VoiceSettingsViewController`:
 * inset-grouped provider selector + R26 label-above `ShinTextField`s for Cloud Whisper config & API key.
 */
@Composable
fun VoiceSettingsSheet(
    providerMode: VoiceProviderMode,
    cloudConfig: VoiceCloudConfig,
    hasApiKey: Boolean,
    onSelectProviderMode: (VoiceProviderMode) -> Unit,
    onSaveCloudConfig: (endpointUrl: String, model: String, languageHint: String) -> Boolean,
    onSaveApiKey: (String) -> Boolean,
    onClearApiKey: () -> Unit,
    onBack: () -> Unit,
    modifier: Modifier = Modifier,
    showBackButton: Boolean = true,
    onConfigureRewrite: (Boolean, String) -> Unit = { _, _ -> },
    onDeviceSpeechAvailable: Boolean = rememberOnDeviceSpeechAvailable(),
) {
    val palette = ShinTheme.palette
    val scrollState = rememberScrollState()
    var endpointDraft by remember(cloudConfig.endpointUrl) { mutableStateOf(cloudConfig.endpointUrl) }
    var modelDraft by remember(cloudConfig.model) { mutableStateOf(cloudConfig.model) }
    var apiKeyDraft by remember { mutableStateOf("") }
    var endpointInvalid by remember { mutableStateOf(false) }
    var rewriteEnabled by remember(cloudConfig.rewriteEnabled) { mutableStateOf(cloudConfig.rewriteEnabled) }
    var rewriteModel by remember(cloudConfig.rewriteModel) { mutableStateOf(cloudConfig.rewriteModel) }

    Column(
        modifier = modifier
            .fillMaxSize()
            .background(Color(palette.groupedBackground))
            .testTag("settings-voice-sheet"),
    ) {
        SettingsTopHeader(
            title = stringResource(ShinStrings.SettingsVoiceTitle.resourceId),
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
                ShinGroupedSection(
                    header = stringResource(ShinStrings.SettingsVoiceDictation.resourceId),
                    footer = stringResource(
                        if (providerMode == VoiceProviderMode.ON_DEVICE && !onDeviceSpeechAvailable)
                            ShinStrings.SettingsVoiceSystemDisclosure.resourceId
                        else ShinStrings.SettingsVoiceDictationDesc.resourceId,
                    ),
                    modifier = Modifier.testTag("settings-voice-provider-section"),
                ) {
                    Box(
                        modifier = Modifier
                            .fillMaxWidth()
                            .padding(ShinSpacing.md.dp),
                    ) {
                        SettingsSegmentedBar(
                            options = listOf(
                                VoiceProviderMode.ON_DEVICE to stringResource(
                                    effectiveVoiceProviderLabelRes(VoiceProviderMode.ON_DEVICE, onDeviceSpeechAvailable),
                                ),
                                VoiceProviderMode.CLOUD_WHISPER to stringResource(effectiveVoiceProviderLabelRes(VoiceProviderMode.CLOUD_WHISPER, onDeviceSpeechAvailable)),
                            ),
                            selected = providerMode,
                            onSelect = onSelectProviderMode,
                            tagFor = { mode -> "voice-provider-${mode.rawValue}" },
                        )
                    }
                }

                if (providerMode == VoiceProviderMode.CLOUD_WHISPER) {
                    ShinGroupedSection(
                        header = stringResource(ShinStrings.SettingsVoiceProviderCloud.resourceId),
                        footer = stringResource(ShinStrings.SettingsVoiceCloudDisclosure.resourceId),
                        modifier = Modifier.testTag("settings-voice-cloud-section"),
                    ) {
                        Column(
                            modifier = Modifier
                                .fillMaxWidth()
                                .padding(ShinSpacing.lg.dp),
                            verticalArrangement = Arrangement.spacedBy(ShinSpacing.md.dp),
                        ) {
                            SettingsTextField(
                                label = stringResource(ShinStrings.SettingsVoiceEndpointLabel.resourceId),
                                value = endpointDraft,
                                onValueChange = {
                                    endpointDraft = it
                                    endpointInvalid = false
                                },
                                placeholder = stringResource(ShinStrings.SettingsVoiceEndpointHint.resourceId),
                                monospace = true,
                                singleLine = false,
                                leadingIcon = ShinIcons.Globe,
                                isError = endpointInvalid,
                                keyboardOptions = KeyboardOptions(
                                    keyboardType = KeyboardType.Uri,
                                    autoCorrectEnabled = false,
                                    imeAction = ImeAction.Next,
                                ),
                                testTag = "voice-endpoint-input",
                            )

                            SettingsTextField(
                                label = stringResource(ShinStrings.SettingsVoiceModelLabel.resourceId),
                                value = modelDraft,
                                onValueChange = { modelDraft = it },
                                monospace = true,
                                leadingIcon = ShinIcons.Sparkle,
                                keyboardOptions = KeyboardOptions(
                                    keyboardType = KeyboardType.Ascii,
                                    autoCorrectEnabled = false,
                                    imeAction = ImeAction.Next,
                                ),
                                testTag = "voice-model-input",
                            )

                            SettingsSwitchRow(
                                title = stringResource(ShinStrings.SettingsVoiceRewriteTitle.resourceId),
                                description = stringResource(ShinStrings.SettingsVoiceRewriteDesc.resourceId),
                                checked = rewriteEnabled,
                                onCheckedChange = { rewriteEnabled = it },
                                testTag = "voice-rewrite-toggle",
                            )
                            if (rewriteEnabled) {
                                SettingsTextField(
                                    label = stringResource(ShinStrings.SettingsVoiceRewriteModel.resourceId),
                                    value = rewriteModel,
                                    onValueChange = { rewriteModel = it },
                                    testTag = "voice-rewrite-model",
                                )
                            }

                            SettingsHairline()

                            Box(modifier = Modifier.fillMaxWidth()) {
                                SettingsTextField(
                                    label = stringResource(ShinStrings.SettingsVoiceApiKeyLabel.resourceId),
                                    value = apiKeyDraft,
                                    onValueChange = { apiKeyDraft = it },
                                    monospace = true,
                                    isPassword = true,
                                    leadingIcon = ShinIcons.Key,
                                    keyboardOptions = KeyboardOptions(
                                        keyboardType = KeyboardType.Password,
                                        autoCorrectEnabled = false,
                                        imeAction = ImeAction.Done,
                                    ),
                                    testTag = "voice-api-key-input",
                                )
                                if (hasApiKey) {
                                    ShinBadge(
                                        text = stringResource(ShinStrings.SettingsVoiceApiKeySaved.resourceId),
                                        tone = ShinBadgeTone.Live,
                                        leadingDot = true,
                                        modifier = Modifier
                                            .align(Alignment.TopEnd)
                                            .testTag("voice-api-key-saved-badge"),
                                    )
                                }
                            }

                            if (hasApiKey) {
                                ShinDestructiveButton(
                                    text = stringResource(ShinStrings.SettingsVoiceApiKeyClear.resourceId),
                                    onClick = onClearApiKey,
                                    leadingIcon = ShinIcons.Trash,
                                    modifier = Modifier
                                        .fillMaxWidth()
                                        .testTag("voice-api-key-clear"),
                                )
                            }

                            ShinPrimaryButton(
                                text = stringResource(ShinStrings.CommonSave.resourceId),
                                leadingIcon = ShinIcons.Check,
                                onClick = {
                                    val ok = onSaveCloudConfig(endpointDraft, modelDraft, cloudConfig.languageHint)
                                    endpointInvalid = !ok
                                    if (ok) onConfigureRewrite(rewriteEnabled, rewriteModel)
                                    if (ok && apiKeyDraft.isNotBlank()) {
                                        if (onSaveApiKey(apiKeyDraft)) {
                                            apiKeyDraft = ""
                                        }
                                    }
                                },
                                modifier = Modifier
                                    .fillMaxWidth()
                                    .testTag("voice-save-button"),
                            )
                        }
                    }
                }
            }
        }
    }
}
