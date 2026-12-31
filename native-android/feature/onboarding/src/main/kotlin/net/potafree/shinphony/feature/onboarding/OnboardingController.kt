package net.potafree.shinphony.feature.onboarding

import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Job
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.flow.asStateFlow
import kotlinx.coroutines.flow.update
import kotlinx.coroutines.launch
import net.potafree.shinphony.core.pairing.PairingStage
import net.potafree.shinphony.core.pairing.SshPairingCoordinator

enum class OnboardingRoute {
    QR_SCANNER,
    MANUAL_FORM,
}

data class OnboardingUiState(
    val route: OnboardingRoute = OnboardingRoute.QR_SCANNER,
    val pairingStage: PairingStage = PairingStage.Idle,
    val formState: ServerFormState = ServerFormState(),
)

class OnboardingController(
    private val pairingCoordinator: SshPairingCoordinator,
    private val scope: CoroutineScope,
    initialRoute: OnboardingRoute = OnboardingRoute.QR_SCANNER,
    initialFormState: ServerFormState = ServerFormState(),
) {
    private val _uiState = MutableStateFlow(
        OnboardingUiState(route = initialRoute, formState = initialFormState),
    )
    val uiState: StateFlow<OnboardingUiState> = _uiState.asStateFlow()

    private var activeJob: Job? = null

    init {
        scope.launch {
            pairingCoordinator.stage.collect { stage ->
                _uiState.update { it.copy(pairingStage = stage) }
            }
        }
    }

    fun openManualForm(state: ServerFormState = _uiState.value.formState) {
        _uiState.update { it.copy(route = OnboardingRoute.MANUAL_FORM, formState = state) }
    }

    fun openQrScanner() {
        _uiState.update { it.copy(route = OnboardingRoute.QR_SCANNER) }
    }

    fun onQrCodeScanned(rawText: String) {
        if (rawText.isBlank()) return
        val current = _uiState.value.pairingStage
        if (current is PairingStage.FetchingHello ||
            current is PairingStage.VerifySas ||
            current is PairingStage.SendingGrant
        ) {
            return
        }
        activeJob?.cancel()
        activeJob = scope.launch {
            val result = pairingCoordinator.fetchHelloAndPrepareSas(rawText)
            _uiState.update { it.copy(pairingStage = result) }
        }
    }

    fun confirmSas() {
        if (_uiState.value.pairingStage !is PairingStage.VerifySas) return
        activeJob?.cancel()
        activeJob = scope.launch {
            val result = pairingCoordinator.confirmSasAndComplete()
            _uiState.update { it.copy(pairingStage = result) }
        }
    }

    fun retryPairing() {
        activeJob?.cancel()
        pairingCoordinator.reset()
        _uiState.update {
            it.copy(
                route = OnboardingRoute.QR_SCANNER,
                pairingStage = PairingStage.Idle,
            )
        }
    }

    fun cancelPairing() {
        activeJob?.cancel()
        pairingCoordinator.cancel()
        _uiState.update { it.copy(pairingStage = PairingStage.Cancelled) }
    }

    fun updateForm(transform: (ServerFormState) -> ServerFormState) {
        _uiState.update { it.copy(formState = transform(it.formState)) }
    }

    fun submitForm(): SavedServerDraft? {
        val current = _uiState.value.formState
        val draft = current.toSavedDraft()
        if (draft == null) {
            _uiState.update { it.copy(formState = it.formState.copy(showValidationErrors = true)) }
            return null
        }
        return draft
    }
}
