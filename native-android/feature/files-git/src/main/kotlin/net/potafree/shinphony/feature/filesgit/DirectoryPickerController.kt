package net.potafree.shinphony.feature.filesgit

import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.flow.asStateFlow
import kotlinx.coroutines.flow.update
import net.potafree.shinphony.core.files.RemoteFileEntry
import net.potafree.shinphony.core.files.RemotePath
import net.potafree.shinphony.core.files.SftpFileBrowser

data class DirectoryPickerUiState(
    val currentPath: String = "/",
    val breadcrumbs: List<FileBreadcrumb> = FilesBrowserUiState.buildBreadcrumbs("/"),
    val directories: List<RemoteFileEntry> = emptyList(),
    val includeHidden: Boolean = false,
    val isLoading: Boolean = false,
    val errorMessage: String? = null,
) {
    val canOpenParent: Boolean
        get() = !RemotePath.isRootPath(currentPath)
}

/**
 * Remote host directory picker controller backed by [SftpFileBrowser].
 * Filters listings to directories only so users can pick any subdirectory as the active Git workspace root.
 */
class DirectoryPickerController(
    private val browser: SftpFileBrowser,
    initialPath: String = "/",
) {
    private val normalizedInitial = try {
        RemotePath.normalize(initialPath)
    } catch (_: Throwable) {
        "/"
    }

    private val _state = MutableStateFlow(
        DirectoryPickerUiState(
            currentPath = normalizedInitial,
            breadcrumbs = FilesBrowserUiState.buildBreadcrumbs(normalizedInitial),
        ),
    )
    val state: StateFlow<DirectoryPickerUiState> = _state.asStateFlow()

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
        _state.update { it.copy(isLoading = true, errorMessage = null) }
        try {
            val dirs = browser.listDirectory(target, includeHidden = includeHidden)
                .filter { it.isDirectory }
            _state.update {
                it.copy(
                    currentPath = target,
                    breadcrumbs = FilesBrowserUiState.buildBreadcrumbs(target),
                    directories = dirs,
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

    fun clearError() {
        _state.update { it.copy(errorMessage = null) }
    }
}
