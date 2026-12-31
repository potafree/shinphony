package net.potafree.shinphony.feature.onboarding

import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.WindowInsets
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.navigationBars
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.statusBars
import androidx.compose.foundation.layout.widthIn
import androidx.compose.foundation.layout.windowInsetsPadding
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.RoundedCornerShape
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
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.text.input.ImeAction
import androidx.compose.ui.text.input.KeyboardType
import androidx.compose.ui.unit.dp
import net.potafree.shinphony.core.models.server.SshAuthMethod
import net.potafree.shinphony.core.models.server.SshJumpHost
import net.potafree.shinphony.design.ShinRadius
import net.potafree.shinphony.design.ShinSpacing
import net.potafree.shinphony.design.compose.ShinActionPill
import net.potafree.shinphony.design.compose.ShinDestructiveButton
import net.potafree.shinphony.design.compose.ShinGroupedRow
import net.potafree.shinphony.design.compose.ShinGroupedSection
import net.potafree.shinphony.design.compose.ShinIcon
import net.potafree.shinphony.design.compose.ShinIconButton
import net.potafree.shinphony.design.compose.ShinIcons
import net.potafree.shinphony.design.compose.ShinSecondaryButton
import net.potafree.shinphony.design.compose.ShinSegmentedControl
import net.potafree.shinphony.design.compose.ShinSheetHeader
import net.potafree.shinphony.design.compose.ShinTextField
import net.potafree.shinphony.design.compose.ShinReadableWidth
import net.potafree.shinphony.design.compose.ShinTheme
import net.potafree.shinphony.l10n.ShinStrings

@Composable
fun ServerFormScreen(
    state: ServerFormState,
    onStateChange: ((ServerFormState) -> ServerFormState) -> Unit,
    onSave: () -> Unit,
    onDelete: (() -> Unit)? = null,
    onCancel: () -> Unit,
    modifier: Modifier = Modifier,
    onSelectDeviceKey: (() -> Unit)? = null,
    onCopyDevicePublicKey: ((String) -> Unit)? = null,
) {
    val palette = ShinTheme.palette
    val isDark = ShinTheme.dark
    val validationErrors = remember(state) {
        if (state.showValidationErrors) state.validate().associateBy { it.field } else emptyMap()
    }
    val endpointChange = remember(state) { state.endpointChange() }
    var jumpPickerExpanded by remember { mutableStateOf(false) }
    var passwordVisible by remember { mutableStateOf(false) }

    val authMethods = remember {
        listOf(
            SshAuthMethod.PASSWORD,
            SshAuthMethod.PRIVATE_KEY,
            SshAuthMethod.DEVICE_KEY,
        )
    }
    val authLabels = listOf(
        stringResource(ShinStrings.ServerAuthPassword.resourceId),
        stringResource(ShinStrings.ServerAuthPrivateKey.resourceId),
        stringResource(ShinStrings.ServerAuthDeviceKey.resourceId),
    )
    val selectedAuthIndex = authMethods.indexOf(state.authMethod).coerceAtLeast(0)

    Column(
        modifier = modifier
            .fillMaxSize()
            .background(Color(palette.groupedBackground))
            .windowInsetsPadding(WindowInsets.statusBars)
            .testTag("onboarding-manual-form"),
    ) {
        ShinSheetHeader(
            title = stringResource(
                if (state.isEditing) ShinStrings.ServerEdit.resourceId else ShinStrings.OnboardingTitle.resourceId,
            ),
            dismissLabel = stringResource(ShinStrings.TerminalCancel.resourceId),
            onDismiss = onCancel,
            trailingAction = {
                ShinActionPill(
                    label = stringResource(ShinStrings.CommonSave.resourceId),
                    onClick = onSave,
                    selected = true,
                    modifier = Modifier.testTag("server-form-save-button"),
                )
            },
            showHandle = false,
            showBottomHairline = true,
            modifier = Modifier.testTag("server-form-header"),
        )

        Column(
            modifier = Modifier
                .align(Alignment.CenterHorizontally)
                .widthIn(max = ShinReadableWidth)
                .fillMaxWidth()
                .weight(1f)
                .verticalScroll(rememberScrollState())
                .windowInsetsPadding(WindowInsets.navigationBars)
                .padding(horizontal = ShinSpacing.lg.dp, vertical = ShinSpacing.lg.dp),
            verticalArrangement = Arrangement.spacedBy(ShinSpacing.lg.dp),
        ) {
            ShinGroupedSection(
                header = stringResource(ShinStrings.HomeComputers.resourceId),
                showBorder = !isDark,
                modifier = Modifier.testTag("server-form-computer-section"),
            ) {
                Column(
                    modifier = Modifier
                        .fillMaxWidth()
                        .padding(ShinSpacing.lg.dp),
                    verticalArrangement = Arrangement.spacedBy(ShinSpacing.md.dp),
                ) {
                    ShinTextField(
                        value = state.name,
                        onValueChange = { value -> onStateChange { it.copy(name = value) } },
                        label = stringResource(ShinStrings.ServerName.resourceId),
                        leadingIcon = ShinIcons.Computer,
                        errorText = validationErrors[ServerFormField.NAME]?.let { stringResource(it.messageRes.resourceId) },
                        inputTestTag = "server-form-name",
                    )

                    ShinTextField(
                        value = state.host,
                        onValueChange = { value -> onStateChange { it.copy(host = value) } },
                        label = stringResource(ShinStrings.ServerHost.resourceId),
                        leadingIcon = ShinIcons.Globe,
                        monospace = true,
                        keyboardOptions = KeyboardOptions(
                            keyboardType = KeyboardType.Uri,
                            autoCorrectEnabled = false,
                            imeAction = ImeAction.Next,
                        ),
                        errorText = validationErrors[ServerFormField.HOST]?.let { stringResource(it.messageRes.resourceId) },
                        inputTestTag = "server-form-host",
                    )

                    Row(
                        modifier = Modifier.fillMaxWidth(),
                        horizontalArrangement = Arrangement.spacedBy(ShinSpacing.md.dp),
                    ) {
                        ShinTextField(
                            value = state.portText,
                            onValueChange = { value -> onStateChange { it.copy(portText = value) } },
                            label = stringResource(ShinStrings.ServerPort.resourceId),
                            monospace = true,
                            keyboardOptions = KeyboardOptions(
                                keyboardType = KeyboardType.Number,
                                autoCorrectEnabled = false,
                                imeAction = ImeAction.Next,
                            ),
                            errorText = validationErrors[ServerFormField.PORT]?.let { stringResource(it.messageRes.resourceId) },
                            modifier = Modifier.weight(0.36f),
                            inputTestTag = "server-form-port",
                        )

                        ShinTextField(
                            value = state.username,
                            onValueChange = { value -> onStateChange { it.copy(username = value) } },
                            label = stringResource(ShinStrings.ServerUsername.resourceId),
                            monospace = true,
                            keyboardOptions = KeyboardOptions(
                                keyboardType = KeyboardType.Ascii,
                                autoCorrectEnabled = false,
                                imeAction = ImeAction.Next,
                            ),
                            errorText = validationErrors[ServerFormField.USERNAME]?.let { stringResource(it.messageRes.resourceId) },
                            modifier = Modifier.weight(0.64f),
                            inputTestTag = "server-form-username",
                        )
                    }

                    if (endpointChange.requiresInvalidation) {
                        Row(
                            modifier = Modifier
                                .fillMaxWidth()
                                .clip(RoundedCornerShape(ShinRadius.control.dp))
                                .background(Color(palette.warning).copy(alpha = if (isDark) 0.14f else 0.08f))
                                .border(
                                    0.5.dp,
                                    Color(palette.warning).copy(alpha = 0.30f),
                                    RoundedCornerShape(ShinRadius.control.dp),
                                )
                                .padding(horizontal = ShinSpacing.md.dp, vertical = ShinSpacing.sm.dp)
                                .testTag("server-form-endpoint-notice"),
                            horizontalArrangement = Arrangement.spacedBy(ShinSpacing.sm.dp),
                            verticalAlignment = Alignment.CenterVertically,
                        ) {
                            ShinIcon(
                                imageVector = ShinIcons.Warning,
                                contentDescription = null,
                                tint = Color(palette.warning),
                                size = 16.dp,
                            )
                            Text(
                                text = stringResource(ShinStrings.ServerEndpointChangedNotice.resourceId),
                                color = Color(palette.warning),
                                style = ShinTheme.typography.footnote,
                                modifier = Modifier.weight(1f),
                            )
                        }
                    }
                }
            }

            ShinGroupedSection(
                header = stringResource(ShinStrings.ServerAuthMethod.resourceId),
                showBorder = !isDark,
                modifier = Modifier.testTag("server-form-auth-section"),
            ) {
                Column(
                    modifier = Modifier
                        .fillMaxWidth()
                        .padding(ShinSpacing.lg.dp),
                    verticalArrangement = Arrangement.spacedBy(ShinSpacing.md.dp),
                ) {
                    ShinSegmentedControl(
                        options = authLabels,
                        selectedIndex = selectedAuthIndex,
                        onSelect = { index ->
                            val method = authMethods[index]
                            onStateChange { it.copy(authMethod = method) }
                            if (method == SshAuthMethod.DEVICE_KEY) {
                                onSelectDeviceKey?.invoke()
                            }
                        },
                        modifier = Modifier.testTag("server-form-auth-selector"),
                    )

                    when (state.authMethod) {
                        SshAuthMethod.PASSWORD -> {
                            ShinTextField(
                                value = state.password,
                                onValueChange = { value -> onStateChange { it.copy(password = value) } },
                                label = stringResource(ShinStrings.ServerAuthPassword.resourceId),
                                placeholder = stringResource(ShinStrings.ServerPasswordHint.resourceId),
                                isPassword = !passwordVisible,
                                leadingIcon = ShinIcons.Lock,
                                trailingContent = {
                                    ShinIconButton(
                                        icon = ShinIcons.Eye,
                                        contentDescription = stringResource(ShinStrings.ServerAuthPassword.resourceId),
                                        onClick = { passwordVisible = !passwordVisible },
                                        elevated = false,
                                        tint = Color(if (passwordVisible) palette.text else palette.secondary),
                                        modifier = Modifier.testTag("server-form-password-toggle"),
                                    )
                                },
                                keyboardOptions = KeyboardOptions(
                                    keyboardType = KeyboardType.Password,
                                    autoCorrectEnabled = false,
                                ),
                                inputTestTag = "server-form-password",
                            )
                        }

                        SshAuthMethod.PRIVATE_KEY -> {
                            ShinTextField(
                                value = state.privateKeyPem,
                                onValueChange = { value -> onStateChange { it.copy(privateKeyPem = value) } },
                                label = stringResource(ShinStrings.ServerAuthPrivateKey.resourceId),
                                placeholder = stringResource(ShinStrings.ServerPrivateKeyHint.resourceId),
                                leadingIcon = ShinIcons.Key,
                                monospace = true,
                                singleLine = false,
                                keyboardOptions = KeyboardOptions(
                                    keyboardType = KeyboardType.Ascii,
                                    autoCorrectEnabled = false,
                                ),
                                errorText = validationErrors[ServerFormField.PRIVATE_KEY]?.let {
                                    stringResource(it.messageRes.resourceId)
                                },
                                inputTestTag = "server-form-private-key",
                            )
                            ShinTextField(
                                value = state.passphrase,
                                onValueChange = { value -> onStateChange { it.copy(passphrase = value) } },
                                label = stringResource(ShinStrings.ServerPassphraseHint.resourceId),
                                leadingIcon = ShinIcons.Lock,
                                isPassword = true,
                                keyboardOptions = KeyboardOptions(
                                    keyboardType = KeyboardType.Password,
                                    autoCorrectEnabled = false,
                                ),
                                inputTestTag = "server-form-passphrase",
                            )
                        }

                        SshAuthMethod.DEVICE_KEY -> {
                            val pubKey = state.devicePublicKeyOpenSsh
                            Column(verticalArrangement = Arrangement.spacedBy(ShinSpacing.sm.dp)) {
                                Row(
                                    horizontalArrangement = Arrangement.spacedBy(ShinSpacing.sm.dp),
                                    verticalAlignment = Alignment.CenterVertically,
                                ) {
                                    ShinIcon(
                                        imageVector = ShinIcons.Key,
                                        contentDescription = null,
                                        tint = Color(palette.secondary),
                                        size = 16.dp,
                                    )
                                    Text(
                                        text = state.identityKeyId ?: stringResource(ShinStrings.ServerAuthDeviceKey.resourceId),
                                        color = Color(palette.secondary),
                                        style = ShinTheme.typography.monoMeta,
                                    )
                                }
                                if (!pubKey.isNullOrBlank()) {
                                    Text(
                                        text = pubKey,
                                        color = Color(palette.text),
                                        style = ShinTheme.typography.monoMeta,
                                        modifier = Modifier
                                            .fillMaxWidth()
                                            .clip(RoundedCornerShape(ShinRadius.control.dp))
                                            .background(Color(palette.pillBackground))
                                            .border(
                                                0.5.dp,
                                                Color(palette.hairline),
                                                RoundedCornerShape(ShinRadius.control.dp),
                                            )
                                            .padding(ShinSpacing.md.dp)
                                            .testTag("server-form-device-pubkey"),
                                    )
                                    Text(
                                        text = stringResource(ShinStrings.ServerDeviceKeyHint.resourceId),
                                        color = Color(palette.secondary),
                                        style = ShinTheme.typography.footnote,
                                    )
                                    if (onCopyDevicePublicKey != null) {
                                        ShinSecondaryButton(
                                            text = stringResource(ShinStrings.ServerDeviceKeyCopy.resourceId),
                                            onClick = { onCopyDevicePublicKey(pubKey) },
                                            leadingIcon = ShinIcons.Copy,
                                            modifier = Modifier
                                                .fillMaxWidth()
                                                .testTag("server-form-copy-pubkey"),
                                        )
                                    }
                                }
                            }
                        }
                    }
                }
            }

            ShinGroupedSection(
                header = stringResource(ShinStrings.ServerJumpHost.resourceId),
                showBorder = !isDark,
                modifier = Modifier.testTag("server-form-jump-section"),
            ) {
                JumpHostGroupedPicker(
                    availableJumpHosts = state.availableJumpHosts,
                    selectedId = state.selectedJumpHostId,
                    expanded = jumpPickerExpanded,
                    onToggleExpanded = { jumpPickerExpanded = !jumpPickerExpanded },
                    onSelect = { id ->
                        onStateChange { it.copy(selectedJumpHostId = id) }
                        jumpPickerExpanded = false
                    },
                )
            }

            if (state.isEditing && onDelete != null) {
                ShinDestructiveButton(
                    text = stringResource(ShinStrings.ServerDelete.resourceId),
                    onClick = onDelete,
                    leadingIcon = ShinIcons.Trash,
                    modifier = Modifier
                        .fillMaxWidth()
                        .testTag("server-form-delete-button"),
                )
            }

            Spacer(modifier = Modifier.height(ShinSpacing.lg.dp))
        }
    }
}

@Composable
private fun JumpHostGroupedPicker(
    availableJumpHosts: List<SshJumpHost>,
    selectedId: String?,
    expanded: Boolean,
    onToggleExpanded: () -> Unit,
    onSelect: (String?) -> Unit,
) {
    val palette = ShinTheme.palette
    val noneLabel = stringResource(ShinStrings.ServerJumpHostNone.resourceId)
    val selectedLabel = availableJumpHosts.firstOrNull { it.id == selectedId }
        ?.let { it.name ?: it.host }
        ?: noneLabel

    ShinGroupedRow(
        title = stringResource(ShinStrings.ServerJumpHost.resourceId),
        value = selectedLabel,
        leadingIcon = ShinIcons.Link,
        leadingIconInBadge = true,
        trailingContent = {
            ShinIcon(
                imageVector = ShinIcons.ChevronUpDown,
                contentDescription = null,
                tint = Color(palette.tertiary),
                size = 16.dp,
            )
        },
        showChevron = false,
        showDivider = expanded,
        onClick = onToggleExpanded,
        modifier = Modifier.testTag("server-form-jump-picker"),
    )

    if (expanded) {
        JumpHostOptionRow(
            label = noneLabel,
            selected = selectedId == null,
            showDivider = availableJumpHosts.isNotEmpty(),
            onClick = { onSelect(null) },
        )
        availableJumpHosts.forEachIndexed { idx, jump ->
            JumpHostOptionRow(
                label = jump.name ?: jump.host,
                selected = selectedId == jump.id,
                showDivider = idx < availableJumpHosts.lastIndex,
                onClick = { onSelect(jump.id) },
            )
        }
    }
}

@Composable
private fun JumpHostOptionRow(
    label: String,
    selected: Boolean,
    showDivider: Boolean,
    onClick: () -> Unit,
) {
    val palette = ShinTheme.palette
    ShinGroupedRow(
        title = label,
        showChevron = false,
        showDivider = showDivider,
        trailingContent = if (selected) {
            {
                ShinIcon(
                    imageVector = ShinIcons.Check,
                    contentDescription = stringResource(ShinStrings.TerminalAppearanceSelectedMarker.resourceId),
                    tint = Color(palette.text),
                    size = 18.dp,
                )
            }
        } else {
            null
        },
        onClick = onClick,
    )
}
