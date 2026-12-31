package net.potafree.shinphony.feature.filesgit

import java.util.Locale
import java.nio.ByteBuffer
import java.nio.charset.CharacterCodingException
import java.nio.charset.CodingErrorAction
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.NonCancellable
import kotlinx.coroutines.async
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.flow.asStateFlow
import kotlinx.coroutines.flow.update
import kotlinx.coroutines.withContext
import net.potafree.shinphony.core.files.EntryName
import net.potafree.shinphony.core.files.FilePreviewCategory
import net.potafree.shinphony.core.files.FilePreviewClassifier
import net.potafree.shinphony.core.files.RemoteFileEntry
import net.potafree.shinphony.core.files.RemotePath
import net.potafree.shinphony.core.files.SftpFileBrowser

data class FileBreadcrumb(
    val label: String,
    val path: String,
)

enum class FileSortOrder {
    NAME_ASC,
    NAME_DESC,
    SIZE_ASC,
    SIZE_DESC,
    DATE_ASC,
    DATE_DESC,
}

data class FilesBrowserUiState(
    val currentPath: String = "/",
    val breadcrumbs: List<FileBreadcrumb> = buildBreadcrumbs("/"),
    val entries: List<RemoteFileEntry> = emptyList(),
    val includeHidden: Boolean = false,
    val searchQuery: String = "",
    val sortOrder: FileSortOrder = FileSortOrder.NAME_ASC,
    val isLoading: Boolean = false,
    val isBusyAction: Boolean = false,
    val errorMessage: String? = null,
    val pendingDeleteEntry: RemoteFileEntry? = null,
    val pendingRenameEntry: RemoteFileEntry? = null,
    val renameDraft: String = "",
    val isCreatingFolder: Boolean = false,
    val newFolderName: String = "",
    val isCreatingFile: Boolean = false,
    val newFileName: String = "",
    val previewPath: String? = null,
    val previewText: String? = null,
    val isMarkdownPreview: Boolean = false,
    val previewCategory: FilePreviewCategory? = null,
    val previewBytes: ByteArray? = null,
    val previewLineEnding: String = "\n",
    val isPreviewEditable: Boolean = true,
    val isEditingPreview: Boolean = false,
    val editorDraft: String = "",
    val confirmingDiscardEdit: Boolean = false,
    val fullscreenMermaidSource: String? = null,
    val previewTargetLine: Int? = null,
    val isSavingFile: Boolean = false,
    val savedNoticeVisible: Boolean = false,
) {
    val canOpenParent: Boolean
        get() = !RemotePath.isRootPath(currentPath)

    /**
     * Live-filtered and sorted entries (directories always first, matching iOS `FileBrowserModel`).
     */
    val visibleEntries: List<RemoteFileEntry>
        get() {
            val trimmed = searchQuery.trim()
            val filtered = if (trimmed.isEmpty()) {
                entries
            } else {
                entries.filter { it.name.contains(trimmed, ignoreCase = true) }
            }
            val comparator = when (sortOrder) {
                FileSortOrder.NAME_ASC -> compareBy<RemoteFileEntry>(
                    { if (it.isDirectory) 0 else 1 },
                    { it.name.lowercase(Locale.ROOT) },
                    { it.name },
                )
                FileSortOrder.NAME_DESC -> compareBy<RemoteFileEntry>(
                    { if (it.isDirectory) 0 else 1 },
                ).thenByDescending { it.name.lowercase(Locale.ROOT) }
                    .thenByDescending { it.name }
                FileSortOrder.SIZE_ASC -> compareBy<RemoteFileEntry>(
                    { if (it.isDirectory) 0 else 1 },
                    { it.sizeBytes },
                    { it.name.lowercase(Locale.ROOT) },
                )
                FileSortOrder.SIZE_DESC -> compareBy<RemoteFileEntry>(
                    { if (it.isDirectory) 0 else 1 },
                ).thenByDescending { it.sizeBytes }
                    .thenBy { it.name.lowercase(Locale.ROOT) }
                FileSortOrder.DATE_ASC -> compareBy<RemoteFileEntry>(
                    { if (it.isDirectory) 0 else 1 },
                    { it.modifiedEpochSeconds },
                    { it.name.lowercase(Locale.ROOT) },
                )
                FileSortOrder.DATE_DESC -> compareBy<RemoteFileEntry>(
                    { if (it.isDirectory) 0 else 1 },
                ).thenByDescending { it.modifiedEpochSeconds }
                    .thenBy { it.name.lowercase(Locale.ROOT) }
            }
            return filtered.sortedWith(comparator)
        }

    companion object {
        fun buildBreadcrumbs(rawPath: String): List<FileBreadcrumb> {
            val normalized = try {
                RemotePath.normalize(rawPath)
            } catch (_: Throwable) {
                "/"
            }
            if (normalized == "/") {
                return listOf(FileBreadcrumb(label = "/", path = "/"))
            }
            if (RemotePath.isWindowsPath(normalized)) {
                val sep = if (normalized.contains('\\')) '\\' else '/'
                val parts = normalized.split('/', '\\').filter { it.isNotEmpty() }
                if (parts.isEmpty()) return listOf(FileBreadcrumb(normalized, normalized))
                val out = mutableListOf<FileBreadcrumb>()
                val root = "${parts[0]}$sep"
                out += FileBreadcrumb(label = parts[0], path = root)
                var current = root
                for (i in 1 until parts.size) {
                    current = RemotePath.join(current, parts[i])
                    out += FileBreadcrumb(label = parts[i], path = current)
                }
                return out
            }
            val segments = normalized.split('/').filter { it.isNotEmpty() }
            val out = mutableListOf<FileBreadcrumb>(FileBreadcrumb(label = "/", path = "/"))
            var acc = ""
            for (seg in segments) {
                acc = "$acc/$seg"
                out += FileBreadcrumb(label = seg, path = acc)
            }
            return out
        }
    }
}

class FilesBrowserController(
    private val browser: SftpFileBrowser,
    initialPath: String = "/",
    private val saveScope: CoroutineScope? = null,
    private val onRenameRemote: (suspend (oldPath: String, newPath: String) -> Unit)? = null,
) {
    private val normalizedInitial = try {
        RemotePath.normalize(initialPath)
    } catch (_: Throwable) {
        "/"
    }

    private val _state = MutableStateFlow(
        FilesBrowserUiState(
            currentPath = normalizedInitial,
            breadcrumbs = FilesBrowserUiState.buildBreadcrumbs(normalizedInitial),
        ),
    )
    val state: StateFlow<FilesBrowserUiState> = _state.asStateFlow()

    fun updateStateForPreview(transform: (FilesBrowserUiState) -> FilesBrowserUiState) {
        _state.update(transform)
    }

    suspend fun refresh() {
        openDirectory(_state.value.currentPath)
    }

    suspend fun openDirectory(path: String) {
        val target = try {
            RemotePath.normalize(path)
        } catch (e: Throwable) {
            _state.update { it.copy(errorMessage = e.message ?: "Invalid path") }
            return
        }
        val includeHidden = _state.value.includeHidden
        _state.update {
            it.copy(
                isLoading = true,
                errorMessage = null,
                pendingDeleteEntry = null,
            )
        }
        try {
            val listed = browser.listDirectory(target, includeHidden = includeHidden)
            _state.update {
                it.copy(
                    currentPath = target,
                    breadcrumbs = FilesBrowserUiState.buildBreadcrumbs(target),
                    entries = listed,
                    isLoading = false,
                    errorMessage = null,
                )
            }
        } catch (e: CancellationException) {
            _state.update { it.copy(isLoading = false) }
            throw e
        } catch (e: Throwable) {
            _state.update {
                it.copy(
                    isLoading = false,
                    errorMessage = e.message ?: e.javaClass.simpleName,
                )
            }
        }
    }

    suspend fun openParent() {
        val current = _state.value.currentPath
        if (RemotePath.isRootPath(current)) return
        openDirectory(RemotePath.parent(current))
    }

    suspend fun setIncludeHidden(includeHidden: Boolean) {
        _state.update { it.copy(includeHidden = includeHidden) }
        openDirectory(_state.value.currentPath)
    }

    fun setSearchQuery(query: String) {
        _state.update { it.copy(searchQuery = query) }
    }

    fun setSortOrder(order: FileSortOrder) {
        _state.update { it.copy(sortOrder = order) }
    }

    fun openRenameForm(entry: RemoteFileEntry) {
        _state.update {
            it.copy(
                pendingRenameEntry = entry,
                renameDraft = entry.name,
                isCreatingFolder = false,
                isCreatingFile = false,
                pendingDeleteEntry = null,
                errorMessage = null,
            )
        }
    }

    fun updateRenameDraft(name: String) {
        _state.update { it.copy(renameDraft = name, errorMessage = null) }
    }

    fun cancelRename() {
        _state.update { it.copy(pendingRenameEntry = null, renameDraft = "", errorMessage = null) }
    }

    suspend fun submitRename() {
        val target = _state.value.pendingRenameEntry ?: return
        val trimmed = _state.value.renameDraft.trim()
        val valid = try {
            EntryName.validate(trimmed)
        } catch (e: Throwable) {
            _state.update { it.copy(errorMessage = e.message ?: "Invalid name") }
            return
        }
        if (valid == target.name) {
            cancelRename()
            return
        }
        val parentPath = _state.value.currentPath
        val newPath = RemotePath.join(parentPath, valid)
        _state.update { it.copy(isBusyAction = true, errorMessage = null) }
        try {
            val customRenamer = onRenameRemote
            if (customRenamer != null) {
                customRenamer(target.path, newPath)
            } else if (!target.isDirectory) {
                val bytes = browser.downloadBytes(target.path)
                val mode = (target.permissions and 0x1FF).takeIf { it != 0 } ?: 0b110_100_100
                browser.uploadBytes(newPath, bytes, mode = mode)
                browser.deleteFileOrDir(target.path)
            } else {
                throw UnsupportedOperationException("Directory rename requires direct SFTP rename support")
            }
            val listed = browser.listDirectory(parentPath, includeHidden = _state.value.includeHidden)
            _state.update {
                it.copy(
                    entries = listed,
                    pendingRenameEntry = null,
                    renameDraft = "",
                    isBusyAction = false,
                    errorMessage = null,
                )
            }
        } catch (e: CancellationException) {
            _state.update { it.copy(isBusyAction = false) }
            throw e
        } catch (e: Throwable) {
            _state.update {
                it.copy(
                    isBusyAction = false,
                    errorMessage = e.message ?: e.javaClass.simpleName,
                )
            }
        }
    }

    fun openNewFolderForm() {
        _state.update {
            it.copy(
                isCreatingFolder = true,
                newFolderName = "",
                isCreatingFile = false,
                newFileName = "",
                pendingDeleteEntry = null,
                errorMessage = null,
            )
        }
    }

    fun updateNewFolderName(name: String) {
        _state.update { it.copy(newFolderName = name, errorMessage = null) }
    }

    fun cancelNewFolder() {
        _state.update { it.copy(isCreatingFolder = false, newFolderName = "", errorMessage = null) }
    }

    suspend fun submitNewFolder() {
        val trimmed = _state.value.newFolderName.trim()
        val valid = try {
            EntryName.validate(trimmed)
        } catch (e: Throwable) {
            _state.update { it.copy(errorMessage = e.message ?: "Invalid folder name") }
            return
        }
        val parentPath = _state.value.currentPath
        _state.update { it.copy(isBusyAction = true, errorMessage = null) }
        try {
            browser.createDirectory(parentPath, valid)
            val listed = browser.listDirectory(parentPath, includeHidden = _state.value.includeHidden)
            _state.update {
                it.copy(
                    entries = listed,
                    isCreatingFolder = false,
                    newFolderName = "",
                    isBusyAction = false,
                    errorMessage = null,
                )
            }
        } catch (e: CancellationException) {
            _state.update { it.copy(isBusyAction = false) }
            throw e
        } catch (e: Throwable) {
            _state.update {
                it.copy(
                    isBusyAction = false,
                    errorMessage = e.message ?: e.javaClass.simpleName,
                )
            }
        }
    }

    fun openNewFileForm() {
        _state.update {
            it.copy(
                isCreatingFile = true,
                newFileName = "",
                isCreatingFolder = false,
                newFolderName = "",
                pendingDeleteEntry = null,
                errorMessage = null,
            )
        }
    }

    fun updateNewFileName(name: String) {
        _state.update { it.copy(newFileName = name, errorMessage = null) }
    }

    fun cancelNewFile() {
        _state.update { it.copy(isCreatingFile = false, newFileName = "", errorMessage = null) }
    }

    suspend fun submitNewFile() {
        val trimmed = _state.value.newFileName.trim()
        val valid = try {
            EntryName.validate(trimmed)
        } catch (e: Throwable) {
            _state.update { it.copy(errorMessage = e.message ?: "Invalid file name") }
            return
        }
        val parentPath = _state.value.currentPath
        _state.update { it.copy(isBusyAction = true, errorMessage = null) }
        try {
            browser.createFile(parentPath, valid, initialContent = "")
            val listed = browser.listDirectory(parentPath, includeHidden = _state.value.includeHidden)
            _state.update {
                it.copy(
                    entries = listed,
                    isCreatingFile = false,
                    newFileName = "",
                    isBusyAction = false,
                    errorMessage = null,
                )
            }
        } catch (e: CancellationException) {
            _state.update { it.copy(isBusyAction = false) }
            throw e
        } catch (e: Throwable) {
            _state.update {
                it.copy(
                    isBusyAction = false,
                    errorMessage = e.message ?: e.javaClass.simpleName,
                )
            }
        }
    }

    fun requestDelete(entry: RemoteFileEntry) {
        _state.update {
            it.copy(
                pendingDeleteEntry = entry,
                isCreatingFolder = false,
                isCreatingFile = false,
                errorMessage = null,
            )
        }
    }

    fun cancelDelete() {
        _state.update { it.copy(pendingDeleteEntry = null) }
    }

    suspend fun confirmDelete() {
        val target = _state.value.pendingDeleteEntry ?: return
        val parentPath = _state.value.currentPath
        _state.update { it.copy(isBusyAction = true, errorMessage = null) }
        try {
            browser.deleteFileOrDir(target.path)
            val listed = browser.listDirectory(parentPath, includeHidden = _state.value.includeHidden)
            _state.update {
                it.copy(
                    entries = listed,
                    pendingDeleteEntry = null,
                    isBusyAction = false,
                    errorMessage = null,
                )
            }
        } catch (e: CancellationException) {
            _state.update { it.copy(isBusyAction = false) }
            throw e
        } catch (e: Throwable) {
            _state.update {
                it.copy(
                    pendingDeleteEntry = null,
                    isBusyAction = false,
                    errorMessage = e.message ?: e.javaClass.simpleName,
                )
            }
        }
    }

    suspend fun openPreview(
        entry: RemoteFileEntry,
        maxBytes: Long = SftpFileBrowser.DEFAULT_PREVIEW_MAX_BYTES,
        targetLine: Int? = null,
    ) {
        if (entry.isDirectory) {
            openDirectory(entry.path)
            return
        }
        val initialCategory = FilePreviewClassifier.classify(entry.name)
        val effectiveLimit = if (
            (initialCategory == FilePreviewCategory.IMAGE || initialCategory == FilePreviewCategory.PDF) &&
            maxBytes == SftpFileBrowser.DEFAULT_PREVIEW_MAX_BYTES
        ) {
            DEFAULT_MEDIA_PREVIEW_MAX_BYTES
        } else {
            maxBytes
        }
        _state.update { it.copy(isBusyAction = true, errorMessage = null, savedNoticeVisible = false) }
        try {
            val rawBytes = browser.readFileBounded(entry.path, maxBytes = effectiveLimit)
            val finalCategory = FilePreviewClassifier.classify(entry.name, rawBytes)
            when (finalCategory) {
                FilePreviewCategory.IMAGE, FilePreviewCategory.PDF -> {
                    _state.update {
                        it.copy(
                            previewPath = entry.path,
                            previewText = null,
                            previewBytes = rawBytes,
                            previewCategory = finalCategory,
                            isMarkdownPreview = false,
                            isPreviewEditable = false,
                            isEditingPreview = false,
                            editorDraft = "",
                            confirmingDiscardEdit = false,
                            fullscreenMermaidSource = null,
                            previewTargetLine = null,
                            isBusyAction = false,
                            errorMessage = null,
                        )
                    }
                }
                FilePreviewCategory.BINARY_UNSUPPORTED -> {
                    _state.update {
                        it.copy(
                            previewPath = entry.path,
                            previewText = null,
                            previewBytes = null,
                            previewCategory = FilePreviewCategory.BINARY_UNSUPPORTED,
                            isMarkdownPreview = false,
                            isPreviewEditable = false,
                            isEditingPreview = false,
                            editorDraft = "",
                            confirmingDiscardEdit = false,
                            fullscreenMermaidSource = null,
                            previewTargetLine = null,
                            isBusyAction = false,
                            errorMessage = null,
                        )
                    }
                }
                FilePreviewCategory.MARKDOWN, FilePreviewCategory.CODE, FilePreviewCategory.PLAIN_TEXT -> {
                    val (decoded, isValidUtf8) = decodeStrictUtf8OrLossy(rawBytes)
                    val lineEnding = FilePreviewClassifier.detectLineEnding(decoded)
                    _state.update {
                        it.copy(
                            previewPath = entry.path,
                            previewText = decoded,
                            previewBytes = null,
                            previewCategory = finalCategory,
                            previewLineEnding = lineEnding,
                            isMarkdownPreview = finalCategory == FilePreviewCategory.MARKDOWN,
                            isPreviewEditable = isValidUtf8 && FilePreviewClassifier.isEditable(finalCategory),
                            isEditingPreview = false,
                            editorDraft = decoded,
                            confirmingDiscardEdit = false,
                            fullscreenMermaidSource = null,
                            previewTargetLine = targetLine,
                            isBusyAction = false,
                            errorMessage = null,
                        )
                    }
                }
            }
        } catch (e: CancellationException) {
            _state.update { it.copy(isBusyAction = false) }
            throw e
        } catch (e: Throwable) {
            _state.update {
                it.copy(
                    isBusyAction = false,
                    errorMessage = e.message ?: e.javaClass.simpleName,
                )
            }
        }
    }

    fun startEditingPreview() {
        _state.update { current ->
            if (current.previewPath == null || !current.isPreviewEditable) {
                current
            } else {
                current.copy(
                    isEditingPreview = true,
                    editorDraft = current.previewText.orEmpty(),
                    confirmingDiscardEdit = false,
                    fullscreenMermaidSource = null,
                    savedNoticeVisible = false,
                )
            }
        }
    }

    fun updateEditorDraft(draft: String) {
        _state.update { current ->
            current.copy(
                editorDraft = draft,
                confirmingDiscardEdit = false,
            )
        }
    }

    fun openFullscreenMermaid(source: String) {
        _state.update { it.copy(fullscreenMermaidSource = source) }
    }

    fun closeFullscreenMermaid() {
        _state.update { it.copy(fullscreenMermaidSource = null) }
    }

    fun cancelDiscardEdit() {
        _state.update { it.copy(confirmingDiscardEdit = false) }
    }

    fun confirmDiscardEdit() {
        closePreview()
    }

    /**
     * Handles Back / Close on an active preview:
     * 1. Closes fullscreen Mermaid first if open.
     * 2. Shows inline Discard confirmation if editing with unsaved changes.
     * 3. Otherwise closes the preview cleanly.
     */
    fun requestClosePreview(): Boolean {
        val current = _state.value
        if (current.previewPath == null) return false
        if (current.fullscreenMermaidSource != null) {
            closeFullscreenMermaid()
            return true
        }
        if (current.isEditingPreview && current.editorDraft != current.previewText.orEmpty()) {
            _state.update { it.copy(confirmingDiscardEdit = true) }
            return true
        }
        closePreview()
        return true
    }

    suspend fun saveEditedPreview(newContent: String) {
        val snapshot = _state.value
        val targetPath = snapshot.previewPath ?: return
        if (!snapshot.isPreviewEditable) return
        val lineEnding = snapshot.previewLineEnding
        _state.update {
            it.copy(
                isSavingFile = true,
                confirmingDiscardEdit = false,
                errorMessage = null,
                savedNoticeVisible = false,
            )
        }
        try {
            val externalScope = saveScope
            if (externalScope != null) {
                externalScope.async {
                    browser.saveTextFile(
                        remotePath = targetPath,
                        content = newContent,
                        preserveLineEnding = lineEnding,
                    )
                }.await()
            } else {
                withContext(NonCancellable) {
                    browser.saveTextFile(
                        remotePath = targetPath,
                        content = newContent,
                        preserveLineEnding = lineEnding,
                    )
                }
            }
            val normalizedSaved = FilePreviewClassifier.normalizeLineEndings(newContent, lineEnding)
            _state.update { current ->
                // Guard against stale write overwriting a different preview opened mid-save.
                if (current.previewPath == targetPath) {
                    current.copy(
                        previewText = normalizedSaved,
                        editorDraft = normalizedSaved,
                        isEditingPreview = false,
                        confirmingDiscardEdit = false,
                        isSavingFile = false,
                        savedNoticeVisible = true,
                        errorMessage = null,
                    )
                } else {
                    current.copy(isSavingFile = false)
                }
            }
        } catch (e: CancellationException) {
            _state.update { it.copy(isSavingFile = false) }
            throw e
        } catch (e: Throwable) {
            _state.update { current ->
                if (current.previewPath == targetPath) {
                    current.copy(
                        isSavingFile = false,
                        savedNoticeVisible = false,
                        errorMessage = e.message ?: e.javaClass.simpleName,
                    )
                } else {
                    current.copy(isSavingFile = false)
                }
            }
        }
    }

    fun closePreview() {
        _state.update {
            it.copy(
                previewPath = null,
                previewText = null,
                previewBytes = null,
                previewCategory = null,
                isMarkdownPreview = false,
                isPreviewEditable = true,
                isEditingPreview = false,
                editorDraft = "",
                confirmingDiscardEdit = false,
                fullscreenMermaidSource = null,
                previewTargetLine = null,
                isSavingFile = false,
                savedNoticeVisible = false,
            )
        }
    }

    fun clearError() {
        _state.update { it.copy(errorMessage = null) }
    }

    fun showNoticeError(message: String) {
        _state.update { it.copy(errorMessage = message) }
    }

    private fun decodeStrictUtf8OrLossy(bytes: ByteArray): Pair<String, Boolean> {
        return try {
            val decoder = Charsets.UTF_8.newDecoder()
                .onMalformedInput(CodingErrorAction.REPORT)
                .onUnmappableCharacter(CodingErrorAction.REPORT)
            decoder.decode(ByteBuffer.wrap(bytes)).toString() to true
        } catch (_: CharacterCodingException) {
            bytes.toString(Charsets.UTF_8) to false
        }
    }

    companion object {
        const val DEFAULT_MEDIA_PREVIEW_MAX_BYTES: Long = 16L * 1024L * 1024L
    }
}
