package net.potafree.shinphony.feature.settings

import androidx.activity.compose.BackHandler
import androidx.compose.foundation.background
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.BoxWithConstraints
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxHeight
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.layout.widthIn
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.verticalScroll
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.platform.LocalConfiguration
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.dp
import androidx.lifecycle.compose.collectAsStateWithLifecycle
import kotlinx.coroutines.launch
import net.potafree.shinphony.core.models.notification.NotificationPreviewMode
import net.potafree.shinphony.core.models.terminal.TerminalFrameRateMode
import net.potafree.shinphony.core.models.voice.VoiceProviderMode
import net.potafree.shinphony.design.ShinSpacing
import net.potafree.shinphony.design.compose.ShinGroupedSection
import net.potafree.shinphony.design.compose.ShinHairline
import net.potafree.shinphony.design.compose.ShinIcons
import net.potafree.shinphony.design.compose.ShinTheme
import net.potafree.shinphony.l10n.ShinStrings

private enum class SettingsCategorySubpage {
    ROOT,
    TERMINAL,
    NOTIFICATIONS,
    SECURITY,
}

@Composable
fun SettingsScreen(
    controller: SettingsController,
    onBack: () -> Unit = {},
    onCopyPublicKey: (String) -> Unit = {},
    onRegisterPushServer: (String) -> Unit = {},
    onSendTestNotification: () -> Unit = {},
    onRefreshSshKeys: () -> Unit = {},
    onRefreshPushSetup: () -> Unit = {},
    modifier: Modifier = Modifier,
    onCopyText: (String) -> Unit = onCopyPublicKey,
    onGenerateSshKey: (() -> Unit)? = null,
    onPickKeyDocument: () -> Unit = {},
    onImportKey: (label: String, pemText: String, passphrase: String?) -> Unit = { _, _, _ -> },
    onRenameSshKey: (alias: String, newLabel: String) -> Unit = { _, _ -> },
    onDeleteSshKey: (alias: String) -> Unit = {},
    onRefreshKnownHosts: () -> Unit = {},
    onRegisterRelay: ((String) -> Unit)? = null,
    onRegisterRelayWithInvite: ((relayUrl: String, invite: String) -> Unit)? = null,
    onSyncRelayInventory: (() -> Unit)? = null,
    onBuildDiagnostics: (() -> Unit)? = null,
    bookHingeLeftDp: Dp = 0.dp,
    bookHingeWidthDp: Dp = 0.dp,
    onDeviceSpeechAvailable: Boolean = rememberOnDeviceSpeechAvailable(),
) {
    val state by controller.state.collectAsStateWithLifecycle()
    val scope = rememberCoroutineScope()

    SettingsScreen(
        state = state,
        onBack = onBack,
        onOpenLanguagePicker = { controller.openLanguagePicker() },
        onSelectLanguage = { tag -> scope.launch { controller.selectLanguage(tag) } },
        onSelectBiometricPolicy = { policy -> scope.launch { controller.setBiometricPolicy(policy) } },
        onTogglePushPrivateMode = { enabled -> scope.launch { controller.setPushPrivateMode(enabled) } },
        onTogglePreferMosh = { enabled -> scope.launch { controller.setPreferMosh(enabled) } },
        onToggleVoiceDictation = { enabled -> scope.launch { controller.setVoiceDictationEnabled(enabled) } },
        onToggleKeyBarHaptics = { enabled -> scope.launch { controller.setKeyBarHapticsEnabled(enabled) } },
        onSelectFrameRateMode = { mode -> scope.launch { controller.setFrameRateMode(mode) } },
        onOpenLicenses = { controller.openLicenses() },
        onCloseSubSheet = { controller.closeSubSheet() },
        onOpenSshKeys = {
            onRefreshSshKeys()
            controller.openSshKeys()
        },
        onCopyPublicKey = onCopyPublicKey,
        onOpenPushSetup = {
            onRefreshPushSetup()
            controller.openPushSetup()
        },
        onRegisterPushServer = onRegisterPushServer,
        onSendTestNotification = onSendTestNotification,
        onOpenNotificationPreview = { controller.openNotificationPreview() },
        onSelectNotificationPreviewMode = { mode -> scope.launch { controller.selectNotificationPreviewMode(mode) } },
        onOpenKnownHosts = {
            onRefreshKnownHosts()
            scope.launch { controller.refreshKnownHosts() }
            controller.openKnownHosts()
        },
        onCopyFingerprint = onCopyText,
        onRemoveKnownHost = { canonicalKey -> scope.launch { controller.removeKnownHost(canonicalKey) } },
        onOpenKeyDetail = { alias -> controller.openKeyDetail(alias) },
        onOpenKeyImport = { controller.openKeyImport() },
        onGenerateSshKey = onGenerateSshKey,
        onPickKeyDocument = onPickKeyDocument,
        onImportKey = { label, pem, passphrase ->
            onImportKey(label, pem, passphrase)
        },
        onRenameSshKey = onRenameSshKey,
        onDeleteSshKey = { alias ->
            onDeleteSshKey(alias)
            controller.closeSubSheet()
        },
        onOpenVoiceSettings = {
            scope.launch { controller.refreshVoiceCloudApiKeyStatus() }
            controller.openVoiceSettings()
        },
        onSelectVoiceProviderMode = { mode -> scope.launch { controller.setVoiceProviderMode(mode) } },
        onSaveVoiceCloudConfig = { endpoint, model, hint ->
            val valid = net.potafree.shinphony.core.models.voice.VoiceCloudConfig(endpoint, model, hint)
                .normalized()
                .isValidEndpoint()
            if (valid) {
                scope.launch { controller.saveVoiceCloudConfig(endpoint, model, hint) }
            }
            valid
        },
        onConfigureVoiceRewrite = { enabled, model -> scope.launch { controller.configureVoiceRewrite(enabled, model) } },
        onSaveVoiceCloudApiKey = { key ->
            val ok = key.trim().isNotEmpty()
            if (ok) scope.launch { controller.saveVoiceCloudApiKey(key) }
            ok
        },
        onClearVoiceCloudApiKey = { scope.launch { controller.clearVoiceCloudApiKey() } },
        onOpenDiagnostics = {
            onBuildDiagnostics?.invoke()
            controller.openDiagnostics()
        },
        onCopyDiagnosticsReport = onCopyText,
        onRegisterRelay = onRegisterRelay,
        onRegisterRelayWithInvite = onRegisterRelayWithInvite,
        onSyncRelayInventory = onSyncRelayInventory,
        modifier = modifier,
        bookHingeLeftDp = bookHingeLeftDp,
        bookHingeWidthDp = bookHingeWidthDp,
        onDeviceSpeechAvailable = onDeviceSpeechAvailable,
    )
}

/**
 * Monochrome DESIGN.md Settings screen matching iOS `SettingsRootViewController` 1:1 + adaptive 2-pane:
 * - Compact (`< 600dp`) & Medium (`600..839dp` flat): single-column centered `SettingsReadableMaxWidth = 640dp`
 *   with 4 inset-grouped categories (General / Notifications / Security / Support) + version footer
 * - Expanded (`>= 840dp` unless AX fontScale >= 1.5f & width < 1000dp) & Foldable Book (`bookHingeWidthDp > 0`):
 *   2-pane Master-Detail with left `palette.sidebar` (320dp or `bookHingeLeftDp`), hairline or hinge dead zone,
 *   persistent selected-row highlight (`palette.raised` + semibold), and live right detail pane (`max 640dp`).
 * - All sub-views render inline in-window with zero Dialog/AlertDialog/Popup/ModalBottomSheet.
 */
@Composable
fun SettingsScreen(
    state: SettingsUiState,
    onBack: () -> Unit,
    onOpenLanguagePicker: () -> Unit,
    onSelectLanguage: (String?) -> Unit,
    onSelectBiometricPolicy: (BiometricUnlockPolicy) -> Unit,
    onTogglePushPrivateMode: (Boolean) -> Unit,
    onTogglePreferMosh: (Boolean) -> Unit,
    onToggleVoiceDictation: (Boolean) -> Unit,
    onToggleKeyBarHaptics: (Boolean) -> Unit,
    onSelectFrameRateMode: (TerminalFrameRateMode) -> Unit,
    onOpenLicenses: () -> Unit,
    onCloseSubSheet: () -> Unit,
    onOpenSshKeys: () -> Unit = {},
    onCopyPublicKey: (String) -> Unit = {},
    onOpenPushSetup: () -> Unit = {},
    onRegisterPushServer: (String) -> Unit = {},
    onSendTestNotification: () -> Unit = {},
    modifier: Modifier = Modifier,
    onOpenNotificationPreview: () -> Unit = {},
    onSelectNotificationPreviewMode: (NotificationPreviewMode) -> Unit = {},
    onOpenKnownHosts: () -> Unit = {},
    onCopyFingerprint: (String) -> Unit = onCopyPublicKey,
    onRemoveKnownHost: (String) -> Unit = {},
    onOpenKeyDetail: (String) -> Unit = {},
    onOpenKeyImport: () -> Unit = {},
    onGenerateSshKey: (() -> Unit)? = null,
    onPickKeyDocument: () -> Unit = {},
    onImportKey: (label: String, pemText: String, passphrase: String?) -> Unit = { _, _, _ -> },
    onRenameSshKey: (alias: String, newLabel: String) -> Unit = { _, _ -> },
    onDeleteSshKey: (alias: String) -> Unit = {},
    onOpenVoiceSettings: () -> Unit = {},
    onSelectVoiceProviderMode: (VoiceProviderMode) -> Unit = {},
    onSaveVoiceCloudConfig: (endpointUrl: String, model: String, languageHint: String) -> Boolean = { _, _, _ -> false },
    onConfigureVoiceRewrite: (Boolean, String) -> Unit = { _, _ -> },
    onSaveVoiceCloudApiKey: (String) -> Boolean = { false },
    onClearVoiceCloudApiKey: () -> Unit = {},
    onOpenDiagnostics: () -> Unit = {},
    onCopyDiagnosticsReport: (String) -> Unit = onCopyPublicKey,
    onRegisterRelay: ((String) -> Unit)? = null,
    onRegisterRelayWithInvite: ((relayUrl: String, invite: String) -> Unit)? = null,
    onSyncRelayInventory: (() -> Unit)? = null,
    bookHingeLeftDp: Dp = 0.dp,
    bookHingeWidthDp: Dp = 0.dp,
    onDeviceSpeechAvailable: Boolean = rememberOnDeviceSpeechAvailable(),
) {
    var activeSubpage by rememberSaveable { mutableStateOf(SettingsCategorySubpage.ROOT) }
    var selectedTwoPaneCategory by rememberSaveable { mutableStateOf(SettingsTwoPaneNavigation.DEFAULT_CATEGORY) }
    val fontScale = LocalConfiguration.current.fontScale

    BoxWithConstraints(modifier = modifier.fillMaxSize()) {
        val layoutSpec = SettingsTwoPaneLayout.resolve(
            maxWidthDp = maxWidth.value,
            fontScale = fontScale,
            bookHingeLeftDp = bookHingeLeftDp.value,
            bookHingeWidthDp = bookHingeWidthDp.value,
        )

        if (layoutSpec.isTwoPane) {
            SettingsTwoPaneContent(
                layoutSpec = layoutSpec,
                state = state,
                onDeviceSpeechAvailable = onDeviceSpeechAvailable,
                selectedCategory = selectedTwoPaneCategory,
                onSelectCategory = { category ->
                    selectedTwoPaneCategory = category
                    when (category) {
                        SettingsTwoPaneCategory.LANGUAGE -> onOpenLanguagePicker()
                        SettingsTwoPaneCategory.VOICE -> onOpenVoiceSettings()
                        SettingsTwoPaneCategory.SSH_KEYS -> onOpenSshKeys()
                        SettingsTwoPaneCategory.DIAGNOSTICS -> onOpenDiagnostics()
                        SettingsTwoPaneCategory.LICENSES -> onOpenLicenses()
                        SettingsTwoPaneCategory.TERMINAL,
                        SettingsTwoPaneCategory.NOTIFICATIONS,
                        SettingsTwoPaneCategory.SECURITY,
                        -> {
                            if (state.activeSubSheet == SettingsSubSheet.KEY_DETAIL ||
                                state.activeSubSheet == SettingsSubSheet.KEY_IMPORT
                            ) {
                                onCloseSubSheet()
                                onCloseSubSheet()
                            } else if (state.activeSubSheet != SettingsSubSheet.NONE) {
                                onCloseSubSheet()
                            }
                        }
                    }
                },
                onBack = onBack,
                onSelectLanguage = onSelectLanguage,
                onSelectBiometricPolicy = onSelectBiometricPolicy,
                onTogglePushPrivateMode = onTogglePushPrivateMode,
                onTogglePreferMosh = onTogglePreferMosh,
                onToggleVoiceDictation = onToggleVoiceDictation,
                onToggleKeyBarHaptics = onToggleKeyBarHaptics,
                onSelectFrameRateMode = onSelectFrameRateMode,
                onCloseSubSheet = onCloseSubSheet,
                onCopyPublicKey = onCopyPublicKey,
                onOpenPushSetup = onOpenPushSetup,
                onRegisterPushServer = onRegisterPushServer,
                onSendTestNotification = onSendTestNotification,
                onOpenNotificationPreview = onOpenNotificationPreview,
                onSelectNotificationPreviewMode = onSelectNotificationPreviewMode,
                onOpenKnownHosts = onOpenKnownHosts,
                onCopyFingerprint = onCopyFingerprint,
                onRemoveKnownHost = onRemoveKnownHost,
                onOpenKeyDetail = onOpenKeyDetail,
                onOpenKeyImport = onOpenKeyImport,
                onGenerateSshKey = onGenerateSshKey,
                onPickKeyDocument = onPickKeyDocument,
                onImportKey = onImportKey,
                onRenameSshKey = onRenameSshKey,
                onDeleteSshKey = onDeleteSshKey,
                onSelectVoiceProviderMode = onSelectVoiceProviderMode,
                onSaveVoiceCloudConfig = onSaveVoiceCloudConfig,
                onConfigureVoiceRewrite = onConfigureVoiceRewrite,
                onSaveVoiceCloudApiKey = onSaveVoiceCloudApiKey,
                onClearVoiceCloudApiKey = onClearVoiceCloudApiKey,
                onCopyDiagnosticsReport = onCopyDiagnosticsReport,
                onRegisterRelay = onRegisterRelay,
                onRegisterRelayWithInvite = onRegisterRelayWithInvite,
                onSyncRelayInventory = onSyncRelayInventory,
                modifier = Modifier.fillMaxSize(),
            )
            return@BoxWithConstraints
        }

        BackHandler(
            enabled = state.activeSubSheet == SettingsSubSheet.NONE &&
                activeSubpage != SettingsCategorySubpage.ROOT,
        ) {
            activeSubpage = SettingsCategorySubpage.ROOT
        }

        when (state.activeSubSheet) {
            SettingsSubSheet.LANGUAGE_PICKER -> {
                LanguagePickerSheet(
                    selectedTag = state.settings.languageTag,
                    onSelectLanguage = onSelectLanguage,
                    onBack = onCloseSubSheet,
                    modifier = Modifier.fillMaxSize(),
                )
                return@BoxWithConstraints
            }
            SettingsSubSheet.LICENSES -> {
                LicensesSheet(
                    onBack = onCloseSubSheet,
                    modifier = Modifier.fillMaxSize(),
                )
                return@BoxWithConstraints
            }
            SettingsSubSheet.SSH_KEYS -> {
                SshKeysSheet(
                    keys = state.deviceSshKeys,
                    onCopyPublicKey = onCopyPublicKey,
                    onBack = onCloseSubSheet,
                    onImportKey = onOpenKeyImport,
                    onGenerateKey = onGenerateSshKey,
                    onOpenKeyDetail = onOpenKeyDetail,
                    modifier = Modifier.fillMaxSize(),
                )
                return@BoxWithConstraints
            }
            SettingsSubSheet.KEY_DETAIL -> {
                val selected = state.deviceSshKeys.firstOrNull {
                    it.keyId == state.selectedKeyAlias || it.alias == state.selectedKeyAlias
                }
                if (selected != null) {
                    DeviceKeyDetailSheet(
                        keyItem = selected,
                        onCopyPublicKey = onCopyPublicKey,
                        onRename = onRenameSshKey,
                        onDelete = onDeleteSshKey,
                        onBack = onCloseSubSheet,
                        modifier = Modifier.fillMaxSize(),
                    )
                    return@BoxWithConstraints
                }
            }
            SettingsSubSheet.KEY_IMPORT -> {
                KeyImportSheet(
                    onPickDocument = onPickKeyDocument,
                    onImport = onImportKey,
                    onBack = onCloseSubSheet,
                    initialLabel = state.keyImportDraftLabel,
                    initialPemText = state.keyImportDraftPem,
                    externalError = state.keyImportError,
                    modifier = Modifier.fillMaxSize(),
                )
                return@BoxWithConstraints
            }
            SettingsSubSheet.PUSH_SETUP -> {
                PushSetupSheet(
                    state = state.pushSetup,
                    onRegisterServer = onRegisterPushServer,
                    onSendTestNotification = onSendTestNotification,
                    onBack = onCloseSubSheet,
                    onRegisterRelay = onRegisterRelay,
                    onRegisterRelayWithInvite = onRegisterRelayWithInvite,
                    onSyncRelayInventory = onSyncRelayInventory,
                    modifier = Modifier.fillMaxSize(),
                )
                return@BoxWithConstraints
            }
            SettingsSubSheet.NOTIFICATION_PREVIEW -> {
                NotificationPreviewPickerSheet(
                    selectedMode = state.settings.notificationPreviewMode,
                    onSelectMode = onSelectNotificationPreviewMode,
                    onBack = onCloseSubSheet,
                    modifier = Modifier.fillMaxSize(),
                )
                return@BoxWithConstraints
            }
            SettingsSubSheet.KNOWN_HOSTS -> {
                KnownHostsSheet(
                    entries = state.knownHosts,
                    onCopyFingerprint = onCopyFingerprint,
                    onRemoveHost = onRemoveKnownHost,
                    onBack = onCloseSubSheet,
                    modifier = Modifier.fillMaxSize(),
                )
                return@BoxWithConstraints
            }
            SettingsSubSheet.VOICE_SETTINGS -> {
                VoiceSettingsSheet(
                    providerMode = state.settings.voiceProviderMode,
                    onDeviceSpeechAvailable = onDeviceSpeechAvailable,
                    cloudConfig = state.settings.voiceCloudConfig,
                    hasApiKey = state.hasVoiceCloudApiKey,
                    onSelectProviderMode = onSelectVoiceProviderMode,
                    onSaveCloudConfig = onSaveVoiceCloudConfig,
                    onConfigureRewrite = onConfigureVoiceRewrite,
                    onSaveApiKey = onSaveVoiceCloudApiKey,
                    onClearApiKey = onClearVoiceCloudApiKey,
                    onBack = onCloseSubSheet,
                    modifier = Modifier.fillMaxSize(),
                )
                return@BoxWithConstraints
            }
            SettingsSubSheet.DIAGNOSTICS -> {
                SupportDiagnosticsSheet(
                    reportText = state.diagnosticsReport,
                    onCopyReport = onCopyDiagnosticsReport,
                    onBack = onCloseSubSheet,
                    modifier = Modifier.fillMaxSize(),
                )
                return@BoxWithConstraints
            }
            SettingsSubSheet.NONE -> Unit
        }

        when (activeSubpage) {
            SettingsCategorySubpage.NOTIFICATIONS -> {
                SettingsNotificationsSubpage(
                    state = state,
                    onTogglePushPrivateMode = onTogglePushPrivateMode,
                    onOpenNotificationPreview = onOpenNotificationPreview,
                    onOpenPushSetup = onOpenPushSetup,
                    onBack = { activeSubpage = SettingsCategorySubpage.ROOT },
                    modifier = Modifier.fillMaxSize(),
                )
                return@BoxWithConstraints
            }
            SettingsCategorySubpage.SECURITY -> {
                SettingsSecuritySubpage(
                    state = state,
                    onSelectBiometricPolicy = onSelectBiometricPolicy,
                    onOpenKnownHosts = onOpenKnownHosts,
                    onBack = { activeSubpage = SettingsCategorySubpage.ROOT },
                    modifier = Modifier.fillMaxSize(),
                )
                return@BoxWithConstraints
            }
            SettingsCategorySubpage.TERMINAL -> {
                SettingsTerminalSubpage(
                    state = state,
                    onSelectFrameRateMode = onSelectFrameRateMode,
                    onToggleKeyBarHaptics = onToggleKeyBarHaptics,
                    onToggleVoiceDictation = onToggleVoiceDictation,
                    onTogglePreferMosh = onTogglePreferMosh,
                    onBack = { activeSubpage = SettingsCategorySubpage.ROOT },
                    modifier = Modifier.fillMaxSize(),
                )
                return@BoxWithConstraints
            }
            SettingsCategorySubpage.ROOT -> Unit
        }

        val palette = ShinTheme.palette
        val scrollState = rememberScrollState()

        Column(
            modifier = Modifier
                .fillMaxSize()
                .background(Color(palette.groupedBackground))
                .testTag("settings-screen"),
        ) {
            SettingsTopHeader(
                title = "",
                onBack = onBack,
                backTestTag = "settings-back",
                showBottomHairline = false,
            )
            Box(
                modifier = Modifier
                    .fillMaxSize()
                    .verticalScroll(scrollState),
                contentAlignment = Alignment.TopCenter,
            ) {
                SettingsRootCategoriesColumn(
                    state = state,
                    onDeviceSpeechAvailable = onDeviceSpeechAvailable,
                    sidebarStyle = false,
                    selectedCategory = null,
                    onOpenLanguage = onOpenLanguagePicker,
                    onOpenTerminal = { activeSubpage = SettingsCategorySubpage.TERMINAL },
                    onOpenVoice = onOpenVoiceSettings,
                    onOpenNotifications = { activeSubpage = SettingsCategorySubpage.NOTIFICATIONS },
                    onOpenSecurity = { activeSubpage = SettingsCategorySubpage.SECURITY },
                    onOpenSshKeys = onOpenSshKeys,
                    onOpenDiagnostics = onOpenDiagnostics,
                    onOpenLicenses = onOpenLicenses,
                    modifier = Modifier
                        .widthIn(max = SettingsReadableMaxWidth)
                        .fillMaxWidth()
                        .padding(horizontal = ShinSpacing.lg.dp)
                        .padding(bottom = ShinSpacing.xl.dp),
                )
            }
        }
    }
}

@Composable
private fun SettingsTwoPaneContent(
    layoutSpec: SettingsLayoutSpec,
    state: SettingsUiState,
    onDeviceSpeechAvailable: Boolean,
    selectedCategory: SettingsTwoPaneCategory,
    onSelectCategory: (SettingsTwoPaneCategory) -> Unit,
    onBack: () -> Unit,
    onSelectLanguage: (String?) -> Unit,
    onSelectBiometricPolicy: (BiometricUnlockPolicy) -> Unit,
    onTogglePushPrivateMode: (Boolean) -> Unit,
    onTogglePreferMosh: (Boolean) -> Unit,
    onToggleVoiceDictation: (Boolean) -> Unit,
    onToggleKeyBarHaptics: (Boolean) -> Unit,
    onSelectFrameRateMode: (TerminalFrameRateMode) -> Unit,
    onCloseSubSheet: () -> Unit,
    onCopyPublicKey: (String) -> Unit,
    onOpenPushSetup: () -> Unit,
    onRegisterPushServer: (String) -> Unit,
    onSendTestNotification: () -> Unit,
    onOpenNotificationPreview: () -> Unit,
    onSelectNotificationPreviewMode: (NotificationPreviewMode) -> Unit,
    onOpenKnownHosts: () -> Unit,
    onCopyFingerprint: (String) -> Unit,
    onRemoveKnownHost: (String) -> Unit,
    onOpenKeyDetail: (String) -> Unit,
    onOpenKeyImport: () -> Unit,
    onGenerateSshKey: (() -> Unit)?,
    onPickKeyDocument: () -> Unit,
    onImportKey: (label: String, pemText: String, passphrase: String?) -> Unit,
    onRenameSshKey: (alias: String, newLabel: String) -> Unit,
    onDeleteSshKey: (alias: String) -> Unit,
    onSelectVoiceProviderMode: (VoiceProviderMode) -> Unit,
    onSaveVoiceCloudConfig: (endpointUrl: String, model: String, languageHint: String) -> Boolean,
    onConfigureVoiceRewrite: (Boolean, String) -> Unit,
    onSaveVoiceCloudApiKey: (String) -> Boolean,
    onClearVoiceCloudApiKey: () -> Unit,
    onCopyDiagnosticsReport: (String) -> Unit,
    onRegisterRelay: ((String) -> Unit)?,
    onRegisterRelayWithInvite: ((relayUrl: String, invite: String) -> Unit)?,
    onSyncRelayInventory: (() -> Unit)?,
    modifier: Modifier = Modifier,
) {
    val palette = ShinTheme.palette
    val sidebarScrollState = rememberScrollState()
    val activeCategory = SettingsTwoPaneNavigation.categoryForSubSheet(state.activeSubSheet)
        ?: selectedCategory
    val isNestedDetail = SettingsTwoPaneNavigation.isNestedDetail(state.activeSubSheet)

    BackHandler(enabled = isNestedDetail) {
        onCloseSubSheet()
    }

    Row(
        modifier = modifier
            .fillMaxSize()
            .background(Color(palette.groupedBackground))
            .testTag("settings-2pane-layout"),
    ) {
        // Left pane: full 4-group Settings Root with persistent selected-row highlight.
        Column(
            modifier = Modifier
                .width(layoutSpec.leftPaneWidthDp.dp)
                .fillMaxHeight()
                .background(Color(palette.sidebar))
                .testTag("settings-sidebar-pane"),
        ) {
            SettingsTopHeader(
                title = "",
                onBack = onBack,
                backTestTag = "settings-back",
                containerColor = Color(palette.sidebar),
                showBottomHairline = false,
            )
            Column(
                modifier = Modifier
                    .fillMaxSize()
                    .verticalScroll(sidebarScrollState)
                    .padding(horizontal = ShinSpacing.md.dp)
                    .padding(bottom = ShinSpacing.xl.dp)
                    .testTag("settings-screen"),
            ) {
                SettingsRootCategoriesColumn(
                    state = state,
                    onDeviceSpeechAvailable = onDeviceSpeechAvailable,
                    sidebarStyle = true,
                    selectedCategory = activeCategory,
                    onOpenLanguage = { onSelectCategory(SettingsTwoPaneCategory.LANGUAGE) },
                    onOpenTerminal = { onSelectCategory(SettingsTwoPaneCategory.TERMINAL) },
                    onOpenVoice = { onSelectCategory(SettingsTwoPaneCategory.VOICE) },
                    onOpenNotifications = { onSelectCategory(SettingsTwoPaneCategory.NOTIFICATIONS) },
                    onOpenSecurity = { onSelectCategory(SettingsTwoPaneCategory.SECURITY) },
                    onOpenSshKeys = { onSelectCategory(SettingsTwoPaneCategory.SSH_KEYS) },
                    onOpenDiagnostics = { onSelectCategory(SettingsTwoPaneCategory.DIAGNOSTICS) },
                    onOpenLicenses = { onSelectCategory(SettingsTwoPaneCategory.LICENSES) },
                    modifier = Modifier.fillMaxWidth(),
                )
            }
        }

        // Book hinge clearance band or crisp 0.5dp vertical divider.
        if (layoutSpec.mode == SettingsLayoutMode.TWO_PANE_BOOK) {
            Box(
                modifier = Modifier
                    .width(layoutSpec.hingeWidthDp.dp)
                    .fillMaxHeight()
                    .background(Color(palette.sidebar))
                    .testTag("settings-book-hinge-gap"),
            ) {
                Box(
                    modifier = Modifier
                        .align(Alignment.CenterStart)
                        .width(0.5.dp)
                        .fillMaxHeight()
                        .background(Color(palette.hairline)),
                )
                Box(
                    modifier = Modifier
                        .align(Alignment.CenterEnd)
                        .width(0.5.dp)
                        .fillMaxHeight()
                        .background(Color(palette.hairline)),
                )
            }
        } else {
            Box(
                modifier = Modifier
                    .width(0.5.dp)
                    .fillMaxHeight()
                    .background(Color(palette.hairline))
                    .testTag("settings-pane-divider"),
            )
        }

        // Right pane: live active subpage or nested detail (inner content centered inside 640dp).
        Box(
            modifier = Modifier
                .weight(1f)
                .fillMaxHeight()
                .background(Color(palette.groupedBackground))
                .testTag("settings-detail-pane"),
        ) {
            if (isNestedDetail) {
                when (state.activeSubSheet) {
                    SettingsSubSheet.PUSH_SETUP -> {
                        PushSetupSheet(
                            state = state.pushSetup,
                            onRegisterServer = onRegisterPushServer,
                            onSendTestNotification = onSendTestNotification,
                            onBack = onCloseSubSheet,
                            onRegisterRelay = onRegisterRelay,
                            onRegisterRelayWithInvite = onRegisterRelayWithInvite,
                            onSyncRelayInventory = onSyncRelayInventory,
                            modifier = Modifier.fillMaxSize(),
                        )
                    }
                    SettingsSubSheet.NOTIFICATION_PREVIEW -> {
                        NotificationPreviewPickerSheet(
                            selectedMode = state.settings.notificationPreviewMode,
                            onSelectMode = onSelectNotificationPreviewMode,
                            onBack = onCloseSubSheet,
                            modifier = Modifier.fillMaxSize(),
                        )
                    }
                    SettingsSubSheet.KNOWN_HOSTS -> {
                        KnownHostsSheet(
                            entries = state.knownHosts,
                            onCopyFingerprint = onCopyFingerprint,
                            onRemoveHost = onRemoveKnownHost,
                            onBack = onCloseSubSheet,
                            modifier = Modifier.fillMaxSize(),
                        )
                    }
                    SettingsSubSheet.KEY_DETAIL -> {
                        val selected = state.deviceSshKeys.firstOrNull {
                            it.keyId == state.selectedKeyAlias || it.alias == state.selectedKeyAlias
                        }
                        if (selected != null) {
                            DeviceKeyDetailSheet(
                                keyItem = selected,
                                onCopyPublicKey = onCopyPublicKey,
                                onRename = onRenameSshKey,
                                onDelete = onDeleteSshKey,
                                onBack = onCloseSubSheet,
                                modifier = Modifier.fillMaxSize(),
                            )
                        } else {
                            SshKeysSheet(
                                keys = state.deviceSshKeys,
                                onCopyPublicKey = onCopyPublicKey,
                                onBack = onCloseSubSheet,
                                onImportKey = onOpenKeyImport,
                                onGenerateKey = onGenerateSshKey,
                                onOpenKeyDetail = onOpenKeyDetail,
                                showBackButton = false,
                                modifier = Modifier.fillMaxSize(),
                            )
                        }
                    }
                    SettingsSubSheet.KEY_IMPORT -> {
                        KeyImportSheet(
                            onPickDocument = onPickKeyDocument,
                            onImport = onImportKey,
                            onBack = onCloseSubSheet,
                            initialLabel = state.keyImportDraftLabel,
                            initialPemText = state.keyImportDraftPem,
                            externalError = state.keyImportError,
                            modifier = Modifier.fillMaxSize(),
                        )
                    }
                    else -> Unit
                }
            } else {
                when (activeCategory) {
                    SettingsTwoPaneCategory.LANGUAGE -> {
                        LanguagePickerSheet(
                            selectedTag = state.settings.languageTag,
                            onSelectLanguage = onSelectLanguage,
                            onBack = onCloseSubSheet,
                            showBackButton = false,
                            modifier = Modifier.fillMaxSize(),
                        )
                    }
                    SettingsTwoPaneCategory.TERMINAL -> {
                        SettingsTerminalSubpage(
                            state = state,
                            onSelectFrameRateMode = onSelectFrameRateMode,
                            onToggleKeyBarHaptics = onToggleKeyBarHaptics,
                            onToggleVoiceDictation = onToggleVoiceDictation,
                            onTogglePreferMosh = onTogglePreferMosh,
                            onBack = onCloseSubSheet,
                            showBackButton = false,
                            modifier = Modifier.fillMaxSize(),
                        )
                    }
                    SettingsTwoPaneCategory.VOICE -> {
                        VoiceSettingsSheet(
                            providerMode = state.settings.voiceProviderMode,
                            onDeviceSpeechAvailable = onDeviceSpeechAvailable,
                            cloudConfig = state.settings.voiceCloudConfig,
                            hasApiKey = state.hasVoiceCloudApiKey,
                            onSelectProviderMode = onSelectVoiceProviderMode,
                            onSaveCloudConfig = onSaveVoiceCloudConfig,
                    onConfigureRewrite = onConfigureVoiceRewrite,
                            onSaveApiKey = onSaveVoiceCloudApiKey,
                            onClearApiKey = onClearVoiceCloudApiKey,
                            onBack = onCloseSubSheet,
                            showBackButton = false,
                            modifier = Modifier.fillMaxSize(),
                        )
                    }
                    SettingsTwoPaneCategory.NOTIFICATIONS -> {
                        SettingsNotificationsSubpage(
                            state = state,
                            onTogglePushPrivateMode = onTogglePushPrivateMode,
                            onOpenNotificationPreview = onOpenNotificationPreview,
                            onOpenPushSetup = onOpenPushSetup,
                            onBack = onCloseSubSheet,
                            showBackButton = false,
                            modifier = Modifier.fillMaxSize(),
                        )
                    }
                    SettingsTwoPaneCategory.SECURITY -> {
                        SettingsSecuritySubpage(
                            state = state,
                            onSelectBiometricPolicy = onSelectBiometricPolicy,
                            onOpenKnownHosts = onOpenKnownHosts,
                            onBack = onCloseSubSheet,
                            showBackButton = false,
                            modifier = Modifier.fillMaxSize(),
                        )
                    }
                    SettingsTwoPaneCategory.SSH_KEYS -> {
                        SshKeysSheet(
                            keys = state.deviceSshKeys,
                            onCopyPublicKey = onCopyPublicKey,
                            onBack = onCloseSubSheet,
                            onImportKey = onOpenKeyImport,
                            onGenerateKey = onGenerateSshKey,
                            onOpenKeyDetail = onOpenKeyDetail,
                            showBackButton = false,
                            modifier = Modifier.fillMaxSize(),
                        )
                    }
                    SettingsTwoPaneCategory.DIAGNOSTICS -> {
                        SupportDiagnosticsSheet(
                            reportText = state.diagnosticsReport,
                            onCopyReport = onCopyDiagnosticsReport,
                            onBack = onCloseSubSheet,
                            showBackButton = false,
                            modifier = Modifier.fillMaxSize(),
                        )
                    }
                    SettingsTwoPaneCategory.LICENSES -> {
                        LicensesSheet(
                            onBack = onCloseSubSheet,
                            showBackButton = false,
                            modifier = Modifier.fillMaxSize(),
                        )
                    }
                }
            }
        }
    }
}

@Composable
private fun SettingsRootCategoriesColumn(
    state: SettingsUiState,
    onDeviceSpeechAvailable: Boolean,
    sidebarStyle: Boolean,
    selectedCategory: SettingsTwoPaneCategory?,
    onOpenLanguage: () -> Unit,
    onOpenTerminal: () -> Unit,
    onOpenVoice: () -> Unit,
    onOpenNotifications: () -> Unit,
    onOpenSecurity: () -> Unit,
    onOpenSshKeys: () -> Unit,
    onOpenDiagnostics: () -> Unit,
    onOpenLicenses: () -> Unit,
    modifier: Modifier = Modifier,
) {
    val palette = ShinTheme.palette
    val settings = state.settings
    val currentLanguageName = stringResource(LanguageCatalog.displayResIdFor(settings.languageTag))
    val currentPreviewLabel = stringResource(notificationPreviewLabelResId(settings.notificationPreviewMode))
    val currentBiometricLabel = stringResource(biometricPolicyLabelResId(settings.biometricPolicy))
    val currentFrameRateLabel = stringResource(frameRateLabelResId(settings.terminalFrameRateMode))
    val currentVoiceProviderLabel = stringResource(
        effectiveVoiceProviderLabelRes(settings.voiceProviderMode, onDeviceSpeechAvailable),
    )

    Column(
        modifier = modifier,
        verticalArrangement = Arrangement.spacedBy(if (sidebarStyle) 14.dp else 20.dp),
    ) {
        // Large Title matching iOS SettingsRootViewController
        Text(
            text = stringResource(ShinStrings.SettingsTitle.resourceId),
            color = Color(palette.text),
            style = ShinTheme.typography.largeTitle,
            modifier = Modifier
                .padding(bottom = 2.dp)
                .testTag("settings-large-title"),
        )

        // Category 1: General (Language, Terminal & KeyBar, Voice input)
        ShinGroupedSection(
            modifier = Modifier.testTag("settings-section-general"),
        ) {
            SettingsNavRow(
                title = stringResource(ShinStrings.SettingsLanguageLabel.resourceId),
                value = currentLanguageName,
                leadingIcon = ShinIcons.Globe,
                showDivider = true,
                onClick = onOpenLanguage,
                testTag = "settings-row-language",
                selected = selectedCategory == SettingsTwoPaneCategory.LANGUAGE,
                sidebarStyle = sidebarStyle,
            )
            SettingsNavRow(
                title = stringResource(ShinStrings.SettingsSectionTerminalKeyBar.resourceId),
                value = currentFrameRateLabel,
                leadingIcon = ShinIcons.Terminal,
                showDivider = true,
                onClick = onOpenTerminal,
                testTag = "settings-row-terminal",
                selected = selectedCategory == SettingsTwoPaneCategory.TERMINAL,
                sidebarStyle = sidebarStyle,
            )
            SettingsNavRow(
                title = stringResource(ShinStrings.SettingsVoiceTitle.resourceId),
                value = currentVoiceProviderLabel,
                leadingIcon = ShinIcons.Mic,
                onClick = onOpenVoice,
                testTag = "settings-row-voice-settings",
                selected = selectedCategory == SettingsTwoPaneCategory.VOICE,
                sidebarStyle = sidebarStyle,
            )
        }

        // Category 2: Notifications (single disclosure row -> Notifications subpage)
        ShinGroupedSection(
            modifier = Modifier.testTag("settings-section-notifications"),
        ) {
            SettingsNavRow(
                title = stringResource(ShinStrings.NotifySectionTitle.resourceId),
                value = currentPreviewLabel,
                leadingIcon = ShinIcons.Bell,
                onClick = onOpenNotifications,
                testTag = "settings-row-notifications",
                selected = selectedCategory == SettingsTwoPaneCategory.NOTIFICATIONS,
                sidebarStyle = sidebarStyle,
            )
        }

        // Category 3: Security (Security subpage + Device SSH keys)
        ShinGroupedSection(
            modifier = Modifier.testTag("settings-section-security"),
        ) {
            SettingsNavRow(
                title = stringResource(ShinStrings.SettingsSectionSecurity.resourceId),
                value = currentBiometricLabel,
                leadingIcon = ShinIcons.Shield,
                showDivider = true,
                onClick = onOpenSecurity,
                testTag = "settings-row-security",
                selected = selectedCategory == SettingsTwoPaneCategory.SECURITY,
                sidebarStyle = sidebarStyle,
            )
            SettingsNavRow(
                title = stringResource(ShinStrings.SettingsSshKeysLabel.resourceId),
                value = state.deviceSshKeys.size.takeIf { it > 0 }?.toString(),
                leadingIcon = ShinIcons.Key,
                onClick = onOpenSshKeys,
                testTag = "settings-row-ssh-keys",
                selected = selectedCategory == SettingsTwoPaneCategory.SSH_KEYS,
                sidebarStyle = sidebarStyle,
            )
        }

        // Category 4: Support (Diagnostics + Open-Source Licences) + restrained version footer
        Column(verticalArrangement = Arrangement.spacedBy(8.dp)) {
            ShinGroupedSection(
                modifier = Modifier.testTag("settings-section-support"),
            ) {
                SettingsNavRow(
                    title = stringResource(ShinStrings.SettingsDiagnosticsTitle.resourceId),
                    leadingIcon = ShinIcons.Info,
                    showDivider = true,
                    onClick = onOpenDiagnostics,
                    testTag = "settings-row-diagnostics",
                    selected = selectedCategory == SettingsTwoPaneCategory.DIAGNOSTICS,
                    sidebarStyle = sidebarStyle,
                )
                SettingsNavRow(
                    title = stringResource(ShinStrings.SettingsLicensesLabel.resourceId),
                    leadingIcon = ShinIcons.FileText,
                    onClick = onOpenLicenses,
                    testTag = "settings-row-licenses",
                    selected = selectedCategory == SettingsTwoPaneCategory.LICENSES,
                    sidebarStyle = sidebarStyle,
                )
            }
            if (state.appVersion.isNotBlank()) {
                val versionFooter = "${stringResource(ShinStrings.SettingsVersionLabel.resourceId)} ${state.appVersion}"
                Text(
                    text = versionFooter,
                    color = Color(palette.tertiary),
                    style = ShinTheme.typography.footnote,
                    modifier = Modifier
                        .padding(horizontal = ShinSpacing.lg.dp)
                        .testTag("settings-version-footer"),
                )
            }
        }
    }
}

@Composable
private fun SettingsNotificationsSubpage(
    state: SettingsUiState,
    onTogglePushPrivateMode: (Boolean) -> Unit,
    onOpenNotificationPreview: () -> Unit,
    onOpenPushSetup: () -> Unit,
    onBack: () -> Unit,
    modifier: Modifier = Modifier,
    showBackButton: Boolean = true,
) {
    val palette = ShinTheme.palette
    val scrollState = rememberScrollState()
    val settings = state.settings
    val currentPreviewLabel = stringResource(notificationPreviewLabelResId(settings.notificationPreviewMode))

    Column(
        modifier = modifier
            .fillMaxSize()
            .background(Color(palette.groupedBackground))
            .testTag("settings-notifications-subpage"),
    ) {
        SettingsTopHeader(
            title = stringResource(ShinStrings.NotifySectionTitle.resourceId),
            onBack = onBack,
            backTestTag = "settings-subpage-back",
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
                Text(
                    text = stringResource(ShinStrings.NotifyPermissionBody.resourceId),
                    color = Color(palette.secondary),
                    style = ShinTheme.typography.footnote,
                    modifier = Modifier.padding(horizontal = 4.dp),
                )

                if (state.pushSetup.servers.isNotEmpty()) {
                    ShinGroupedSection(
                        header = stringResource(ShinStrings.SettingsPushServersSection.resourceId),
                        modifier = Modifier.testTag("settings-notifications-computers-section"),
                    ) {
                        state.pushSetup.servers.forEachIndexed { index, server ->
                            val statusText = stringResource(
                                if (server.isRegistered) {
                                    ShinStrings.SettingsPushServerRegistered.resourceId
                                } else {
                                    ShinStrings.SettingsPushServerNotRegistered.resourceId
                                },
                            )
                            SettingsNavRow(
                                title = server.serverName,
                                subtitle = statusText,
                                showDivider = index < state.pushSetup.servers.lastIndex,
                                onClick = onOpenPushSetup,
                                testTag = "settings-notifications-server-${server.serverId}",
                            )
                        }
                    }
                }

                ShinGroupedSection(
                    header = stringResource(ShinStrings.NotifySectionTitle.resourceId),
                    modifier = Modifier.testTag("settings-notifications-options-section"),
                ) {
                    SettingsNavRow(
                        title = stringResource(ShinStrings.SettingsPushPreviewTitle.resourceId),
                        value = currentPreviewLabel,
                        leadingIcon = ShinIcons.Eye,
                        showDivider = true,
                        onClick = onOpenNotificationPreview,
                        testTag = "settings-row-push-preview",
                    )
                    SettingsSwitchRow(
                        title = stringResource(ShinStrings.SettingsPushPrivateMode.resourceId),
                        description = stringResource(ShinStrings.SettingsPushPrivateModeDesc.resourceId),
                        leadingIcon = ShinIcons.Bell,
                        checked = settings.pushPrivateMode,
                        onCheckedChange = onTogglePushPrivateMode,
                        testTag = "settings-switch-push-private",
                    )
                }

                ShinGroupedSection(
                    header = stringResource(ShinStrings.SettingsPushSetupLabel.resourceId),
                    modifier = Modifier.testTag("settings-notifications-setup-section"),
                ) {
                    SettingsNavRow(
                        title = stringResource(ShinStrings.SettingsPushSetupLabel.resourceId),
                        subtitle = stringResource(
                            if (state.pushSetup.fcmConfigured) {
                                ShinStrings.SettingsPushFcmStatusReady.resourceId
                            } else {
                                ShinStrings.SettingsPushFcmStatusNotConfigured.resourceId
                            },
                        ),
                        leadingIcon = ShinIcons.MessageSquare,
                        onClick = onOpenPushSetup,
                        testTag = "settings-row-push-setup",
                    )
                }
            }
        }
    }
}

@Composable
private fun SettingsSecuritySubpage(
    state: SettingsUiState,
    onSelectBiometricPolicy: (BiometricUnlockPolicy) -> Unit,
    onOpenKnownHosts: () -> Unit,
    onBack: () -> Unit,
    modifier: Modifier = Modifier,
    showBackButton: Boolean = true,
) {
    val palette = ShinTheme.palette
    val scrollState = rememberScrollState()
    val settings = state.settings

    Column(
        modifier = modifier
            .fillMaxSize()
            .background(Color(palette.groupedBackground))
            .testTag("settings-security-subpage"),
    ) {
        SettingsTopHeader(
            title = stringResource(ShinStrings.SettingsSectionSecurity.resourceId),
            onBack = onBack,
            backTestTag = "settings-subpage-back",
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
                Column(verticalArrangement = Arrangement.spacedBy(6.dp)) {
                    ShinGroupedSection(
                        header = stringResource(ShinStrings.SettingsBiometricPolicyLabel.resourceId),
                        modifier = Modifier.testTag("settings-security-biometric-section"),
                    ) {
                        SettingsOptionRow(
                            title = stringResource(ShinStrings.SettingsBiometricPerSign.resourceId),
                            subtitle = stringResource(ShinStrings.SettingsBiometricPerSignDesc.resourceId),
                            leadingIcon = ShinIcons.Lock,
                            selected = settings.biometricPolicy == BiometricUnlockPolicy.PER_SIGN,
                            showDivider = true,
                            onClick = { onSelectBiometricPolicy(BiometricUnlockPolicy.PER_SIGN) },
                            testTag = "settings-biometric-per_sign",
                        )
                        SettingsOptionRow(
                            title = stringResource(ShinStrings.SettingsBiometricBurst15s.resourceId),
                            subtitle = stringResource(ShinStrings.SettingsBiometricBurst15sDesc.resourceId),
                            leadingIcon = ShinIcons.Lock,
                            selected = settings.biometricPolicy == BiometricUnlockPolicy.BURST_WINDOW_15S,
                            showDivider = true,
                            onClick = { onSelectBiometricPolicy(BiometricUnlockPolicy.BURST_WINDOW_15S) },
                            testTag = "settings-biometric-burst_window_15s",
                        )
                        SettingsOptionRow(
                            title = if (settings.biometricPolicy == BiometricUnlockPolicy.KEEP_UNLOCKED_1H) {
                                stringResource(ShinStrings.SettingsBiometricKeepUnlockedValue.resourceId)
                            } else {
                                stringResource(ShinStrings.SettingsBiometricKeepUnlocked.resourceId)
                            },
                            subtitle = stringResource(ShinStrings.SettingsBiometricKeepUnlockedDesc.resourceId),
                            leadingIcon = ShinIcons.Lock,
                            selected = settings.biometricPolicy == BiometricUnlockPolicy.KEEP_UNLOCKED_1H,
                            onClick = { onSelectBiometricPolicy(BiometricUnlockPolicy.KEEP_UNLOCKED_1H) },
                            testTag = "settings-biometric-keep_unlocked_1h",
                        )
                    }
                    Text(
                        text = stringResource(ShinStrings.SettingsBiometricDisclosureFooter.resourceId),
                        color = Color(palette.tertiary),
                        style = ShinTheme.typography.footnote,
                        modifier = Modifier
                            .padding(horizontal = ShinSpacing.lg.dp)
                            .testTag("settings-biometric-disclosure"),
                    )
                }

                ShinGroupedSection(
                    header = stringResource(ShinStrings.SettingsKnownHostsTitle.resourceId),
                    modifier = Modifier.testTag("settings-security-known-hosts-section"),
                ) {
                    SettingsNavRow(
                        title = stringResource(ShinStrings.SettingsKnownHostsTitle.resourceId),
                        value = state.knownHosts.size.takeIf { it > 0 }?.toString(),
                        leadingIcon = ShinIcons.Shield,
                        onClick = onOpenKnownHosts,
                        testTag = "settings-row-known-hosts",
                    )
                }
            }
        }
    }
}

@Composable
private fun SettingsTerminalSubpage(
    state: SettingsUiState,
    onSelectFrameRateMode: (TerminalFrameRateMode) -> Unit,
    onToggleKeyBarHaptics: (Boolean) -> Unit,
    onToggleVoiceDictation: (Boolean) -> Unit,
    onTogglePreferMosh: (Boolean) -> Unit,
    onBack: () -> Unit,
    modifier: Modifier = Modifier,
    showBackButton: Boolean = true,
) {
    val palette = ShinTheme.palette
    val scrollState = rememberScrollState()
    val settings = state.settings

    Column(
        modifier = modifier
            .fillMaxSize()
            .background(Color(palette.groupedBackground))
            .testTag("settings-terminal-subpage"),
    ) {
        SettingsTopHeader(
            title = stringResource(ShinStrings.SettingsSectionTerminalKeyBar.resourceId),
            onBack = onBack,
            backTestTag = "settings-subpage-back",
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
                    header = stringResource(ShinStrings.SettingsSectionTerminalKeyBar.resourceId),
                    modifier = Modifier.testTag("settings-terminal-options-section"),
                ) {
                    Column(
                        modifier = Modifier
                            .fillMaxWidth()
                            .padding(horizontal = ShinSpacing.lg.dp, vertical = 12.dp),
                        verticalArrangement = Arrangement.spacedBy(10.dp),
                    ) {
                        Text(
                            text = stringResource(ShinStrings.SettingsFrameRateLabel.resourceId),
                            color = Color(palette.text),
                            style = ShinTheme.typography.rowTitle,
                        )
                        SettingsSegmentedBar(
                            options = listOf(
                                TerminalFrameRateMode.AUTO to stringResource(ShinStrings.SettingsFrameRateAuto.resourceId),
                                TerminalFrameRateMode.HZ_60 to stringResource(ShinStrings.SettingsFrameRate60.resourceId),
                                TerminalFrameRateMode.HZ_120 to stringResource(ShinStrings.SettingsFrameRate120.resourceId),
                            ),
                            selected = settings.terminalFrameRateMode,
                            onSelect = onSelectFrameRateMode,
                            tagFor = { mode -> "settings-frame-rate-${mode.rawValue}" },
                        )
                    }
                    ShinHairline(startIndent = ShinSpacing.lg.dp)
                    SettingsSwitchRow(
                        title = stringResource(ShinStrings.SettingsKeyBarHaptics.resourceId),
                        description = stringResource(ShinStrings.SettingsKeyBarHapticsDesc.resourceId),
                        leadingIcon = ShinIcons.Keyboard,
                        checked = settings.keyBarHapticsEnabled,
                        onCheckedChange = onToggleKeyBarHaptics,
                        showDivider = true,
                        testTag = "settings-switch-keybar-haptics",
                    )
                    SettingsSwitchRow(
                        title = stringResource(ShinStrings.SettingsVoiceDictation.resourceId),
                        description = stringResource(ShinStrings.SettingsVoiceDictationDesc.resourceId),
                        leadingIcon = ShinIcons.Mic,
                        checked = settings.voiceDictationEnabled,
                        onCheckedChange = onToggleVoiceDictation,
                        testTag = "settings-switch-voice-dictation",
                    )
                }

                ShinGroupedSection(
                    header = stringResource(ShinStrings.SettingsSectionConnectionMosh.resourceId),
                    modifier = Modifier.testTag("settings-connection-section"),
                ) {
                    SettingsSwitchRow(
                        title = stringResource(ShinStrings.SettingsPreferMosh.resourceId),
                        description = stringResource(ShinStrings.SettingsPreferMoshDesc.resourceId),
                        leadingIcon = ShinIcons.Activity,
                        checked = settings.preferMosh,
                        onCheckedChange = onTogglePreferMosh,
                        testTag = "settings-switch-prefer-mosh",
                    )
                }
            }
        }
    }
}

private fun biometricPolicyLabelResId(policy: BiometricUnlockPolicy): Int = when (policy) {
    BiometricUnlockPolicy.PER_SIGN -> ShinStrings.SettingsBiometricPerSign.resourceId
    BiometricUnlockPolicy.BURST_WINDOW_15S -> ShinStrings.SettingsBiometricBurst15s.resourceId
    BiometricUnlockPolicy.KEEP_UNLOCKED_1H -> ShinStrings.SettingsBiometricKeepUnlockedValue.resourceId
}

private fun frameRateLabelResId(mode: TerminalFrameRateMode): Int = when (mode) {
    TerminalFrameRateMode.AUTO -> ShinStrings.SettingsFrameRateAuto.resourceId
    TerminalFrameRateMode.HZ_60 -> ShinStrings.SettingsFrameRate60.resourceId
    TerminalFrameRateMode.HZ_120 -> ShinStrings.SettingsFrameRate120.resourceId
}
