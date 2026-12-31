package net.potafree.shinphony.m4b

import android.content.Context
import android.content.Intent
import android.content.pm.PackageManager
import android.media.MediaRecorder
import android.os.Build
import android.os.Bundle
import android.os.Handler
import android.os.Looper
import android.speech.RecognitionListener
import android.speech.RecognizerIntent
import android.speech.SpeechRecognizer
import java.io.File
import java.util.UUID
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.Job
import kotlinx.coroutines.launch
import net.potafree.shinphony.core.models.voice.VoiceCloudConfig
import net.potafree.shinphony.core.models.voice.VoiceProviderMode
import net.potafree.shinphony.feature.settings.VoiceCloudClient
import net.potafree.shinphony.feature.settings.VoiceTranscriptionRequest
import net.potafree.shinphony.feature.settings.VoiceTranscriptionResult
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.clickable
import androidx.compose.foundation.interaction.MutableInteractionSource
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.defaultMinSize
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.remember
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.flow.asStateFlow
import net.potafree.shinphony.design.ShinRadius
import net.potafree.shinphony.design.ShinSpacing
import net.potafree.shinphony.design.compose.NoRippleIndication
import net.potafree.shinphony.design.compose.ShinTheme
import net.potafree.shinphony.l10n.ShinStrings

enum class VoiceDictationStatus {
    IDLE,
    LISTENING,
    UNAVAILABLE,
    PERMISSION_DENIED,
    ERROR,
}

data class VoiceDictationState(
    val status: VoiceDictationStatus = VoiceDictationStatus.IDLE,
    val partialTranscript: String = "",
    val lastErrorCode: Int? = null,
)

interface SpeechRecognizerClient {
    fun isRecognitionAvailable(): Boolean
    fun startListening(
        languageTag: String?,
        onReady: () -> Unit,
        onPartialResult: (String) -> Unit,
        onFinalResult: (String) -> Unit,
        onError: (Int) -> Unit,
    )

    fun stopListening()
    fun destroy()
}

interface CloudAudioRecorder {
    fun isRecordingSupported(): Boolean = true
    fun setOnLimitReachedListener(listener: (() -> Unit)?) {}
    fun startRecording(): Boolean
    fun stopAndReadAudio(): ByteArray?
    fun cancelAndCleanup()
}

/**
 * Bounded Android [MediaRecorder] wrapper recording M4A audio into private app cache
 * (<= 60 s, <= 4 MiB) and deleting the temp file immediately after reading bytes.
 */
class AndroidMediaAudioRecorder(
    private val context: Context,
) : CloudAudioRecorder {
    private val lock = Any()
    private var recorder: MediaRecorder? = null
    private var outputFile: File? = null

    @Volatile
    private var onLimitReached: (() -> Unit)? = null

    init {
        sweepOrphanRecordings(context.cacheDir)
    }

    override fun setOnLimitReachedListener(listener: (() -> Unit)?) {
        onLimitReached = listener
    }

    override fun isRecordingSupported(): Boolean =
        context.packageManager.hasSystemFeature(PackageManager.FEATURE_MICROPHONE)

    override fun startRecording(): Boolean {
        cancelAndCleanup()
        val file = File(context.cacheDir, "$FILE_PREFIX${UUID.randomUUID()}$FILE_SUFFIX")
        return try {
            val mediaRecorder = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) {
                MediaRecorder(context)
            } else {
                @Suppress("DEPRECATION")
                MediaRecorder()
            }
            mediaRecorder.setAudioSource(MediaRecorder.AudioSource.MIC)
            mediaRecorder.setOutputFormat(MediaRecorder.OutputFormat.MPEG_4)
            mediaRecorder.setAudioEncoder(MediaRecorder.AudioEncoder.AAC)
            mediaRecorder.setAudioSamplingRate(16_000)
            mediaRecorder.setAudioEncodingBitRate(32_000)
            mediaRecorder.setMaxDuration(MAX_DURATION_MS)
            mediaRecorder.setMaxFileSize(MAX_RECORDING_BYTES)
            mediaRecorder.setOnInfoListener { _, what, _ ->
                if (what == MediaRecorder.MEDIA_RECORDER_INFO_MAX_DURATION_REACHED ||
                    what == MediaRecorder.MEDIA_RECORDER_INFO_MAX_FILESIZE_REACHED
                ) {
                    onLimitReached?.invoke()
                }
            }
            mediaRecorder.setOutputFile(file.absolutePath)
            mediaRecorder.prepare()
            mediaRecorder.start()
            synchronized(lock) {
                recorder = mediaRecorder
                outputFile = file
            }
            true
        } catch (_: Throwable) {
            runCatching { file.delete() }
            cancelAndCleanup()
            false
        }
    }

    override fun stopAndReadAudio(): ByteArray? {
        val (active, file) = synchronized(lock) {
            val a = recorder
            val f = outputFile
            recorder = null
            outputFile = null
            a to f
        }
        try {
            if (active != null) {
                runCatching { active.setOnInfoListener(null) }
                runCatching { active.stop() }
                runCatching { active.release() }
            }
            if (file == null || !file.isFile) return null
            if (file.length() <= 0L || file.length() > MAX_RECORDING_BYTES) return null
            return runCatching { file.readBytes() }.getOrNull()
        } finally {
            runCatching { file?.delete() }
        }
    }

    override fun cancelAndCleanup() {
        val (active, file) = synchronized(lock) {
            val a = recorder
            val f = outputFile
            recorder = null
            outputFile = null
            a to f
        }
        if (active != null) {
            runCatching { active.setOnInfoListener(null) }
            runCatching { active.stop() }
            runCatching { active.reset() }
            runCatching { active.release() }
        }
        runCatching { file?.delete() }
    }

    companion object {
        const val MAX_DURATION_MS: Int = 60_000
        const val MAX_RECORDING_BYTES: Long = 4L * 1024L * 1024L
        private const val FILE_PREFIX: String = "shinphony-voice-"
        private const val FILE_SUFFIX: String = ".m4a"

        fun sweepOrphanRecordings(cacheDir: File?) {
            if (cacheDir == null || !cacheDir.isDirectory) return
            runCatching {
                cacheDir.listFiles { _, name ->
                    name.startsWith(FILE_PREFIX) && name.endsWith(FILE_SUFFIX)
                }?.forEach { file ->
                    runCatching { file.delete() }
                }
            }
        }
    }
}

/**
 * Main-thread Android [SpeechRecognizer] wrapper with strict cancel + destroy lifecycle cleanup.
 */
class AndroidSpeechRecognizerClient(
    private val context: Context,
) : SpeechRecognizerClient {
    private val mainHandler = Handler(Looper.getMainLooper())
    private var recognizer: SpeechRecognizer? = null

    override fun isRecognitionAvailable(): Boolean =
        context.packageManager.hasSystemFeature(PackageManager.FEATURE_MICROPHONE) &&
            (isOnDeviceRecognitionAvailable() ||
                runCatching { SpeechRecognizer.isRecognitionAvailable(context) }.getOrDefault(false))

    fun isOnDeviceRecognitionAvailable(): Boolean =
        Build.VERSION.SDK_INT >= Build.VERSION_CODES.S &&
            runCatching { SpeechRecognizer.isOnDeviceRecognitionAvailable(context) }.getOrDefault(false)

    override fun startListening(
        languageTag: String?,
        onReady: () -> Unit,
        onPartialResult: (String) -> Unit,
        onFinalResult: (String) -> Unit,
        onError: (Int) -> Unit,
    ) {
        runOnMain {
            destroyInternal()
            val created = runCatching {
                if (isOnDeviceRecognitionAvailable()) {
                    SpeechRecognizer.createOnDeviceSpeechRecognizer(context)
                } else {
                    SpeechRecognizer.createSpeechRecognizer(context)
                }
            }.getOrNull()
            if (created == null) {
                onError(SpeechRecognizer.ERROR_CLIENT)
                return@runOnMain
            }
            created.setRecognitionListener(
                object : RecognitionListener {
                    override fun onReadyForSpeech(params: Bundle?) {
                        if (recognizer !== created) return
                        onReady()
                    }

                    override fun onBeginningOfSpeech() = Unit
                    override fun onRmsChanged(rmsdB: Float) = Unit
                    override fun onBufferReceived(buffer: ByteArray?) = Unit
                    override fun onEndOfSpeech() = Unit

                    override fun onError(error: Int) {
                        if (recognizer !== created) return
                        onError(error)
                    }

                    override fun onResults(results: Bundle?) {
                        if (recognizer !== created) return
                        val best = results
                            ?.getStringArrayList(SpeechRecognizer.RESULTS_RECOGNITION)
                            ?.firstOrNull()
                            .orEmpty()
                        onFinalResult(best)
                    }

                    override fun onPartialResults(partialResults: Bundle?) {
                        if (recognizer !== created) return
                        val partial = partialResults
                            ?.getStringArrayList(SpeechRecognizer.RESULTS_RECOGNITION)
                            ?.firstOrNull()
                            .orEmpty()
                        onPartialResult(partial)
                    }

                    override fun onEvent(eventType: Int, params: Bundle?) = Unit
                },
            )
            val intent = Intent(RecognizerIntent.ACTION_RECOGNIZE_SPEECH).apply {
                putExtra(RecognizerIntent.EXTRA_LANGUAGE_MODEL, RecognizerIntent.LANGUAGE_MODEL_FREE_FORM)
                putExtra(RecognizerIntent.EXTRA_PARTIAL_RESULTS, true)
                putExtra(RecognizerIntent.EXTRA_MAX_RESULTS, 1)
                if (!languageTag.isNullOrBlank()) {
                    putExtra(RecognizerIntent.EXTRA_LANGUAGE, languageTag)
                }
            }
            recognizer = created
            runCatching { created.startListening(intent) }.onFailure {
                destroyInternal()
                onError(SpeechRecognizer.ERROR_CLIENT)
            }
        }
    }

    override fun stopListening() {
        runOnMain {
            runCatching { recognizer?.stopListening() }
        }
    }

    override fun destroy() {
        runOnMain {
            destroyInternal()
        }
    }

    private fun destroyInternal() {
        val active = recognizer ?: return
        recognizer = null
        runCatching { active.cancel() }
        runCatching { active.destroy() }
    }

    private fun runOnMain(block: () -> Unit) {
        if (Looper.myLooper() == Looper.getMainLooper()) {
            block()
        } else {
            mainHandler.post(block)
        }
    }
}

/**
 * Lifecycle-safe Voice Dictation controller wired to the Terminal KeyBar `Voice` action.
 * - Requests `RECORD_AUDIO` runtime permission ONLY when explicitly tapped and not yet granted.
 * - Immediately stops & destroys the underlying [SpeechRecognizer] on [onStop] and [release].
 */
class VoiceDictationBridge(
    private val client: SpeechRecognizerClient,
    private val isEnabledProvider: () -> Boolean,
    private val hasRecordAudioPermission: () -> Boolean,
    private val requestRecordAudioPermission: () -> Unit,
    private val languageTagProvider: () -> String? = { null },
    private val onTranscriptCommitted: (ByteArray) -> Unit,
    private val providerModeProvider: () -> VoiceProviderMode = { VoiceProviderMode.ON_DEVICE },
    private val cloudConfigProvider: () -> VoiceCloudConfig = { VoiceCloudConfig() },
    private val cloudApiKeyProvider: (suspend () -> String?)? = null,
    private val cloudRecorder: CloudAudioRecorder? = null,
    private val cloudClient: VoiceCloudClient = VoiceCloudClient(),
    private val scope: CoroutineScope? = null,
    private val activeTabIdProvider: () -> String? = { null },
) {
    private val lock = Any()
    private val _state = MutableStateFlow(VoiceDictationState())
    val state: StateFlow<VoiceDictationState> = _state.asStateFlow()

    @Volatile
    private var pendingStartAfterPermission: Boolean = false

    private var listeningGeneration: Long = 0L
    private var activeCloudRecording: Boolean = false
    private var activeDictationTargetTabId: String? = null
    private var cloudTranscribeJob: Job? = null

    init {
        cloudRecorder?.setOnLimitReachedListener {
            onCloudRecordingLimitReached()
        }
    }

    fun onCloudRecordingLimitReached() {
        val stopRequest: Pair<Long, String?>? = synchronized(lock) {
            if (_state.value.status == VoiceDictationStatus.LISTENING && activeCloudRecording) {
                activeCloudRecording = false
                listeningGeneration to activeDictationTargetTabId
            } else {
                null
            }
        }
        if (stopRequest != null) {
            dispatchStopAndCloudTranscription(stopRequest.first, stopRequest.second)
        }
    }

    fun onVoiceButtonTapped() {
        val cloudStopRequest: Pair<Long, String?>? = synchronized(lock) {
            if (_state.value.status == VoiceDictationStatus.LISTENING) {
                if (activeCloudRecording) {
                    activeCloudRecording = false
                    listeningGeneration to activeDictationTargetTabId
                } else {
                    stopLocked()
                    null
                }
            } else {
                if (!isEnabledProvider()) {
                    pendingStartAfterPermission = false
                    _state.value = VoiceDictationState(status = VoiceDictationStatus.IDLE)
                    return
                }
                if (!isCurrentProviderAvailable()) {
                    pendingStartAfterPermission = false
                    _state.value = VoiceDictationState(status = VoiceDictationStatus.UNAVAILABLE)
                    return
                }
                if (!hasRecordAudioPermission()) {
                    pendingStartAfterPermission = true
                    requestRecordAudioPermission()
                    return
                }
                startListeningLocked()
                null
            }
        }
        if (cloudStopRequest != null) {
            dispatchStopAndCloudTranscription(cloudStopRequest.first, cloudStopRequest.second)
        }
    }

    fun onPermissionResult(granted: Boolean) {
        synchronized(lock) {
            val shouldStart = pendingStartAfterPermission
            pendingStartAfterPermission = false
            if (!granted) {
                _state.value = VoiceDictationState(status = VoiceDictationStatus.PERMISSION_DENIED)
                return
            }
            if (!shouldStart || !isEnabledProvider()) {
                _state.value = VoiceDictationState(status = VoiceDictationStatus.IDLE)
                return
            }
            if (!isCurrentProviderAvailable()) {
                _state.value = VoiceDictationState(status = VoiceDictationStatus.UNAVAILABLE)
                return
            }
            startListeningLocked()
        }
    }

    fun isCurrentProviderAvailable(): Boolean =
        when (providerModeProvider()) {
            VoiceProviderMode.ON_DEVICE -> client.isRecognitionAvailable()
            VoiceProviderMode.CLOUD_WHISPER ->
                cloudRecorder != null && cloudRecorder.isRecordingSupported() && scope != null
        }

    fun stop() {
        synchronized(lock) {
            stopLocked()
        }
    }

    fun dismissFeedback() {
        synchronized(lock) {
            if (_state.value.status != VoiceDictationStatus.LISTENING) {
                _state.value = VoiceDictationState(status = VoiceDictationStatus.IDLE)
            }
        }
    }

    fun onSettingsEnabledChanged(enabled: Boolean) {
        if (!enabled) {
            synchronized(lock) {
                teardownLocked()
            }
        }
    }

    fun onStop() {
        synchronized(lock) {
            teardownLocked()
        }
    }

    fun release() {
        synchronized(lock) {
            teardownLocked()
        }
    }

    private fun startListeningLocked() {
        val originTabId = activeTabIdProvider()
        if (providerModeProvider() == VoiceProviderMode.CLOUD_WHISPER) {
            val recorder = cloudRecorder
            if (recorder == null || !recorder.startRecording()) {
                _state.value = VoiceDictationState(status = VoiceDictationStatus.ERROR)
                return
            }
            listeningGeneration += 1L
            activeCloudRecording = true
            activeDictationTargetTabId = originTabId
            _state.value = VoiceDictationState(status = VoiceDictationStatus.LISTENING)
            return
        }
        val gen = ++listeningGeneration
        activeCloudRecording = false
        activeDictationTargetTabId = originTabId
        _state.value = VoiceDictationState(status = VoiceDictationStatus.LISTENING)
        val langTag = languageTagProvider()
        client.startListening(
            languageTag = langTag,
            onReady = {
                synchronized(lock) {
                    if (gen != listeningGeneration || _state.value.status != VoiceDictationStatus.LISTENING) return@synchronized
                    _state.value = _state.value.copy(status = VoiceDictationStatus.LISTENING)
                }
            },
            onPartialResult = { partial ->
                synchronized(lock) {
                    if (gen != listeningGeneration || _state.value.status != VoiceDictationStatus.LISTENING) return@synchronized
                    _state.value = _state.value.copy(partialTranscript = partial)
                }
            },
            onFinalResult = { transcript ->
                val bytesToCommit: ByteArray? = synchronized(lock) {
                    if (gen != listeningGeneration || _state.value.status != VoiceDictationStatus.LISTENING) {
                        return@synchronized null
                    }
                    listeningGeneration += 1L
                    client.destroy()
                    _state.value = VoiceDictationState(status = VoiceDictationStatus.IDLE)
                    val currentTab = activeTabIdProvider()
                    if (originTabId != null && currentTab != originTabId) {
                        return@synchronized null
                    }
                    val trimmed = transcript.trim()
                    if (trimmed.isNotEmpty()) trimmed.toByteArray(Charsets.UTF_8) else null
                }
                if (bytesToCommit != null) {
                    onTranscriptCommitted(bytesToCommit)
                }
            },
            onError = { errorCode ->
                synchronized(lock) {
                    if (gen != listeningGeneration || _state.value.status != VoiceDictationStatus.LISTENING) {
                        return@synchronized
                    }
                    listeningGeneration += 1L
                    client.destroy()
                    val benign = errorCode == SpeechRecognizer.ERROR_NO_MATCH ||
                        errorCode == SpeechRecognizer.ERROR_SPEECH_TIMEOUT
                    _state.value = if (benign) {
                        VoiceDictationState(status = VoiceDictationStatus.IDLE)
                    } else {
                        VoiceDictationState(
                            status = VoiceDictationStatus.ERROR,
                            lastErrorCode = errorCode,
                        )
                    }
                }
            },
        )
    }

    private fun dispatchStopAndCloudTranscription(gen: Long, originTabId: String?) {
        val activeScope = scope
        if (activeScope == null) {
            cloudRecorder?.cancelAndCleanup()
            synchronized(lock) {
                if (gen == listeningGeneration) {
                    _state.value = VoiceDictationState(status = VoiceDictationStatus.UNAVAILABLE)
                }
            }
            return
        }
        cloudTranscribeJob?.cancel()
        cloudTranscribeJob = activeScope.launch(Dispatchers.IO) {
            val audioBytes = cloudRecorder?.stopAndReadAudio()
            if (audioBytes == null || audioBytes.isEmpty()) {
                synchronized(lock) {
                    if (gen == listeningGeneration) {
                        listeningGeneration += 1L
                        _state.value = VoiceDictationState(status = VoiceDictationStatus.IDLE)
                    }
                }
                return@launch
            }
            try {
                val baseConfig = cloudConfigProvider()
                val effectiveHint = baseConfig.languageHint.ifBlank { languageTagProvider().orEmpty() }
                val config = baseConfig.copy(languageHint = effectiveHint)
                val apiKey = runCatching { cloudApiKeyProvider?.invoke() }.getOrNull()
                val result = cloudClient.transcribe(
                    VoiceTranscriptionRequest(
                        config = config,
                        apiKey = apiKey,
                        audioBytes = audioBytes,
                    ),
                )
                val bytesToCommit: ByteArray? = synchronized(lock) {
                    if (gen != listeningGeneration) return@synchronized null
                    listeningGeneration += 1L
                    when (result) {
                        is VoiceTranscriptionResult.Success -> {
                            _state.value = VoiceDictationState(status = VoiceDictationStatus.IDLE)
                            val currentTab = activeTabIdProvider()
                            if (originTabId != null && currentTab != originTabId) {
                                null
                            } else {
                                val trimmed = result.text.trim()
                                if (trimmed.isNotEmpty()) trimmed.toByteArray(Charsets.UTF_8) else null
                            }
                        }
                        is VoiceTranscriptionResult.Failure -> {
                            _state.value = VoiceDictationState(
                                status = VoiceDictationStatus.ERROR,
                                lastErrorCode = result.statusCode,
                            )
                            null
                        }
                    }
                }
                if (bytesToCommit != null) {
                    onTranscriptCommitted(bytesToCommit)
                }
            } finally {
                audioBytes.fill(0)
            }
        }
    }

    private fun stopLocked() {
        listeningGeneration += 1L
        pendingStartAfterPermission = false
        activeCloudRecording = false
        activeDictationTargetTabId = null
        cloudTranscribeJob?.cancel()
        cloudTranscribeJob = null
        cloudRecorder?.cancelAndCleanup()
        client.stopListening()
        client.destroy()
        _state.value = VoiceDictationState(status = VoiceDictationStatus.IDLE)
    }

    private fun teardownLocked() {
        listeningGeneration += 1L
        pendingStartAfterPermission = false
        activeCloudRecording = false
        activeDictationTargetTabId = null
        cloudTranscribeJob?.cancel()
        cloudTranscribeJob = null
        cloudRecorder?.cancelAndCleanup()
        client.destroy()
        _state.value = VoiceDictationState(status = VoiceDictationStatus.IDLE)
    }
}

/**
 * Subtle monochrome in-window listening pill rendered inside focus-blocked `TerminalKeyBarHostView`.
 * Never creates a separate Android Window (`Popup`/`Dialog`) and never steals terminal IME focus.
 */
@Composable
fun VoiceDictationStatusPill(
    state: VoiceDictationState,
    onStopOrDismiss: () -> Unit,
    modifier: Modifier = Modifier,
) {
    if (state.status == VoiceDictationStatus.IDLE) return

    val palette = ShinTheme.palette
    val shape = RoundedCornerShape(ShinRadius.control.dp)
    val dotColor = when (state.status) {
        VoiceDictationStatus.LISTENING -> Color(palette.text)
        VoiceDictationStatus.UNAVAILABLE,
        VoiceDictationStatus.PERMISSION_DENIED,
        -> Color(palette.warning)
        VoiceDictationStatus.ERROR -> Color(palette.danger)
        VoiceDictationStatus.IDLE -> Color.Transparent
    }
    val statusLabel = when (state.status) {
        VoiceDictationStatus.LISTENING -> if (state.partialTranscript.isNotBlank()) {
            state.partialTranscript
        } else {
            stringResource(ShinStrings.VoiceDictationListening.resourceId)
        }
        VoiceDictationStatus.UNAVAILABLE -> stringResource(ShinStrings.VoiceDictationUnavailable.resourceId)
        VoiceDictationStatus.PERMISSION_DENIED -> stringResource(ShinStrings.VoiceDictationMicPermission.resourceId)
        VoiceDictationStatus.ERROR -> stringResource(ShinStrings.VoiceDictationUnavailable.resourceId)
        VoiceDictationStatus.IDLE -> return
    }
    val borderMod = if (ShinTheme.dark) {
        Modifier
    } else {
        Modifier.border(0.5.dp, Color(palette.hairline), shape)
    }

    // Outer 44dp (ShinSpacing.touch) hit target container wrapping the 36dp monochrome visual pill (DESIGN.md).
    Box(
        modifier = modifier
            .testTag("voice-dictation-pill")
            .defaultMinSize(minWidth = ShinSpacing.touch.dp, minHeight = ShinSpacing.touch.dp)
            .clickable(
                interactionSource = remember { MutableInteractionSource() },
                indication = NoRippleIndication(Color(palette.text)),
                role = Role.Button,
                onClick = onStopOrDismiss,
            ),
        contentAlignment = Alignment.Center,
    ) {
        Row(
            modifier = Modifier
                .defaultMinSize(minHeight = 36.dp)
                .clip(shape)
                .background(Color(palette.surface))
                .then(borderMod)
                .padding(horizontal = ShinSpacing.md.dp, vertical = ShinSpacing.xs.dp),
            verticalAlignment = Alignment.CenterVertically,
            horizontalArrangement = Arrangement.spacedBy(ShinSpacing.sm.dp),
        ) {
            Box(
                modifier = Modifier
                    .size(7.dp)
                    .clip(CircleShape)
                    .background(dotColor),
            )
            Text(
                text = statusLabel,
                color = Color(palette.text),
                style = MaterialTheme.typography.labelMedium.copy(
                    fontWeight = if (state.status == VoiceDictationStatus.LISTENING) FontWeight.Medium else FontWeight.Normal,
                ),
                maxLines = 1,
                overflow = TextOverflow.Ellipsis,
            )
        }
    }
}
