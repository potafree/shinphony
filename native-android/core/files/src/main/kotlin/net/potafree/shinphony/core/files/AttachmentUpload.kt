package net.potafree.shinphony.core.files

import java.util.Locale
import java.util.UUID
import java.util.concurrent.atomic.AtomicInteger
import kotlin.math.floor
import kotlin.math.roundToLong
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.flow.asStateFlow
import net.potafree.shinphony.core.connect.SshSftpClient

class AttachmentUploadCancelledException : CancellationException("Attachment upload cancelled")

enum class UploadCancelReason {
    USER,
    TARGET_CHANGED,
    DISPOSED,
}

enum class UploadPhase {
    IDLE,
    PREPARING,
    UPLOADING,
    COMPLETED,
    PARTIAL,
    CANCELLED,
    FAILED,
}

data class UploadCapsuleState(
    val batchId: String,
    val phase: UploadPhase,
    val totalFiles: Int,
    val currentFileIndex: Int = 0,
    val currentFileName: String? = null,
    val sentBytes: Long = 0L,
    val totalBytes: Long = 0L,
    val cancelReason: UploadCancelReason? = null,
    val completedRemotePaths: List<String> = emptyList(),
    val referencesText: String? = null,
    val errorDetail: String? = null,
    val leftoverRemotePaths: List<String> = emptyList(),
) {
    val isActive: Boolean
        get() = phase == UploadPhase.PREPARING || phase == UploadPhase.UPLOADING

    val fraction: Double?
        get() = when {
            phase == UploadPhase.COMPLETED -> 1.0
            phase != UploadPhase.UPLOADING || totalBytes <= 0L -> null
            else -> (sentBytes.toDouble() / totalBytes.toDouble()).coerceIn(0.0, 1.0)
        }

    val progressLabel: String?
        get() = if (totalBytes <= 0L) null else AttachmentUploadBatch.formatTransferProgress(sentBytes, totalBytes)
}

/**
 * Thread-safe upload batch cancel token and progress state machine feeding the
 * Terminal KeyBar Upload Capsule. Enforces iOS invariants H1-H5:
 * a cancelled batch inserts nothing, cleans up attempted remote files, and never
 * accepts late completions.
 */
class AttachmentUploadBatch(
    val fileNames: List<String>,
    val id: String = "upload-${NEXT_ID.getAndIncrement()}",
) {
    private val lock = Any()
    private var reason: UploadCancelReason? = null
    private val listeners = linkedMapOf<UUID, () -> Unit>()

    private val _state = MutableStateFlow(
        UploadCapsuleState(
            batchId = id,
            phase = UploadPhase.PREPARING,
            totalFiles = fileNames.size,
            currentFileName = fileNames.firstOrNull(),
        ),
    )
    val state: StateFlow<UploadCapsuleState> = _state.asStateFlow()

    val isCancelled: Boolean
        get() = synchronized(lock) { reason != null }

    val cancelReason: UploadCancelReason?
        get() = synchronized(lock) { reason }

    fun cancel(cancelReason: UploadCancelReason = UploadCancelReason.USER): Boolean {
        val snapshot: List<() -> Unit> = synchronized(lock) {
            if (reason != null) return false
            reason = cancelReason
            val copy = listeners.values.toList()
            listeners.clear()
            copy
        }
        for (listener in snapshot) {
            runCatching { listener() }
        }
        return true
    }

    fun onCancel(listener: () -> Unit): () -> Unit {
        val token = UUID.randomUUID()
        val alreadyCancelled = synchronized(lock) {
            if (reason != null) {
                true
            } else {
                listeners[token] = listener
                false
            }
        }
        if (alreadyCancelled) {
            runCatching { listener() }
            return {}
        }
        return {
            synchronized(lock) {
                listeners.remove(token)
            }
        }
    }

    fun throwIfCancelled() {
        if (isCancelled) throw AttachmentUploadCancelledException()
    }

    fun markUploading(
        fileIndex: Int,
        fileName: String,
        sentBytes: Long,
        totalBytes: Long,
    ) {
        if (isCancelled) return
        _state.value = _state.value.copy(
            phase = UploadPhase.UPLOADING,
            currentFileIndex = fileIndex,
            currentFileName = fileName,
            sentBytes = sentBytes.coerceAtLeast(0L),
            totalBytes = totalBytes.coerceAtLeast(0L),
        )
    }

    fun updateProgress(sentBytes: Long) {
        if (isCancelled) return
        val current = _state.value
        val clamped = if (current.totalBytes > 0L) {
            sentBytes.coerceIn(0L, current.totalBytes)
        } else {
            sentBytes.coerceAtLeast(0L)
        }
        _state.value = current.copy(sentBytes = clamped)
    }

    fun markCompleted(remotePaths: List<String>, references: String) {
        if (isCancelled) return
        val current = _state.value
        _state.value = current.copy(
            phase = UploadPhase.COMPLETED,
            sentBytes = current.totalBytes,
            completedRemotePaths = remotePaths,
            referencesText = references,
        )
    }

    fun markPartial(
        completedRemotePaths: List<String>,
        references: String,
        failedName: String,
        detail: String,
    ) {
        if (isCancelled) return
        _state.value = _state.value.copy(
            phase = UploadPhase.PARTIAL,
            currentFileName = failedName,
            completedRemotePaths = completedRemotePaths,
            referencesText = references,
            errorDetail = detail,
        )
    }

    fun markCancelled(leftoverRemotePaths: List<String> = emptyList()) {
        _state.value = _state.value.copy(
            phase = UploadPhase.CANCELLED,
            cancelReason = cancelReason ?: UploadCancelReason.USER,
            leftoverRemotePaths = leftoverRemotePaths,
        )
    }

    fun markFailed(detail: String) {
        if (isCancelled) return
        _state.value = _state.value.copy(
            phase = UploadPhase.FAILED,
            errorDetail = detail,
        )
    }

    companion object {
        private val NEXT_ID = AtomicInteger(1)
        private const val KIB = 1024L
        private const val MIB = 1024L * 1024L
        private const val GIB = 1024L * 1024L * 1024L

        /**
         * Formats both numbers in the total's unit (e.g. `4.8 of 12 MB`),
         * mirroring iOS `attachmentProgressBytes`.
         */
        fun formatTransferProgress(sentBytes: Long, totalBytes: Long): String {
            fun trimTrailingZero(text: String): String =
                if (text.endsWith(".0")) text.dropLast(2) else text

            val done = sentBytes.coerceIn(0L, totalBytes.coerceAtLeast(0L))
            if (totalBytes >= GIB) {
                val doneGb = trimTrailingZero(String.format(Locale.US, "%.1f", done.toDouble() / GIB))
                val totalGb = trimTrailingZero(String.format(Locale.US, "%.1f", totalBytes.toDouble() / GIB))
                return "$doneGb / $totalGb GB"
            }
            if (totalBytes >= MIB) {
                val mb = done.toDouble() / MIB
                val sentText = if (totalBytes >= 100L * MIB) {
                    floor(mb).toLong().toString()
                } else {
                    val flooredTenths = floor(mb * 10.0) / 10.0
                    trimTrailingZero(String.format(Locale.US, "%.1f", flooredTenths))
                }
                val totalText = if (totalBytes >= 10L * MIB) {
                    (totalBytes.toDouble() / MIB).roundToLong().toString()
                } else {
                    trimTrailingZero(String.format(Locale.US, "%.1f", totalBytes.toDouble() / MIB))
                }
                return "$sentText / $totalText MB"
            }
            val kb = ((totalBytes + KIB - 1L) / KIB).coerceIn(1L, 1024L)
            val sentKb = (done / KIB).coerceIn(0L, kb)
            return "$sentKb / $kb KB"
        }
    }
}

interface AttachmentUploadBackend {
    suspend fun write(
        remotePath: String,
        data: ByteArray,
        onProgress: (Long) -> Unit,
    )

    /** Removes [remotePaths]; returns any paths that could not be removed. */
    suspend fun remove(remotePaths: List<String>): List<String>
}

class SftpAttachmentUploadBackend(
    private val sftp: SshSftpClient,
) : AttachmentUploadBackend {
    private val ensuredDirectories = java.util.concurrent.ConcurrentHashMap.newKeySet<String>()

    override suspend fun write(
        remotePath: String,
        data: ByteArray,
        onProgress: (Long) -> Unit,
    ) {
        val parentDir = RemotePath.parent(remotePath)
        if (parentDir.isNotEmpty() && !RemotePath.isRootPath(parentDir) && ensuredDirectories.add(parentDir)) {
            try {
                sftp.mkdir(parentDir)
            } catch (e: CancellationException) {
                throw e
            } catch (_: Throwable) {
                // Directory may already exist; subsequent openFile will surface real permission/path errors.
            }
        }
        var offset = 0
        val browser = SftpFileBrowser(sftp)
        browser.uploadStream(
            remotePath = remotePath,
            totalBytes = data.size.toLong(),
            readChunk = { buffer ->
                val remaining = data.size - offset
                if (remaining <= 0) {
                    -1
                } else {
                    val toCopy = minOf(remaining, buffer.size)
                    data.copyInto(buffer, destinationOffset = 0, startIndex = offset, endIndex = offset + toCopy)
                    offset += toCopy
                    toCopy
                }
            },
            onProgress = { progress -> onProgress(progress.transferredBytes) },
        )
    }

    override suspend fun remove(remotePaths: List<String>): List<String> {
        val leftovers = mutableListOf<String>()
        for (path in remotePaths) {
            try {
                sftp.remove(path)
            } catch (e: CancellationException) {
                throw e
            } catch (_: Throwable) {
                leftovers += path
            }
        }
        return leftovers
    }
}

data class AttachmentUploadItem(
    val name: String,
    val bytes: ByteArray,
    val mimeType: String? = null,
) {
    override fun equals(other: Any?): Boolean =
        other is AttachmentUploadItem &&
            name == other.name &&
            mimeType == other.mimeType &&
            bytes.contentEquals(other.bytes)

    override fun hashCode(): Int {
        var result = name.hashCode()
        result = 31 * result + bytes.contentHashCode()
        result = 31 * result + (mimeType?.hashCode() ?: 0)
        return result
    }
}

sealed interface AttachmentUploadResult {
    data class Inserted(
        val references: String,
        val remotePaths: List<String>,
    ) : AttachmentUploadResult

    data class Partial(
        val completedRemotePaths: List<String>,
        val references: String,
        val failedName: String,
        val detail: String,
    ) : AttachmentUploadResult

    data class Cancelled(
        val leftoverRemotePaths: List<String> = emptyList(),
    ) : AttachmentUploadResult

    data class Failed(
        val detail: String,
    ) : AttachmentUploadResult
}

class AttachmentUploadPipeline(
    root: String,
    private val backend: AttachmentUploadBackend,
    private val batch: AttachmentUploadBatch,
    private val stamp: String,
    private val items: List<AttachmentUploadItem>,
    private val isTargetValid: () -> Boolean = { true },
    private val onInsert: (references: String, remotePaths: List<String>) -> Unit = { _, _ -> },
) {
    val root: String = RemotePath.normalize(root)

    suspend fun run(): AttachmentUploadResult {
        val attempted = mutableListOf<String>()
        val completed = mutableListOf<String>()
        val totalBytes = items.sumOf { it.bytes.size.toLong() }
        var completedBytes = 0L

        suspend fun cleanupCancelled(): AttachmentUploadResult.Cancelled {
            val leftovers = if (attempted.isEmpty()) {
                emptyList()
            } else {
                try {
                    backend.remove(attempted.toList())
                } catch (_: Throwable) {
                    attempted.toList()
                }
            }
            batch.markCancelled(leftovers)
            return AttachmentUploadResult.Cancelled(leftoverRemotePaths = leftovers)
        }

        fun ensureValid() {
            if (!isTargetValid()) {
                batch.cancel(UploadCancelReason.TARGET_CHANGED)
            }
            batch.throwIfCancelled()
        }

        var failure: Throwable? = null
        var failedIndex = -1

        for ((index, item) in items.withIndex()) {
            try {
                ensureValid()
            } catch (_: AttachmentUploadCancelledException) {
                return cleanupCancelled()
            }
            val remoteName = remoteFileName(item.name, stamp = stamp, index = index)
            val remotePath = RemotePath.join(root, remoteName)
            attempted += remotePath
            batch.markUploading(
                fileIndex = index + 1,
                fileName = item.name,
                sentBytes = completedBytes,
                totalBytes = totalBytes,
            )
            val beforeBytes = completedBytes
            try {
                backend.write(remotePath, item.bytes) { sent ->
                    if (batch.isCancelled) return@write
                    if (!isTargetValid()) {
                        batch.cancel(UploadCancelReason.TARGET_CHANGED)
                        return@write
                    }
                    batch.updateProgress(beforeBytes + sent)
                }
                ensureValid()
                completed += remotePath
                completedBytes += item.bytes.size.toLong()
            } catch (_: AttachmentUploadCancelledException) {
                return cleanupCancelled()
            } catch (e: CancellationException) {
                batch.cancel(UploadCancelReason.DISPOSED)
                return cleanupCancelled()
            } catch (e: Throwable) {
                attempted.removeAt(attempted.lastIndex)
                failure = e
                failedIndex = index
                break
            }
        }

        if (failure != null) {
            val detail = shortError(failure)
            if (completed.isEmpty()) {
                batch.markFailed(detail)
                return AttachmentUploadResult.Failed(detail)
            }
            val refs = references(completed)
            val failedName = items.getOrNull(failedIndex)?.name ?: "attachment-${failedIndex + 1}"
            onInsert(refs, completed.toList())
            batch.markPartial(
                completedRemotePaths = completed.toList(),
                references = refs,
                failedName = failedName,
                detail = detail,
            )
            return AttachmentUploadResult.Partial(
                completedRemotePaths = completed.toList(),
                references = refs,
                failedName = failedName,
                detail = detail,
            )
        }

        try {
            if (completed.isNotEmpty()) ensureValid()
            batch.throwIfCancelled()
        } catch (_: AttachmentUploadCancelledException) {
            return cleanupCancelled()
        }

        val refs = references(completed)
        onInsert(refs, completed.toList())
        batch.markCompleted(completed.toList(), refs)
        return AttachmentUploadResult.Inserted(references = refs, remotePaths = completed.toList())
    }

    companion object {
        private val BANNED_CHARS = setOf('\\', '/', '<', '>', ':', '"', '|', '?', '*')
        private val IMAGE_EXTENSIONS = listOf(".png", ".jpg", ".jpeg", ".gif", ".webp", ".bmp", ".heic", ".heif")

        fun remoteFileName(originalName: String, stamp: String, index: Int): String {
            val trimmed = originalName.trim()
            val sanitizedBuilder = StringBuilder(trimmed.length)
            for (ch in trimmed) {
                if (ch in BANNED_CHARS || ch.code < 0x20 || ch.code == 0x7F) {
                    sanitizedBuilder.append('_')
                } else {
                    sanitizedBuilder.append(ch)
                }
            }
            var safe = sanitizedBuilder.toString()
            if (safe.isEmpty() || safe == "." || safe == "..") {
                safe = "attachment"
            }
            if (safe.length > 120) {
                val dot = safe.lastIndexOf('.')
                val ext = if (dot > 0 && safe.length - dot <= 16) safe.substring(dot) else ""
                safe = safe.take(120 - ext.length) + ext
            }
            return "shinphony-$stamp-${index + 1}-$safe"
        }

        fun references(remotePaths: List<String>): String {
            val quoted = remotePaths.joinToString(", ") { path ->
                "`${path.replace("`", "\\`")}`"
            }
            if (remotePaths.size == 1 && looksLikeImagePath(remotePaths[0])) {
                return "Please inspect this image: $quoted"
            }
            return if (remotePaths.size == 1) {
                "Please inspect this file: $quoted"
            } else {
                "Please inspect these files: $quoted"
            }
        }

        private fun looksLikeImagePath(path: String): Boolean {
            val lower = path.lowercase(Locale.US)
            return IMAGE_EXTENSIONS.any { lower.endsWith(it) }
        }

        private fun shortError(error: Throwable): String {
            val raw = error.message?.takeIf { it.isNotBlank() } ?: error.javaClass.simpleName
            val firstLine = raw.lineSequence().firstOrNull()?.trim().orEmpty().ifEmpty { "upload error" }
            return if (firstLine.length > 160) firstLine.take(160) else firstLine
        }
    }
}
